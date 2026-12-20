import AppKit

/// Lets `margin FILE` open any text file (Dockerfile, .env, .conf, no extension), not only the types
/// declared in Info.plist. Binary files are still refused by the codec with a clear message.
final class MarginDocumentController: NSDocumentController {
    override func beginOpenPanel(completionHandler: @escaping ([URL]?) -> Void) {
        let window = NSApp.mainWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain }
        FilePanel.present(.open, on: window) { completionHandler($0?.urls) }
    }

    override func typeForContents(of url: URL) throws -> String {
        // public.data is declared only so Finder can open extensionless files here; keep treating them as plain text.
        if let type = try? super.typeForContents(of: url), type != "public.data", documentClass(forType: type) != nil {
            return type
        }
        return "public.plain-text"
    }
}
