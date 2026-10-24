# Margin

A native macOS editor for `.md` and `.txt` files, built for working with LLM agents. AppKit, `NSDocument` + `NSTextView` (TextKit 1), no storyboards. Local git repo only.

## Build, test, install
- Project file comes from `project.yml`: `xcodegen generate` (the `.xcodeproj` is git-ignored).
- Build: `xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Debug -derivedDataPath /tmp/margin-builder/dd build`
- Test: same command with `test` instead of `build`. Logic that does not need AppKit lives in pure structs (`TextFileCodec`, `LineTable`, `CopyForLLM`, `MarginState`, `MarkdownTokenizer`, `MarginURL`) and is unit tested in `MarginTests/`.
- Install (Release build, copy to `/Applications`, register, link the CLI): `scripts/install.sh`. Make Margin the default app for `.md`/`.txt`: `swift scripts/set-default-app.swift`. Both are manual steps; do not run them from an agent without being asked.
- Test one build without registering it: `MARGIN_APP=/path/to/Margin.app cli/margin FILE`.
- Quit a running Margin politely: `osascript -e 'tell application id "com.szakacsmedia.margin" to quit'`. Never `pkill`.
- New Swift files need `xcodegen generate` before they build.

## Code map
- `Margin/Document/`: `TextDocument` (save, quick save, disk watching, reload), `TextFileCodec` (encoding and line endings), `LineTable`, `FileWatcher`.
- `Margin/Editor/`: `EditorViewController` (window content), `MarginTextView`, `LineNumberRuler`, `StatusBarView`, `ChangeBarView`, `Preferences`.
- `Margin/Markdown/`: `MarkdownTokenizer` (pure), `MarkdownStyler`, `HTMLRenderer` + `MarkdownRenderer` (preview HTML).
- `Margin/LLM/`: `StateWriter` + `StateModel` (state.json), `CopyForLLM`, `MarginURL`.
- `cli/margin`: the `margin` shell command. `Margin/App/`: app delegate, menu, entry point.

## For LLM agents using Margin
Tyler edits `.md`/`.txt` files in Margin. You can see what he has open and change files while they are open.

- **What is open:** `margin current` prints JSON. `margin current --path` prints only the front file's path. `margin current --selection` prints only the text he has selected. If Margin is not running it prints `{"app":"Margin","running":false}`.
- **Same data, no command:** `~/Library/Application Support/Margin/state.json`, rewritten within about 150 ms of any change. Schema 1:
  ```json
  {"app":"Margin","schema":1,"running":true,"pid":123,"updated":"2026-10-24T14:03:11Z",
   "front":{"path":"/abs/notes.md","name":"notes.md","kind":"markdown","unsaved":false,"lineCount":120,
            "cursor":{"line":12,"column":4},
            "selection":{"startLine":12,"endLine":20,"text":"...","truncated":false}},
   "open":[{"path":"/abs/notes.md","name":"notes.md","kind":"markdown","unsaved":false,"front":true}]}
  ```
  Lines and columns start at 1; a column counts characters (grapheme clusters), not bytes or UTF-16 units, and `FILE:LINE:COL` uses the same unit. `cursor` is the end of the selection (the caret). `selection` is `null` when nothing is selected; its text is cut at 20000 characters (`truncated: true`). Untitled documents have `"path": null`. `open` is in window order, front first. `lineCount` counts the empty last line after a final newline, like the line-number gutter. When Margin quits it writes `"running": false` with an empty `open`. Check `running` and that `pid` is alive before you trust the file.
- **Show Tyler a place:** `margin /abs/path/notes.md:120` (or `:120:7` for a column) opens the file at that line, centered. Only a trailing `:digits` counts as a line. `margin new path/to/file.md` creates a missing file (never overwrites) and opens it.
- **Editing open files:** just write the file (plain write, append, `sed -i ''`, or temp file + rename all work). Within about a second the change appears live in Tyler's window, with no dialog, and he can undo it with Cmd-Z. Margin saves his own typing to disk about 1 second after he stops, so what you read from disk is current.
- **If he has unsaved typing at the same moment** you write, Margin does not overwrite either side: it shows a bar ("This file changed on disk" with Keep Mine / Load Theirs). Prefer small, targeted edits over rewriting whole files.
- Files keep their encoding, main line-ending style (LF/CRLF/CR) and final newline when Margin saves them. A file with mixed endings is saved with its dominant style; a lone `\r` inside an LF or CRLF file is kept as a character, not turned into a line break.
- Margin only opens regular files (not folders, pipes, devices).
