import Foundation
import UniformTypeIdentifiers

/// What to do with a link clicked in the preview. Pure, so it is unit tested.
nonisolated enum LinkAction: Equatable, Sendable {
    case openExternal(URL)     // http, https, mailto only
    case openInMargin(URL)     // local text files
    case reveal(URL)           // any other local file: show it in Finder, never run or open it
    case ignore
}

nonisolated enum LinkRouter {
    static func route(_ url: URL) -> LinkAction {
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto":
            return .openExternal(url)
        case "file":
            if url.fragment != nil && url.pathExtension.isEmpty { return .ignore }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if exists && isDir.boolValue { return .reveal(url) }
            if isPlainText(url) { return .openInMargin(url.standardizedFileURL) }
            return exists ? .reveal(url) : .ignore
        default:
            return .ignore
        }
    }

    static func isPlainText(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["md", "markdown", "mdown", "mkd", "mkdn", "txt", "text"].contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .plainText)
    }
}

nonisolated enum ImageAccess {
    /// The file the preview may serve for a `margin-file://` URL, or nil. Any readable image file may be shown
    /// (the preview cannot run script, so an image cannot be sent anywhere); nothing else is ever served.
    /// The type check is made after symlinks are resolved, so a `.png` link to a text file is refused.
    static func resolve(_ url: URL, root: URL?) -> URL? {
        let file = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        guard let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return file
    }
}
