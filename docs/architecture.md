# Architecture

A short tour of how Margin is put together, and why. For the file-by-file map, see [AGENTS.md](../AGENTS.md#code-map).

## The shape

Margin is a plain AppKit app with no storyboards or nibs. The pieces:

- **`NSDocument` subclass** (`TextDocument`) owns the text, the file, saving, reloading and conflict state.
- **`NSTextView` on TextKit 1** (`MarginTextView` in `EditorViewController`) is the editor. The text storage is a plain `NSTextStorage`, and Markdown styling is applied to it as attributes.
- **`WKWebView`** (`PreviewView`) shows the optional preview.
- Pure logic lives in small value types that have no AppKit in them and are unit tested directly: `TextFileCodec`, `LineTable`, `CopyForLLM`, `MarginState`/`TextPosition`, `MarkdownTokenizer`, `MarginURL`, `LinkRouter`.

### Why not SwiftUI `DocumentGroup`?

Margin's job is to treat the file on disk as the truth and to never lose data when something else touches it. That needs control that `DocumentGroup` and `TextEditor` do not give:

- Byte-exact round trips (encoding, BOM, line endings, final newline), not "a `String` goes in and out".
- Precise control of when a save happens, whether it may overwrite, and what happens on a conflict.
- Reload that replaces only the changed range inside the text view, as one undo step, keeping the cursor and scroll position.
- A plain text view with smart substitutions off and its own find bar, layout, line numbers and styling.

`NSDocument` already solves the hard parts (autosave in place, file coordination, versions, window restoration, tabs), so Margin builds on it instead of replacing it.

### Why TextKit 1?

TextKit 1 gives predictable behavior for the things Margin relies on: a line-number ruler that maps glyphs to lines, cheap attribute-only restyling of a text storage, and non-contiguous layout for large files. Margin builds its own `NSTextStorage`, `NSLayoutManager` and `NSTextContainer` instead of taking the TextKit 2 default.

## Text codec

`TextFileCodec` decodes bytes into `String` plus what it needs to put the file back exactly:

- Detects a BOM (UTF-8, UTF-16 LE/BE). Without a BOM it tries UTF-8, then Windows-1252, then Mac Roman. Files with NUL bytes in the first 8 KB (and no UTF-16 BOM) are refused as binary.
- Detects the dominant line ending (LF, CRLF or CR). The in-memory buffer **only ever contains `\n`**. The original style is applied again on save, to every line, so a file with mixed endings is normalized to its dominant style.
- On encode, text that no longer fits the original encoding (for example an emoji typed into a Windows-1252 file) is saved as UTF-8 and the user is told in the status bar. It never silently drops characters.

## File watching

An open document is watched in three ways, because each one misses something:

1. **`NSFilePresenter`** (the `NSDocument` default) hears about coordinated changes and moves, for example from iCloud Drive or Finder.
2. **A vnode `DispatchSource`** (`FileWatcher`) on the path hears plain writes, appends, renames and deletes. After a rename or delete it keeps trying to re-open the path for a couple of seconds, which covers atomic replace, `sed -i` and `git checkout`.
3. **A 1.5 second poll** of inode, size and modification time is the safety net for anything the first two miss.

All three only *schedule* a check. The check (`checkDiskForChanges`) is idempotent: it waits about 120 ms for the writer to finish, reads the file and compares the **full bytes** with the bytes Margin last read or wrote. Equal bytes mean nothing happens, so duplicate events are harmless. A hash is not used because "no change" has to be proven, not probable.

## Save and conflict model

For first save and Save As, `TextDocument.runModalSavePanel` sends the proposed name, directory and file type to `FilePanel`. Untitled documents get an editable name from `SuggestedFileName` when possible. `MarginDocumentController.beginOpenPanel` uses the same helper for Open.

Creating a native panel can block while macOS loads File Provider sidebar entries. Margin starts a short-lived copy of its executable with `--margin-file-panel` for each request. Each parent window can have one picker in flight. Open without a parent window has its own slot. The editor shows a cancellable waiting sheet or standalone window and exchanges JSON over pipes off the main thread. Cancel terminates the helper. The helper also watches for the editor to exit.

The helper starts before editor services, installs a minimal Edit menu and presents the native panel. `FilePanel.Formats` builds the Save format picker from `TextDocument.writableTypes` and updates the allowed content types so AppKit handles extensions. The helper returns the selected URLs and, for Save, the chosen type, then exits. An empty selection means cancellation. The editor continues the original `NSDocument` activity and saves through its normal write path. In-place saves and autosaves skip the picker.

The rules, in order of importance:

1. **Never overwrite bytes Margin has not seen.** Before every automatic save, Margin compares the file on disk with the bytes it last read or wrote. If they differ, the save is refused and the document goes into the *changed* conflict state.
2. **Typing is saved about one second after it stops** ("quick save"), so other programs read current text. The save waits while an input method has marked text, and while a rename is settling.
3. **Clean document + disk change = silent reload.** The new text replaces only the differing middle of the buffer (common prefix and suffix are kept), as a single undo step named "Reload from Disk". Selection and scroll position are mapped across.
4. **Dirty document + disk change = conflict bar.** The user picks **Keep Mine** (forces a save over the file) or **Load Theirs** (reload). A conflict also blocks closing a window and quitting, until it is resolved or the user explicitly discards.
5. **Deleted or moved file = *deleted* state** after about a second of retries (so delete-and-recreate does not flash). The bar offers **Save Again** or **Close**.
6. **Rename-away saves** (vim, Emacs: `notes.md` renamed to `notes.md~`, new `notes.md` written) are detected by letting a move settle for a second and then checking whether a regular file is back at the original path.

Reads and writes can be called off the main thread by file coordination, so `read` and `write` hop to the main actor (`runOnMain`) instead of assuming where they run. The tests cover this directly.

## Markdown styling

`MarkdownTokenizer` is a hand-written, line-oriented tokenizer (headings, bold, italic, strikethrough, code spans and fenced code blocks, links, blockquotes). It is pure and fast. `MarkdownStyler` turns tokens into text attributes on only the edited range plus what its neighbors need, so typing in a large file does not restyle the whole document. A full restyle happens only when the document type or font changes, or when an edit touches a code fence. Documents over 2 MB are shown unstyled.

The styler is intentionally not a full CommonMark parser. It only has to look right while you type.

## Preview and its lockdown

The preview uses **swift-markdown** (the only dependency) to parse, then Margin's own `HTMLRenderer` to produce HTML. swift-markdown's built-in HTML formatter does not escape text or code, so it is not used.

The preview is locked down because it renders text from files the user may not have written:

- **No script.** The page has a Content-Security-Policy of `default-src 'none'; style-src 'unsafe-inline'; img-src margin-file: https: data:; script-src 'none'; object-src 'none'; frame-src 'none'`. Margin's own page script is injected by `WKUserScript`, which the CSP does not apply to.
- **No navigation.** The only page the web view may load is its own template. Every clicked link is cancelled and routed by `LinkRouter`: `http`, `https` and `mailto` open in the default handler; local text files open in Margin; any other local file is only revealed in Finder, never opened or run; everything else is ignored.
- **Images.** `https:` and `data:image/` sources load. `http:` and `javascript:` sources are dropped. Local images are served through a `margin-file:` scheme handler that returns only readable files whose type (after resolving symlinks) is an image.
- Raw HTML in the Markdown is passed through (so `<details>` and similar work), but the policy above means it cannot run script, load frames or objects, or fetch anything except allowed images. Text and code are escaped.

## State for agents

`StateWriter` builds a `MarginState` (a plain `Codable` value) from the open documents and writes `state.json` atomically about 150 ms after any relevant change, and a final `running: false` on quit. The format is documented in [agents.md](agents.md).

## Where the tests are

`MarginTests/` covers the codec, line table, Markdown tokenizing and rendering, URL and state formats, link routing, performance on large files, and the data-loss scenarios (outside writes during edits, refused saves, rename-away saves, off-main reads and writes). Anything that touches saving or reloading needs a test that fails without the change. See [CONTRIBUTING.md](../CONTRIBUTING.md#data-safety).
