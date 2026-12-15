# Changelog

All notable changes to Margin are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Margin uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- Margin > Settings… (⌘,) groups editor and typing preferences and lets you copy MCP configurations for local folders and SSH hosts.
- Optional SSH and MCP control for Margin on macOS and shared text folders on Linux. Edit a remote copy in Margin and send it back with a revision check.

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
