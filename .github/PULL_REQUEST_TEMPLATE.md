## What and why

<!-- What does this change, and why? Link the issue if there is one. -->

## Checklist

- [ ] `xcodegen generate` then the full test suite passes (`xcodebuild test`, see CONTRIBUTING.md)
- [ ] New behavior has a test
- [ ] If this touches saving, reloading, the file watcher or the text codec: the new test **fails without the change**
- [ ] The code matches the surrounding code and stays simple and native (no new dependencies without discussion)
- [ ] User-visible change: added a line under `[Unreleased]` in CHANGELOG.md
- [ ] Docs updated if behavior, the CLI, `state.json` or the URL scheme changed (`docs/`, README)
