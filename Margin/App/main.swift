import AppKit

let app = NSApplication.shared
_ = MarginDocumentController() // the first controller created becomes NSDocumentController.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
