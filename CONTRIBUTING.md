# Contributing to Margin

Thanks for helping. Margin is a small app with a narrow job, so the bar for changes is: does it keep the app **fast, simple and native**, and does it keep user data safe?

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you start

- For bugs, open an issue with the template. A small sample file that triggers it is the most useful thing you can attach.
- For features, open an issue first and describe the problem you want to solve. Margin says no to a lot of good ideas to stay small (plain text only, no plugins, no sync, no accounts).
- Small fixes (typos, clear bugs) can go straight to a pull request.
- Security problems go through [SECURITY.md](SECURITY.md), not a public issue.

## Setup

You need macOS 26, Xcode 26 and xcodegen (`brew install xcodegen`). Full steps are in [docs/building.md](docs/building.md). In short:

```sh
git clone https://github.com/tszaks/margin.git
cd margin
xcodegen generate
open Margin.xcodeproj      # or build from the command line, below
```

Run `xcodegen generate` again after adding, removing or renaming files, or after changing `project.yml`. The `.xcodeproj` is generated and git-ignored.

## Run the tests

```sh
xcodebuild test -project Margin.xcodeproj -scheme Margin \
  -destination 'platform=macOS' -derivedDataPath build/dd
```

Run the whole suite before you open a pull request. A Margin window may flash while the tests run; that is normal.

## Code style

- **Match the surrounding code.** Same naming, same comment density, same idiom as the file you are editing. There is no formatter to run, so read the neighbors.
- **Keep it simple and native.** Use AppKit and Foundation. Prefer a small pure type with a unit test over logic inside a view controller. No new dependencies without discussion.
- Comments explain *why*, not *what*.
- Swift 6 language mode, `MainActor` default isolation (see `project.yml`). Types that must work off the main actor are marked `nonisolated`.

## Data safety

Margin edits people's files while other programs write to the same files. Losing or corrupting text is the worst bug it can have.

**Any change that touches saving, reloading, the file watcher, conflict handling or the text codec needs a test that fails without the change.** Write the test first, watch it fail, then make the change. Reviewers will check this. Look at `MarginTests/DataLossTests.swift` and `ReviewTwoTests.swift` for the style.

Do not weaken or delete an existing data-loss test to make a change pass. If a test is wrong, say why in the pull request.

## Pull request checklist

- [ ] The full test suite passes locally.
- [ ] New behavior has a test; data-safety changes have a test that fails without the change.
- [ ] The change is small and focused. Unrelated cleanups go in their own pull request.
- [ ] The code matches the surrounding style and adds no dependency.
- [ ] Docs updated if behavior, the CLI, `state.json` or the URL scheme changed.
- [ ] A line added under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md) for anything a user would notice.
- [ ] If the change is visible, a screenshot (light and dark) in the pull request.

## Using AI agents to contribute

Fine, as long as you read and understand what you submit and the checklist above is true. [AGENTS.md](AGENTS.md) tells coding agents how this repository works.

## License

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
