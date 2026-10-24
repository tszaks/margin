import Foundation

nonisolated struct MarginOpenRequest: Equatable, Sendable {
    var path: String
    var line: Int?
    var column: Int?
}

nonisolated enum MarginURL {
    /// margin://open?path=<percent-encoded absolute path>&line=N&column=M
    static func parse(_ url: URL) -> MarginOpenRequest? {
        guard url.scheme?.lowercased() == "margin",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.host?.lowercased() == "open" || comps.path == "/open" else { return nil }
        let items = comps.queryItems ?? []
        guard let path = items.first(where: { $0.name == "path" })?.value, path.hasPrefix("/") else { return nil }
        func number(_ name: String) -> Int? {
            guard let v = items.first(where: { $0.name == name })?.value, let n = Int(v), n > 0 else { return nil }
            return n
        }
        return MarginOpenRequest(path: path, line: number("line"), column: number("column"))
    }

    static func make(path: String, line: Int? = nil, column: Int? = nil) -> URL? {
        var comps = URLComponents()
        comps.scheme = "margin"
        comps.host = "open"
        var items = [URLQueryItem(name: "path", value: path)]
        if let line { items.append(URLQueryItem(name: "line", value: String(line))) }
        if let column { items.append(URLQueryItem(name: "column", value: String(column))) }
        comps.queryItems = items
        return comps.url
    }
}
