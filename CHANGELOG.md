# Changelog

All notable changes to Margin are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Margin uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.2.0] - 2026-12-20

### Added
- **First save** suggests an editable file name from the first Markdown H1 or the first non-empty line.

### Fixed
- Margin stays responsive when macOS stalls while loading the Save, Save As, or Open panel.

## [1.1.0] - 2026-12-15

Open **Margin → Settings…** with **⌘,** to adjust the editor, change typing preferences or connect an MCP client.

### Added
- **Editor and Typing** bring font controls, a live text sample, line numbers, Markdown preview, spelling and substitutions into one window.
- **Agents** lets you choose a local folder or SSH host and copy a configuration into your MCP client. File creation and editing are off by default.
- **Remote editing** lets you open a copy of a document from a Linux host in Margin, then send it back over SSH. A revision check protects newer remote edits.

### Installation

Download `Margin-1.1.0.zip`, unzip it and drag Margin into Applications. Requires macOS 26 or later. The optional remote tools require Python 3.9 or later. See the [SSH and MCP setup guide](https://github.com/tszaks/margin/blob/v1.1.0/docs/remote.md).

## [1.0.0] - 2026-10-24

First public release.

### Added
- Native macOS 26 editor for `.md` and `.txt` files, built on AppKit with `NSDocument` and TextKit 1.
- Plain text only. Margin keeps each file's encoding (UTF-8, UTF-8 with BOM, UTF-16 with BOM, Windows-1252, Mac Roman) and its line ending style (LF, CRLF, CR). Smart quotes, smart dashes and auto-correct are off by default.
- Live Markdown styling while you type, and an optional preview pane (Shift-Cmd-P) with a locked-down web view.
- Tabs, find and replace, spell check, optional line numbers, a status bar (words, characters, line and column, encoding, line ending), and always-wrapping text in a thin TextEdit-style window.
- Autosave about one second after you stop typing, so other programs always read your latest text.
- Live reload: when another program changes an open file, the new text appears at once and one Cmd-Z undoes it. If you have unsaved typing at the same moment, a non-blocking bar offers Keep Mine or Load Theirs. Nothing is overwritten silently.
- Made for AI coding agents: `margin current` and `state.json` describe the front file, cursor and selection; `margin FILE:LINE[:COL]`, `margin new FILE` and the `margin://open` URL scheme open files at a position; Copy for LLM (Shift-Cmd-C) copies the path, line range and a fenced code block.
- A `margin` command line tool, bundled inside the app, with Margin > Install Command Line Tool... to link it into `~/.local/bin`.
- Signed with a Developer ID certificate, hardened runtime on, and notarized.
