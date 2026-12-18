<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Margin app icon">
</p>

<h1 align="center">Margin</h1>

<p align="center">
  A fast, native Mac editor for Markdown and plain text, made to sit next to your AI coding agents.
</p>

<p align="center">
  <a href="https://github.com/tszaks/margin/actions/workflows/ci.yml"><img src="https://github.com/tszaks/margin/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/tszaks/margin/releases/latest"><img src="https://img.shields.io/github/v/release/tszaks/margin" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/tszaks/margin" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26 or later">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
    <img src="docs/images/hero-light.png" width="860" alt="Margin showing a Markdown note with the live preview pane open">
  </picture>
</p>

Margin opens `.md` and `.txt` files and gets out of the way. It never turns your text into rich text, never swaps your quotes for curly ones, and keeps the file exactly as it was: same encoding, same line endings, same last line.

It is also built for working with AI agents such as Claude Code, Codex and Cursor. When an agent edits a file you have open, you see the change at once, and one Cmd-Z undoes it.

## Features

- **Plain text, kept as it was.** UTF-8, UTF-16 (with BOM), Windows-1252 and Mac Roman files are saved back in the same encoding. LF, CRLF and CR line endings are preserved. Smart quotes, smart dashes and auto-correct are off.
- **Thin, quiet window.** A TextEdit-style window with tabs, find and replace, spell check, and text that always wraps (no sideways scrolling).
- **Live Markdown styling** while you type: headings, bold, italic, code, links, lists.
- **Optional preview pane** next to the text. Toggle it with Shift-Cmd-P. Local images show up; scripts never run.
- **Status bar** with words, characters, line and column, encoding and line ending.
- **First save.** Margin suggests an editable name from the first Markdown H1 or the first non-empty line, skipping YAML front matter and fenced code. File Format sets the extension.
- **Autosave.** About one second after you stop typing, the file on disk is up to date.
- **Light and dark**, with native macOS controls.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/editor-dark.png">
    <img src="docs/images/editor-light.png" width="640" alt="Margin editing meeting notes in Markdown">
  </picture>
</p>

## Made for AI agents

Margin treats a coding agent as a normal collaborator that happens to write to your files.

- **Edits appear live.** When an agent (or any other program) changes a file you have open, the new text shows up with no dialog. Undo with Cmd-Z.
- **Your typing is always on disk.** Margin saves about one second after you stop, so an agent that reads the file sees your latest text.
- **Conflicts never lose data.** If a file changes on disk while you have unsaved typing, a bar offers **Keep Mine** or **Load Theirs**. Margin never overwrites either side silently.
- **Agents can see what you are looking at.** `margin current` prints the front file, your cursor and your selection as JSON.
- **Agents can show you a place.** `margin notes.md:42` opens a file at line 42.
- **Copy for LLM** (Shift-Cmd-C) copies the path, the line numbers and the selected text in a fenced code block, ready to paste into a chat.

Here is real output from `margin current`, trimmed:

```json
{
  "app" : "Margin",
  "front" : {
    "cursor" : { "column" : 5, "line" : 14 },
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
  "pid" : 4242,
  "running" : true,
  "schema" : 1,
  "updated" : "2026-10-24T14:03:11Z"
}
```

The full guide, with every field, the URL scheme and how conflicts work, is in [docs/agents.md](docs/agents.md).

## Install

Margin needs **macOS 26 (Tahoe) or later**.

