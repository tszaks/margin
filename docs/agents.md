# Using Margin from an AI agent

This guide is for people and agents that **use** Margin: reading what is open, opening files at a position, and editing files that are open. If you want to change Margin's own code, read [AGENTS.md](../AGENTS.md) and [CONTRIBUTING.md](../CONTRIBUTING.md) instead.

In short:

- Run `margin current` to see the front file, the cursor and the selection.
- Edit files the normal way. Open files update live in Margin, and the user can undo with one Cmd-Z.
- Margin saves the user's typing about one second after they stop, so the file on disk is current.
- If both sides change a file at once, nothing is lost: the user picks Keep Mine or Load Theirs.

## What is open: `state.json`

For a remote session, see [SSH and MCP setup](remote.md). Use `margin_current` on Mac and `margin_read` for the saved text on either platform. Pass the returned revision to `margin_write` when writes are enabled.

Margin writes `~/Library/Application Support/Margin/state.json` and rewrites it within about 150 ms of anything that changes it: switching windows or tabs, moving the cursor, changing the selection, editing, saving, opening, closing. It is written atomically (temp file, then rename), so you never read half a file.

`margin current` prints this file. If Margin is not running it prints `{"app":"Margin","running":false}` instead, so one command is always safe to call.

### Example

Keys are sorted alphabetically and the file is pretty-printed:

```json
{
  "app" : "Margin",
  "front" : {
    "cursor" : {
      "column" : 5,
      "line" : 14
    },
    "kind" : "markdown",
    "lineCount" : 31,
    "name" : "release-plan.md",
    "path" : "/Users/you/notes/release-plan.md",
    "selection" : {
      "endLine" : 16,
      "startLine" : 14,
      "text" : "- [ ] Run the soak test for 48 hours\n- [ ] Tag `v2.4.0`",
      "truncated" : false
    },
    "unsaved" : false
  },
  "open" : [
    {
      "front" : true,
      "kind" : "markdown",
      "name" : "release-plan.md",
      "path" : "/Users/you/notes/release-plan.md",
      "unsaved" : false
    },
    {
      "front" : false,
      "kind" : "text",
      "name" : "todo.txt",
      "path" : "/Users/you/todo.txt",
      "unsaved" : false
    }
  ],
  "pid" : 4242,
  "running" : true,
  "schema" : 1,
  "updated" : "2026-10-24T14:03:11Z"
}
```

### Fields (schema 1)

Top level:

| Field | Type | Meaning |
|---|---|---|
| `app` | string | Always `"Margin"`. |
| `schema` | number | Format version. Currently `1`. New fields may be added within a schema version; existing fields keep their meaning. |
| `running` | bool | `true` while Margin is running. Set to `false` when Margin quits normally. |
| `pid` | number | Process ID of the Margin that wrote the file. |
| `updated` | string | UTC time of the write, ISO 8601 (`2026-10-24T14:03:11Z`), whole seconds. |
| `front` | object or `null` | The front document. `null` when no document is open. |
| `open` | array | Every open document, in window order, front first. Empty when `running` is `false`. |

`front`:

| Field | Type | Meaning |
|---|---|---|
| `path` | string or `null` | Absolute path. `null` for an untitled document that has never been saved. |
| `name` | string | File name (`Untitled` for a new document). |
| `kind` | string | `"markdown"` or `"text"`. Markdown means the file has a Markdown extension (`md`, `markdown`, `mdown`, `mkd`, `mkdn`) or a Markdown type. |
| `unsaved` | bool | `true` if the text in Margin has changes that are not on disk yet (typing within the last second, or a conflict that is waiting for the user). |
| `lineCount` | number | Number of lines. A trailing newline counts as starting one more, empty line, the same as the line-number gutter. A file `"a\nb\n"` has `lineCount` 3. |
| `cursor` | object | `{ "line": n, "column": n }`. The caret position. When text is selected the caret is the **end** of the selection. |
| `selection` | object or `null` | `null` when nothing is selected. |

`cursor` and `selection` units:

- Lines start at **1**.
- Columns start at **1** and count **characters as the user sees them** (grapheme clusters). They do not count bytes or UTF-16 units. An emoji or an `e` plus a combining accent is one column.
- `FILE:LINE:COL` on the command line and `column=` in the URL scheme use the same unit.

`selection`:

| Field | Type | Meaning |
|---|---|---|
| `startLine`, `endLine` | number | First and last line the selection touches. A selection that ends right after a newline ends on the previous line. |
| `text` | string | The selected text, with `\n` line breaks even if the file uses CRLF or CR. Cut at 20,000 characters (UTF-16 units, never in the middle of a character). |
| `truncated` | bool | `true` if `text` was cut. |

Entries of `open` have `path`, `name`, `kind`, `unsaved` (same meaning as in `front`) and `front` (`true` for the front document).

### Is the file fresh?

A crash or force quit leaves `running: true` behind. Before you trust the file, check that `running` is `true` **and** that `pid` is a live process whose name contains `Margin`. `margin current` does this for you.

## Command line reference

