# Margin

A native macOS 26 editor for `.md` and `.txt` files, built for working with AI agents. AppKit, `NSDocument` + `NSTextView` (TextKit 1), no storyboards. Swift 6, one dependency (swift-markdown, used only to parse for the preview).

This file is for AI agents that work **on** Margin's code. If you are an agent that **uses** Margin (reads what is open, edits open files), read [docs/agents.md](docs/agents.md) instead.

## Build, test, install
- The project file comes from `project.yml`: `xcodegen generate`. The `.xcodeproj` is git-ignored. New, removed or renamed Swift files need `xcodegen generate` before they build.
- Build: `xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Debug -derivedDataPath build/dd build`
- Test: the same command with `test` instead of `build`, plus `-destination 'platform=macOS'`. Run the **whole** suite before you say something works.
- Test the optional SSH/MCP companion with `python3 -B cli/test_margin_remote.py` on macOS or Linux. Keep its Python standard-library code in `cli/margin_remote.py` separate from the native app and local editor commands.
- Logic that does not need AppKit lives in pure types and is unit tested in `MarginTests/`: `TextFileCodec`, `LineTable`, `CopyForLLM`, `MarginState`/`TextPosition`, `MarkdownTokenizer`, `MarginURL`, `LinkRouter`. Prefer adding logic there over adding it to a view controller.
- Install a Release build to `/Applications` (registers it, links the CLI): `scripts/install.sh`. Make Margin the default app for `.md`/`.txt`: `swift scripts/set-default-app.swift`. Both change the user's machine; do not run them unless asked.
- Release builds, signing and notarization: `scripts/release.sh` and [docs/releasing.md](docs/releasing.md). Do not run the notarization step or publish anything unless asked.
- Try one build without registering it: `MARGIN_APP=/path/to/Margin.app cli/margin FILE`.
- Quit a running Margin politely with `osascript -e 'tell application id "com.szakacsmedia.margin" to quit'`, and only a copy you started. Never `pkill`. The user may have their own Margin open with unsaved work.
- Every copy of Margin writes the same `~/Library/Application Support/Margin/state.json`. If you run a test copy, restore that file afterwards if you care about the user's state.

## Code map
- `Margin/Document/`: `TextDocument` (save, quick save, disk watching, reload, conflicts), `TextFileCodec` (encoding and line endings), `LineTable`, `FileWatcher`, `TextStats`.
- `Margin/Editor/`: `EditorViewController` (window content), `MarginTextView`, `LineNumberRuler`, `StatusBarView`, `ChangeBarView` (the Keep Mine / Load Theirs bar), `Preferences`.
- `Margin/Markdown/`: `MarkdownTokenizer` (pure), `MarkdownStyler`, `HTMLRenderer` + `MarkdownRenderer` (preview HTML and its CSP).
- `Margin/Preview/`: `PreviewView` (locked-down `WKWebView`), `LinkRouter`, image access rules.
- `Margin/LLM/`: `StateWriter` + `StateModel` (`state.json`), `CopyForLLM`, `MarginURL`.
- `Margin/App/`: app delegate, main menu, entry point. `cli/margin`: the `margin` shell command (bundled into the app as a resource).
- Design notes: [docs/architecture.md](docs/architecture.md).

## Conventions
- Match the surrounding code: naming, comment density, idiom. Comments say **why**, not what.
- Keep it simple and native. Use AppKit/Foundation before adding a dependency. Do not add dependencies without discussion.
- Plain text only. Never introduce rich text, smart substitutions on by default, or anything that rewrites the user's text on its own.
- **Data safety comes first.** Any change that touches saving, reloading, the file watcher, conflict handling or the codec needs a test that **fails without the change**. Do not weaken a data-loss test to make a change pass.
- The preview must stay locked down: no script, no navigation away from its own template, no network except `https` images. Do not loosen the CSP or `LinkRouter` without a test.
- Margin makes no network requests of its own. Do not add any (analytics, update checks, crash reporting).
- Keep `cli/margin` dependency free (bash and macOS built-ins) and independent of where the repo lives: it runs from a symlink into the app bundle.
- Update the docs (`README.md`, `docs/`) and `CHANGELOG.md` when you change behavior, the CLI, the `state.json` schema or the URL scheme.