**Download.** Get `Margin-<version>.zip` from the [latest release](https://github.com/tszaks/margin/releases/latest), unzip it, and drag `Margin.app` to `/Applications`. Releases are signed with a Developer ID certificate and notarized by Apple.

**Build from source.** See [docs/building.md](docs/building.md). In short:

```sh
brew install xcodegen
git clone https://github.com/tszaks/margin.git
cd margin
scripts/install.sh
```

There is no Homebrew cask yet.

## Command line tool

The `margin` command lives inside the app. Either choose **Margin > Install Command Line Tool...** from the menu, or link it yourself:

```sh
mkdir -p ~/.local/bin
ln -s /Applications/Margin.app/Contents/Resources/margin ~/.local/bin/margin
```

Make sure `~/.local/bin` is on your `PATH` (add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc`). You can link into `/usr/local/bin` instead, which is usually on `PATH` already but may need `sudo`.

| Command | What it does |
|---|---|
| `margin` | Open Margin |
| `margin notes.md` | Open a file |
| `margin notes.md:42` | Open a file at line 42 (`:42:7` adds a column) |
| `margin new ideas/today.md` | Create a file (and its folder) if missing, then open it |
| `margin current` | Print what is open, as JSON |
| `margin current --path` | Print only the front file's path |
| `margin current --selection` | Print only the selected text |
| `margin mcp --root ~/Notes` | Start an MCP session scoped to your notes |
| `margin remote --host vm --root notes list` | List documents on an SSH host |

To make Margin the app that opens `.md` and `.txt` files, run `swift scripts/set-default-app.swift` from a checkout, or use Finder's Get Info > Open with > Change All.

## Settings

Choose **Margin > Settings…** or press **⌘,**. The **Editor** pane previews the font and text size and controls line numbers and Markdown preview. **Typing** groups spelling, grammar and substitutions. These preferences also follow changes in the Edit and View menus.

In **Agents**, choose a local folder or enter an SSH host and folder, then copy the MCP configuration into your client. File creation and editing are off by default. See [Remote setup](docs/remote.md) for the target requirements.

## Remote control

An agent on a VM can ask Margin on your Mac to show a line, read the selection or edit a shared file. In the other direction, you can open a copy of a Linux file in Margin, edit it and send it back over SSH. Linux runs the headless companion. The editor window stays on the Mac.

The optional companion needs Python 3.9+ and uses only the standard library. File writes require `--write`. See [Remote setup](docs/remote.md) for both directions, an MCP configuration and the file limits.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| Cmd-N | New document |
| Cmd-T | New tab |
| Cmd-O | Open |
| Cmd-S | Save (Margin also saves by itself) |
| Shift-Cmd-S | Duplicate |
| Cmd-F | Find |
| Option-Cmd-F | Find and replace |
| Cmd-G / Shift-Cmd-G | Find next / previous |
| Cmd-E | Use selection for find |
| Cmd-J | Jump to selection |
| **Shift-Cmd-C** | **Copy for LLM** |
| **Shift-Cmd-P** | **Show or hide the Markdown preview** |
| Cmd-= / Cmd-- / Cmd-0 | Bigger / smaller / actual size text |
| Ctrl-Tab / Shift-Ctrl-Tab | Next / previous tab |
| Ctrl-Cmd-F | Full screen |

The View menu also has Show Line Numbers (off by default) and Use Monospaced Font. Your choices are remembered.

## FAQ

**Why not TextEdit?**
TextEdit is fine for notes, but it makes you choose between rich text and plain text, it can change quotes and dashes, and it asks questions when a file changes on disk. Margin is plain text only, tells you nothing you do not need, and treats files changing under it (from an agent, a formatter, `git checkout`) as normal.

**Does Margin phone home?**
There is no analytics, crash reporting or update check. The preview can load `https://` images referenced in Markdown. It blocks `http://` images and scripts. When you explicitly run a remote command with `--host`, the companion uses SSH to contact that host. Margin never starts a network listener.

**Where does Margin keep its settings and data?**
- Preferences (font size, line numbers, preview): `~/Library/Preferences/com.szakacsmedia.margin.plist`
- What is open, for agents: `~/Library/Application Support/Margin/state.json`
- Window restoration: `~/Library/Saved Application State/com.szakacsmedia.margin.savedState`

Your documents stay where they are. Margin does not copy them anywhere.

**Will Margin change my files just by opening them?**
It only writes after you edit. When it saves, it uses the file's own encoding. A file with mixed line endings is saved with its most common style, so every line ends the same way.

**Does it open binary files?**
No. A file that looks binary (it contains NUL bytes) is refused with a message instead of being shown as garbage.

**Does it work on older macOS?**
No. Margin targets macOS 26 and later.

## Contributing

Bug reports and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. Security problems go through [SECURITY.md](SECURITY.md). Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

Docs: [agents guide](docs/agents.md) · [architecture](docs/architecture.md) · [building](docs/building.md) · [releasing](docs/releasing.md) · [changelog](CHANGELOG.md)

## License

[MIT](LICENSE) © 2026 Szakacs Media LLC
