# Control Margin over SSH

Use the Mac as the target to work with a live editor. Use a Linux host such as an EC2 VM as the target to work with saved documents. Each command starts a process on the target. An MCP session lasts until its client closes stdin.

| Target | Available by default | With `--write` |
|---|---|---|
| Mac signed in to a desktop with Margin | List, read, current tabs and selection, open at a position | Create, replace |
| Linux or a Mac with `--headless` | List, read | Create, replace |

The optional companion needs Python 3.9+ on the target. There are no pip packages. The Mac CLI wrappers also need Python 3.9+ locally. The normal editor and local file commands work without Python. Use an existing SSH connection with a verified host key and noninteractive authentication. The examples use SSH aliases `vm` and `my-mac`. Replace them and the example paths with your own.

## Copy the configuration from Settings

On the Mac, press **⌘,** and select **Agents**. Choose **This Mac** and a folder, or **SSH host** and enter the alias and folder on the target. For SSH, install the companion on that host first. Use an absolute path or one relative to the SSH login directory.

**Copy Configuration** copies the JSON for a stdio client. It uses this app’s bundled command, so the optional command-line link is unnecessary. Paste the `margin` entry into your client's existing `mcpServers` object if it already has one.

The file editing switch applies to the configuration you copy. It resets when you change targets or close Settings. Copying never contacts a host, edits a client configuration or changes a running session. To remove access, remove the entry from the client and close its session.

## From a Mac to an AWS VM or other Linux machine

From this checkout, copy the one companion file into the SSH user's home directory. The target needs no GUI.

```sh
ssh vm 'python3 --version && mkdir -p ~/.local/bin ~/notes'
scp cli/margin_remote.py vm:.local/bin/margin_remote.py
```

Use `cli/margin` from the checkout or `margin` from a [build](building.md) with the companion. Relative roots on the other machine start in the SSH login directory, usually home. Use an absolute path if unsure.

```sh
cli/margin remote --host vm --root notes list
printf '# Plan\n' | cli/margin remote --host vm --root notes --write create plan.md
cli/margin remote --host vm --root notes read plan.md
cli/margin remote --host vm --root notes --write edit plan.md
```

`edit` opens a private temporary copy in the local Mac editor. Save and close the document, then type `send` in the terminal to upload. Anything else cancels. If the saved remote content changed, read it again and merge your changes. The printed temporary path keeps your copy available until you remove it or the OS clears temporary files. Only the selected file is copied. Relative images and links may be missing. There is no continuous sync.

To use a local MCP client with the same VM, configure a stdio server. This example assumes a build installed in Applications and allows writes.

```json
{
  "mcpServers": {
    "vm-notes": {
      "command": "/Applications/Margin.app/Contents/Resources/margin",
      "args": ["mcp", "--host", "vm", "--root", "notes", "--write"]
    }
  }
}
```

A client on Linux can also run `python3 -I ~/.local/bin/margin_remote.py --root ~/notes mcp` directly. Use absolute paths for clients that launch processes without a shell.

## From a VM or another computer to a Mac

Use an SSH connection that reaches the signed-in Mac account. A private network works if the Mac is behind a home router. An outbound SSH connection to the VM alone does not provide a return route. Margin changes no SSH or firewall settings.

With a build installed on the Mac, a person can run these commands from a terminal on the other computer.

```sh
ssh -T my-mac '/Applications/Margin.app/Contents/Resources/margin remote --root "$HOME/Notes" current'
ssh -T my-mac '/Applications/Margin.app/Contents/Resources/margin remote --root "$HOME/Notes" open plan.md 42 7'
```

For an agent, the MCP client needs only an SSH executable. This example uses [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports#stdio). It provides no HTTP URL.

```json
{
  "mcpServers": {
    "mac-editor": {
      "command": "ssh",
      "args": ["-T", "-o", "BatchMode=yes", "my-mac",
               "/Applications/Margin.app/Contents/Resources/margin mcp --root /Users/you/Notes"]
    }
  }
}
```

To try the checkout without installing, substitute the absolute path to `cli/margin` on the Mac. Have Margin installed for opening documents. SSH startup scripts must leave stdout clean. If the shell cannot find Python, check `ssh my-mac 'python3 --version'` and the noninteractive PATH. If macOS denies file access, choose an accessible folder. Opening requires a graphical login. A successful open reports dispatch to macOS. Check `margin_current` after the window updates to confirm the result.

## Limit what an agent can access

Choose a dedicated folder. Sharing the folder makes the contents of every supported document in it available to the client. On Mac, this includes selected text that has yet to be saved. Use `--headless` to disable both editor tools. Omit `--write` to disable file modifications. The client can still change focus using `margin_open` in editor mode.

A normal SSH login can run other commands or choose another root. If an agent has its own SSH key, pin its root and allowed tools on the target with a dedicated [OpenSSH restricted key](https://man.openbsd.org/sshd#AUTHORIZED_KEYS_FILE_FORMAT). For example, the following single `authorized_keys` line forces every session using that key into one read-only Linux MCP workspace. Substitute real paths and the public key. Keep the companion and SSH configuration outside the shared folder.

```text
restrict,command="/usr/bin/python3 -I /home/you/.local/bin/margin_remote.py --root /home/you/notes mcp" ssh-ed25519 PUBLIC_KEY_HERE
```

Use `ssh -T -o BatchMode=yes restricted-alias` as the MCP command for that key. For a Mac, the forced command can instead be `/Applications/Margin.app/Contents/Resources/margin mcp --root /Users/you/Notes`. A forced MCP key only speaks MCP. Use your own login for the human CLI examples.

## Tool reference

| MCP tool | Human command after `margin remote --root DIR` | Result |
|---|---|---|
| `margin_list` | `list [path]` | Direct children, grouped into files and folders |
| `margin_read` | `read path` | Saved text with LF newlines and a SHA-256 revision of the original bytes |
| `margin_current` | `current` | Running status, shared tabs, front cursor and selection. An unshared or untitled front document returns `null`. |
| `margin_open` | `open path [line [column]]` | Ask the target Mac to open a file at a 1-based line and character column |
| `margin_create` | `--write create path` | Create a new file in an existing folder. Fails if it exists. |
| `margin_write` | `--write write path revision` | Replace the saved content after a revision check. Returns the new revision. |

Both write tools take the full new `text` as an MCP argument or piped stdin on the CLI. Read before writing. If the revision is stale, review the newer text before retrying. The companion locks the parent folder for cooperating writers and checks saved bytes again before atomic replacement. Other editors can still save between that check and replacement. Margin's normal [conflict handling](agents.md) applies to unsaved typing.

Paths are relative to the shared root. The companion skips hidden names, symlinks, hard-linked files and non-regular files. It accepts `.md`, `.markdown`, `.mdown`, `.mkd`, `.mkdn`, `.txt` and `.text`. Remote content tools handle UTF-8 up to 1 MiB. Replacements preserve a UTF-8 BOM, uniform LF, CRLF or CR line endings and Unix permission bits. Mixed endings are refused for replacement. Replacing a file creates a new inode and may lose extra metadata such as ACLs and extended attributes. Use the native editor for other encodings or metadata-sensitive files.