The `margin` command ships inside the app at `Margin.app/Contents/Resources/margin`. See the [README](../README.md#command-line-tool) for linking it onto your `PATH`. It is a small shell script that needs nothing but macOS built-ins, and it works through a symlink from any directory.

| Command | What it does |
|---|---|
| `margin` | Open (or switch to) Margin. |
| `margin FILE ...` | Open one or more files. |
| `margin FILE:LINE` | Open a file and put the cursor at the start of that line, scrolled to the middle. |
| `margin FILE:LINE:COL` | Same, at a column (grapheme clusters, 1-based). |
| `margin new FILE ...` | Create each missing file (and its folders), never overwriting an existing one, then open it. |
| `margin current` | Print `state.json`, or `{"app":"Margin","running":false}`. |
| `margin current --path` | Print only the front file's path. |
| `margin current --selection` | Print only the selected text. |
| `margin --help` | Short help. |

Details:

- A trailing `:digits` counts as a line number only if no file with that exact name exists. A file literally called `notes.md:42` is opened as that file.
- Relative paths are resolved against the current directory; `~` is expanded.
- A line past the end of the file goes to the last line, and a column past the end of a line goes to the end of that line.
- Margin opens **regular files** only. Folders, pipes and devices are refused with a message.
- Errors go to stderr and the exit status is 1: missing file, a path that is a folder, Margin cannot be launched.
- `margin current` exits 0 even when Margin is not running.
- Testing aid: `MARGIN_APP=/path/to/Margin.app margin FILE` opens the file in that exact build instead of the installed one.

## URL scheme

```
margin://open?path=<percent-encoded absolute path>&line=N&column=M
```

- `path` is required and must be absolute.
- `line` and `column` are optional positive integers.
- Example: `open "margin://open?path=%2FUsers%2Fyou%2Fmy%20notes%2Fplan.md&line=42&column=7"`
- Anything Margin cannot read as this form is ignored and logged.
- The file must be a regular file. The URL scheme never creates files, and a missing file shows the normal "does not exist" error.
- Line and column are clamped the same way as on the command line.

The `margin` command builds exactly these URLs, so use the command when you can.

## Editing a file that is open

Just write the file. Plain writes, appends, `sed -i ''`, and writing a temp file then renaming it over the original all work, because Margin watches the path and not one particular inode.

What the user sees:

1. Margin notices the change within a fraction of a second (it watches the file, and also polls every 1.5 seconds as a safety net).
2. If the user has **no unsaved typing**, the new text appears in place. Only the part that changed is replaced, so the cursor, selection and scroll position stay where they were. A brief "Reloaded from disk" shows in the status bar.
3. The whole reload is **one undo step** named "Reload from Disk". The user presses Cmd-Z to get their old text back.
4. No dialog, no focus change.

Margin re-reads the encoding and line ending style from the new bytes each time, so you can change them on purpose. If you rewrite a file in a way Margin cannot read as text (for example it now contains NUL bytes), Margin leaves the text alone and shows a message.

### When both sides change at once

If the user has unsaved typing at the moment your change lands, Margin does not guess. It shows a slim bar over the editor:

> This file changed on disk.  **Keep Mine**  **Load Theirs**

- **Keep Mine** writes the user's text over yours.
- **Load Theirs** replaces the user's text with yours (and is undoable).

Until the user chooses, Margin refuses to autosave over your version, and it will not close or quit silently with the conflict unresolved. If the file goes back to matching what Margin last saw, the bar clears by itself. Nothing is lost on either side.

If the file is deleted or moved away, the bar says "This file was deleted or moved on disk." with **Save Again** and **Close**. Margin waits about a second first, because many tools replace files by deleting and re-creating them. Editors that save by renaming the old file to `name~` and writing a new file at the old path (vim, Emacs) are handled too: Margin keeps following the original path.

### Tips for agents that write files

- **Atomic rename is fine.** Writing a temp file in the same directory and renaming it over the target is safe and is the best way to avoid half-written files.
- **Prefer small, targeted edits over rewriting the whole file.** A small change merges invisibly. A rewrite of the entire file with unrelated differences makes any conflict harder for the user to judge.
- **Write the file in one step.** If you write in several steps, Margin may show an intermediate state.
- **Read before you write.** Margin saves about one second after the user stops typing, so a read right after they typed may be one second behind. Check `unsaved` in `margin current`: if it is `true`, wait a moment, or expect the conflict bar.
- **Do not change encoding or line endings by accident.** Margin keeps the file's own style when it saves. A CRLF file stays CRLF.
- **Do not assume the user is looking at the file you just changed.** Use `margin current --path` to see what is in front, and `margin FILE:LINE` to point them at something.
- **Do not use Margin's own files as an API for writing.** `state.json` is read-only for you. Margin rewrites it constantly.

## Copy for LLM

The user can press **Shift-Cmd-C** (Edit > Copy for LLM) to put this on the clipboard:

````
/Users/you/notes/release-plan.md lines 14-16:
```markdown
- [ ] Run the soak test for 48 hours
- [ ] Tag `v2.4.0`
```
````

- With a selection of one line, the label is `line N`. For several lines it is `lines X-Y`.
- The fence language is `markdown` for Markdown files and `text` for everything else.
- If the selection contains backticks, the fence gets longer than the longest run of backticks inside, so it never breaks.
- With nothing selected, only the file path is copied. For an unsaved document it is `Untitled (not saved)`.
