// Makes Margin the default app for Markdown and plain text files, then prints what macOS now picks.
// Run by hand:  swift scripts/set-default-app.swift
// Undo for one file type: Finder > Get Info > Open with > pick the old app > Change All...
import AppKit
import UniformTypeIdentifiers

let appURL = URL(fileURLWithPath: "/Applications/Margin.app")
guard FileManager.default.fileExists(atPath: appURL.path) else {
    print("Margin is not installed at \(appURL.path). Run scripts/install.sh first.")
    exit(1)
}

var types: [UTType] = [.plainText, .data]  // .data = files with no extension
if let markdown = UTType("net.daringfireball.markdown") { types.insert(markdown, at: 0) }

var pending = types.count
var failed = false
for type in types {
    NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: type) { error in
        if let error {
            failed = true
            print("FAILED  \(type.identifier): \(error.localizedDescription)")
        } else {
            print("OK      \(type.identifier) -> Margin")
        }
        pending -= 1
    }
}
let deadline = Date().addingTimeInterval(30)
while pending > 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
if pending > 0 { print("Timed out waiting for macOS to answer."); failed = true }

// Check by asking LaunchServices which app opens a real .md and .txt file.
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-default-check-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for name in ["check.md", "check.txt"] {
    let file = dir.appendingPathComponent(name)
    try? "check\n".write(to: file, atomically: true, encoding: .utf8)
    let app = NSWorkspace.shared.urlForApplication(toOpen: file)
    print("\(name) opens with: \(app?.path ?? "nothing")")
}
try? FileManager.default.removeItem(at: dir)
exit(failed ? 1 : 0)
