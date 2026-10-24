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
