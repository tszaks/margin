# Building Margin

## Requirements

- **macOS 26 (Tahoe) or later.** Margin's deployment target is macOS 26.0, and the tests run on the Mac you build on.
- **Xcode 26** (the Xcode 26.6 release is what CI uses).
- **[xcodegen](https://github.com/yonaskolb/XcodeGen)**: `brew install xcodegen`. The `.xcodeproj` is generated from `project.yml` and is not checked in.
- Network access the first time you build, so Swift Package Manager can fetch [swift-markdown](https://github.com/swiftlang/swift-markdown), the only dependency.

## Build

```sh
git clone https://github.com/tszaks/margin.git
cd margin
xcodegen generate
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Debug \
  -derivedDataPath build/dd build
```

The app is at `build/dd/Build/Products/Debug/Margin.app`. You can also open `Margin.xcodeproj` in Xcode and press Run.

Run `xcodegen generate` again whenever you add, remove or rename a Swift file or change `project.yml`.

Debug builds are signed ad hoc (`-`). That is enough to run on your own Mac.

## Test

```sh
xcodegen generate
xcodebuild test -project Margin.xcodeproj -scheme Margin \
  -destination 'platform=macOS' -derivedDataPath build/dd
```

Tests are hosted in the app, so a Margin window may flash on screen while they run. The test run does not touch your real `state.json` (the writer is switched off under test).

## Install from source

```sh
scripts/install.sh
```

This builds a Release build, quits a running Margin politely, copies the app to `/Applications/Margin.app` (it refuses to replace anything that is not Margin), registers it with Launch Services and links `margin` into `~/.local/bin`. It signs the copy ad hoc, so it is for your own use. Release builds for other people are made with [scripts/release.sh](releasing.md).

To make Margin the default app for `.md` and `.txt`:

```sh
swift scripts/set-default-app.swift
```

To undo: in Finder select a `.md` file, press Cmd-I, pick another app under "Open with", then click "Change All...".

## Trying a build without installing it

```sh
MARGIN_APP=/path/to/Margin.app cli/margin some-file.md
```

`MARGIN_APP` makes the `margin` command open files in exactly that build, so it does not collide with an installed copy. Note that every copy of Margin writes the same `~/Library/Application Support/Margin/state.json`.

If you built a throwaway copy and want macOS to forget it:

```sh
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u /path/to/Margin.app
```

## Project layout

See the code map in [AGENTS.md](../AGENTS.md#code-map) and the design notes in [architecture.md](architecture.md).
