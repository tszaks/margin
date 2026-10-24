import Foundation

/// Sorted array of line-start offsets (UTF-16 units). Lines are separated by "\n" only.
nonisolated struct LineTable: Equatable, Sendable {
    private(set) var starts: [Int] = [0]

    init() {}

    init(text: String) {
        rebuild(from: text as NSString)
    }

    init(_ ns: NSString) {
        rebuild(from: ns)
    }

    var lineCount: Int { starts.count }

    mutating func rebuild(from ns: NSString) {
        var result = [0]
        let length = ns.length
        let chunk = 65_536
        var buffer = [unichar](repeating: 0, count: chunk)
        var offset = 0
        while offset < length {
            let n = min(chunk, length - offset)
            ns.getCharacters(&buffer, range: NSRange(location: offset, length: n))
            for i in 0..<n where buffer[i] == 0x0A {
                result.append(offset + i + 1)
            }
            offset += n
        }
        starts = result
    }

    /// 0-based line containing the offset.
    func line(containing offset: Int) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func lineStart(_ line: Int) -> Int {
        starts[max(0, min(line, starts.count - 1))]
    }

    /// Update after an edit. `oldRange` is in the old text, `newLength` is the length that replaced it,
    /// and `text` is the new full text.
    mutating func edit(oldRange: NSRange, newLength: Int, in text: NSString) {
        let delta = newLength - oldRange.length
        let loc = oldRange.location
        let oldEnd = loc + oldRange.length
        let lo = firstIndex(greaterThan: loc)
        let hi = firstIndex(greaterThan: oldEnd)
        var middle = [Int]()
        if newLength > 0 {
            var buffer = [unichar](repeating: 0, count: newLength)
            text.getCharacters(&buffer, range: NSRange(location: loc, length: newLength))
            for i in 0..<newLength where buffer[i] == 0x0A { middle.append(loc + i + 1) }
        }
        starts.replaceSubrange(lo..<hi, with: middle)
        if delta != 0 {
            for i in (lo + middle.count)..<starts.count { starts[i] += delta }
        }
    }

    private func firstIndex(greaterThan value: Int) -> Int {
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] > value { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}
