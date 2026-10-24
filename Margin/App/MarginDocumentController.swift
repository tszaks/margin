import AppKit

/// Lets `margin FILE` open any text file (Dockerfile, .env, .conf, no extension), not only the types
/// declared in Info.plist. Binary files are still refused by the codec with a clear message.
final class MarginDocumentController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        if let type = try? super.typeForContents(of: url), documentClass(forType: type) != nil {
            return type
        }
        return "public.plain-text"
    }
}
