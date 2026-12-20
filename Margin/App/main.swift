import AppKit

let app = NSApplication.shared
if CommandLine.arguments.dropFirst().first == FilePanel.argument {
    do { try FilePanel.runHelper(); exit(0) } catch { exit(1) }
}
_ = MarginDocumentController() // the first controller created becomes NSDocumentController.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
