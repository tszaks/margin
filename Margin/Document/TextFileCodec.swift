import Foundation

nonisolated enum LineEnding: String, Sendable, Equatable {
    case lf, crlf, cr

    var terminator: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }

    var label: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

nonisolated enum TextEncodingKind: String, Sendable, Equatable {
    case utf8, utf16LE, utf16BE, windows1252, macRoman

    var stringEncoding: String.Encoding {
        switch self {
        case .utf8: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .windows1252: return .windowsCP1252
        case .macRoman: return .macOSRoman
        }
    }

    var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .windows1252: return "Windows-1252"
        case .macRoman: return "Mac Roman"
        }
    }
}

nonisolated struct DecodedText: Sendable, Equatable {
    var text: String
    var encoding: TextEncodingKind
    var hasBOM: Bool
    var lineEnding: LineEnding
}

nonisolated struct EncodedText: Sendable, Equatable {
    var data: Data
    var encoding: TextEncodingKind
    var hasBOM: Bool
    /// True when the text could not be stored in the original encoding and was saved as UTF-8 instead.
    var fellBackToUTF8: Bool
}

nonisolated enum TextFileCodecError: LocalizedError, Sendable {
    case binary
    case undecodable

    var errorDescription: String? {
        switch self {
        case .binary: return "This looks like a binary file"
        case .undecodable: return "Margin could not read this file as text"
        }
    }

    var failureReason: String? {
        switch self {
        case .binary: return "This looks like a binary file. It contains NUL bytes, so Margin cannot open it as text."
        case .undecodable: return "None of the supported text encodings fit this file."
        }
    }
}

nonisolated enum TextFileCodec {
    private static let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let utf16LEBOM: [UInt8] = [0xFF, 0xFE]
    private static let utf16BEBOM: [UInt8] = [0xFE, 0xFF]

    static func decode(_ data: Data) throws -> DecodedText {
        let bytes = [UInt8](data.prefix(3))
        var encoding: TextEncodingKind
        var hasBOM = false
        var body = data

        if bytes.starts(with: utf8BOM) {
            encoding = .utf8; hasBOM = true; body = data.dropFirst(3)
        } else if bytes.starts(with: utf16LEBOM) {
            encoding = .utf16LE; hasBOM = true; body = data.dropFirst(2)
        } else if bytes.starts(with: utf16BEBOM) {
            encoding = .utf16BE; hasBOM = true; body = data.dropFirst(2)
        } else {
            if data.prefix(8192).contains(0) { throw TextFileCodecError.binary }
            encoding = .utf8
        }

        var text: String?
        switch encoding {
        case .utf8, .utf16LE, .utf16BE:
            text = String(data: Data(body), encoding: encoding.stringEncoding)
            if text == nil && !hasBOM {
                encoding = .windows1252
                text = String(data: body, encoding: .windowsCP1252)
                if text == nil {
                    encoding = .macRoman
                    text = String(data: body, encoding: .macOSRoman)
                }
            }
        default:
            break
        }
        guard let decoded = text else { throw TextFileCodecError.undecodable }

        let (normalized, ending) = normalizeLineEndings(decoded)
        return DecodedText(text: normalized, encoding: encoding, hasBOM: hasBOM, lineEnding: ending)
    }

    static func encode(_ text: String, encoding: TextEncodingKind, hasBOM: Bool, lineEnding: LineEnding) -> EncodedText {
        let converted = applyLineEnding(text, lineEnding)
        func utf8Result(fellBack: Bool) -> EncodedText {
            var data = Data()
            let bom = hasBOM && !fellBack
            if bom { data.append(contentsOf: utf8BOM) }
            data.append(contentsOf: converted.utf8)
            return EncodedText(data: data, encoding: .utf8, hasBOM: bom, fellBackToUTF8: fellBack)
        }
        switch encoding {
        case .utf8:
            return utf8Result(fellBack: false)
        case .utf16LE, .utf16BE:
            var data = Data()
            if hasBOM { data.append(contentsOf: encoding == .utf16LE ? utf16LEBOM : utf16BEBOM) }
            data.append(converted.data(using: encoding.stringEncoding) ?? Data())
            return EncodedText(data: data, encoding: encoding, hasBOM: hasBOM, fellBackToUTF8: false)
        case .windows1252, .macRoman:
            if let data = converted.data(using: encoding.stringEncoding, allowLossyConversion: false) {
                return EncodedText(data: data, encoding: encoding, hasBOM: false, fellBackToUTF8: false)
            }
            return utf8Result(fellBack: true)
        }
    }

    /// Returns text with every line break turned into "\n", and the dominant original ending.
    static func normalizeLineEndings(_ text: String) -> (String, LineEnding) {
        var crlf = 0, lf = 0, cr = 0
        var previousWasCR = false
        for byte in text.utf8 {
            if byte == 0x0A {
                if previousWasCR { crlf += 1; cr -= 1 } else { lf += 1 }
                previousWasCR = false
            } else if byte == 0x0D {
                cr += 1
                previousWasCR = true
            } else {
                previousWasCR = false
            }
        }
        var ending = LineEnding.lf
        if crlf > lf && crlf >= cr { ending = .crlf }
        else if cr > lf && cr > crlf { ending = .cr }
        switch ending {
        case .lf: return (text, .lf)                        // lone \r inside an LF file stays a character
        case .crlf: return (collapseCRLF(text), .crlf)      // only \r\n pairs are line breaks; a lone \r stays
        case .cr: return (collapseToLF(text), .cr)
        }
    }

    static func collapseCRLF(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        var out = [UInt8]()
        out.reserveCapacity(text.utf8.count)
        var iterator = Array(text.utf8)
        var i = 0
        while i < iterator.count {
            if iterator[i] == 0x0D, i + 1 < iterator.count, iterator[i + 1] == 0x0A { out.append(0x0A); i += 2 }
            else { out.append(iterator[i]); i += 1 }
        }
        iterator.removeAll()
        return String(decoding: out, as: UTF8.self)
    }

    static func collapseToLF(_ text: String) -> String {
        var out = [UInt8]()
        out.reserveCapacity(text.utf8.count)
        var previousWasCR = false
        for byte in text.utf8 {
            if byte == 0x0D {
                out.append(0x0A)
                previousWasCR = true
            } else if byte == 0x0A && previousWasCR {
                previousWasCR = false
            } else {
                out.append(byte)
                previousWasCR = false
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func applyLineEnding(_ text: String, _ ending: LineEnding) -> String {
        switch ending {
        case .lf: return text
        case .crlf, .cr:
            // In a CR file a pasted \r is a line break too; in a CRLF file a lone \r is kept as it is.
            let lfText = (ending == .cr && text.utf8.contains(0x0D)) ? collapseToLF(text) : text
            let terminator = Array(ending.terminator.utf8)
            var out = [UInt8]()
            out.reserveCapacity(lfText.utf8.count + lfText.utf8.count / 20)
            for byte in lfText.utf8 {
                if byte == 0x0A { out.append(contentsOf: terminator) } else { out.append(byte) }
            }
            return String(decoding: out, as: UTF8.self)
        }
    }
}
