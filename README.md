# Margin

Margin is a small Mac app for plain text and Markdown files (`.md`, `.txt`). It is made to work well with AI helpers such as Claude Code and Codex.

It does not turn your text into rich text. It does not change straight quotes into curly quotes. It keeps the file the way it was: same text encoding, same line endings, same last line.

## What it does
- Opens `.md`, `.txt` and most other text files. Tabs, find and replace, spell check, line numbers.
- **Markdown files** look nicer while you type: bigger headings, bold, italic, code and links. Turn on a live preview next to the text with Shift-Cmd-P.
- **Saves for you.** About one second after you stop typing, the file on disk is up to date. So an AI helper that reads the file always sees your latest text.
- **Live reload.** When an AI helper (or any other app) changes the file you have open, you see the new text at once. No pop-up. Press Cmd-Z if you do not like the change.
- If you have unsaved typing at the exact moment a file changes, a bar appears at the top: **Keep Mine** or **Load Theirs**.
- A status bar shows words, characters, line and column, text encoding, and line ending type.

## Shortcuts
| Keys | What it does |
|---|---|
| Cmd-N | New document |
| Cmd-T | New tab |
| Cmd-O | Open a file |
| Cmd-S | Save (Margin also saves by itself) |
| Cmd-F | Find |
| Cmd-Option-F | Find and replace |
| Cmd-G | Find next (Shift-Cmd-G for the one before) |
| **Shift-Cmd-C** | **Copy for LLM** (see below) |
| Shift-Cmd-P | Show or hide the Markdown preview |
| Cmd-= (or Cmd-+) | Bigger text |
| Cmd-- | Smaller text |
| Cmd-0 | Normal text size |

The View menu also has: Show Line Numbers, Wrap Lines, Use Monospaced Font. Your choices are remembered. Smart quotes, smart dashes and auto-correct are OFF. You can turn them on in Edit > Substitutions.

## Copy for LLM
Select some text and press Shift-Cmd-C (or click the clipboard button in the toolbar). Margin copies the file path, the line numbers, and the text in a code block, like this:

````
/Users/tyler/notes/plan.md lines 12-20:
```markdown
...the text you selected...
```
````

With nothing selected, it copies only the full file path. Paste it into Claude Code or Codex.

## The `margin` command
After installing, you can type this in the Terminal:

| Command | What it does |
|---|---|
| `margin` | Open Margin |
| `margin notes.md` | Open a file |
| `margin notes.md:42` | Open a file and jump to line 42 |
| `margin new ideas/today.md` | Make a new file (and its folder) and open it |
| `margin current` | Show what is open in Margin (for AI helpers) |
| `margin current --path` | Show only the path of the front file |
| `margin current --selection` | Show only the text you selected |
| `margin --help` | Short help |

Margin also writes what is open to `~/Library/Application Support/Margin/state.json`. `AGENTS.md` explains this for AI helpers.

## Install
1. Run `scripts/install.sh`. It builds Margin, puts it in Applications, and links the `margin` command.
2. To make Margin the app that opens `.md` and `.txt` files, run `swift scripts/set-default-app.swift`.
3. To undo step 2: in Finder, select a `.md` file, press Cmd-I, choose another app under "Open with", then click "Change All...".
