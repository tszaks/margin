# Security policy

## Supported versions

Only the latest release of Margin gets security fixes.

| Version | Supported |
|---|---|
| 1.x (latest) | Yes |
| Older | No |

## Reporting a vulnerability

Please report security problems privately, not in a public issue.

Use GitHub private vulnerability reporting: open the **Security** tab of this repository and choose **Report a vulnerability**. If that is not available to you, email tyler@szakacsmedia.com.

Please include:

- What you found and what an attacker could do with it.
- Steps to reproduce, or a sample file that triggers it.
- Your macOS version and Margin version (Margin > About Margin).

You can expect a first reply within a few days. Margin is maintained by a small team, so a fix may take longer, but you will get updates. Once a fix is released we will credit you in the changelog unless you prefer to stay anonymous.

## What counts

Margin opens files you choose and shows Markdown in a locked-down preview. These areas matter most:

- Anything that lets a document run script or read files through the preview pane.
- Anything that makes Margin write to a file the user did not ask it to write.
- Data loss: a bug that silently drops or corrupts the text of a file. These are treated as high priority even when they are not exploitable.
- The `margin://` URL scheme and the `margin` command opening or exposing more than intended.

The optional [remote companion](docs/remote.md) uses SSH and MCP over standard input and output. Please report any way to escape the shared folder, expose unrelated tabs or write without permission. See the [FAQ](README.md#faq) for network behavior.
