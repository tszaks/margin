import Foundation

nonisolated struct StateCursor: Codable, Equatable, Sendable {
    var line: Int
    var column: Int
}

nonisolated struct StateSelection: Codable, Equatable, Sendable {
    var startLine: Int
    var endLine: Int
    var text: String
    var truncated: Bool
}

nonisolated struct StateFront: Equatable, Sendable {
    var path: String?
    var name: String
    var kind: String
    var unsaved: Bool
    var lineCount: Int
    var cursor: StateCursor
    var selection: StateSelection?
}

nonisolated extension StateFront: Encodable {
    enum CodingKeys: String, CodingKey { case path, name, kind, unsaved, lineCount, cursor, selection }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let path { try c.encode(path, forKey: .path) } else { try c.encodeNil(forKey: .path) }
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encode(unsaved, forKey: .unsaved)
        try c.encode(lineCount, forKey: .lineCount)
        try c.encode(cursor, forKey: .cursor)
        if let selection { try c.encode(selection, forKey: .selection) } else { try c.encodeNil(forKey: .selection) }
    }
}

nonisolated struct StateOpenEntry: Equatable, Sendable {
    var path: String?
    var name: String
    var kind: String
    var unsaved: Bool
    var front: Bool
}

nonisolated extension StateOpenEntry: Encodable {
    enum CodingKeys: String, CodingKey { case path, name, kind, unsaved, front }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let path { try c.encode(path, forKey: .path) } else { try c.encodeNil(forKey: .path) }
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encode(unsaved, forKey: .unsaved)
        try c.encode(front, forKey: .front)
    }
}

nonisolated struct MarginState: Sendable, Equatable {
    static let schema = 1
    static let selectionCap = 20_000

    var running: Bool
    var pid: Int32
    var updated: String
    var front: StateFront?
    var open: [StateOpenEntry]

    static func stopped(pid: Int32, updated: String) -> MarginState {
        MarginState(running: false, pid: pid, updated: updated, front: nil, open: [])
    }

    static func timestamp(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

nonisolated extension MarginState: Encodable {
    enum CodingKeys: String, CodingKey { case app, schema, running, pid, updated, front, open }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("Margin", forKey: .app)
        try c.encode(Self.schema, forKey: .schema)
        try c.encode(running, forKey: .running)
        try c.encode(pid, forKey: .pid)
        try c.encode(updated, forKey: .updated)
        if let front { try c.encode(front, forKey: .front) } else { try c.encodeNil(forKey: .front) }
        try c.encode(open, forKey: .open)
    }
}

/// Pure helpers that turn an offset or range into 1-based line/column numbers.
nonisolated enum TextPosition {
    /// Columns count user-visible characters (grapheme clusters), 1-based, not UTF-16 units.
    static func cursor(table: LineTable, text: NSString, offset: Int) -> StateCursor {
        let line = table.line(containing: offset)
        let start = table.lineStart(line)
        let length = max(0, min(offset, text.length) - start)
        var column = length + 1
        if length > 0, length <= 200_000 { column = text.substring(with: NSRange(location: start, length: length)).count + 1 }
        return StateCursor(line: line + 1, column: column)
    }

    /// UTF-16 offset inside `line` (text without its newline) for a 1-based grapheme column. Clamped to the line end.
    static func utf16Offset(inLine line: String, column: Int) -> Int {
        var index = line.startIndex
        var n = 0
        while n < column - 1, index < line.endIndex { index = line.index(after: index); n += 1 }
        return line.utf16.distance(from: line.startIndex, to: index)
    }

    /// Lines are 1-based. A selection that ends right after a newline ends on the previous line.
    static func lineRange(table: LineTable, range: NSRange) -> (start: Int, end: Int) {
        let start = table.line(containing: range.location) + 1
        guard range.length > 0 else { return (start, start) }
        let end = table.line(containing: range.location + range.length - 1) + 1
        return (start, max(start, end))
    }

    static func selection(table: LineTable, text: NSString, range: NSRange, cap: Int = MarginState.selectionCap) -> StateSelection? {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        let (start, end) = lineRange(table: table, range: range)
        var take = min(range.length, cap)
        if take < range.length, take > 0 {
            // do not cut a surrogate pair or a composed character in half
            let composed = text.rangeOfComposedCharacterSequence(at: range.location + take - 1)
            if NSMaxRange(composed) > range.location + take { take = composed.location - range.location }
        }
        let sub = text.substring(with: NSRange(location: range.location, length: take))
        return StateSelection(startLine: start, endLine: end, text: sub, truncated: take < range.length)
    }
}
