import Foundation

nonisolated enum TextStats {
    /// Words are runs of non-whitespace. Characters count user-visible characters for small texts
    /// and UTF-16 units for very large ones (to stay fast).
    static func count(_ ns: NSString) -> (words: Int, characters: Int) {
        let length = ns.length
        var words = 0
        var inWord = false
        let chunk = 65_536
        var buffer = [unichar](repeating: 0, count: chunk)
        var offset = 0
        while offset < length {
            let n = min(chunk, length - offset)
            ns.getCharacters(&buffer, range: NSRange(location: offset, length: n))
            for i in 0..<n {
                let c = buffer[i]
                let space = c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0xA0 || c == 0x2028 || c == 0x2029 || c == 0x0B || c == 0x0C || c == 0x85
                if space { inWord = false } else if !inWord { inWord = true; words += 1 }
            }
            offset += n
        }
        let chars = length <= 1_000_000 ? (ns as String).count : length
        return (words, chars)
    }
}
