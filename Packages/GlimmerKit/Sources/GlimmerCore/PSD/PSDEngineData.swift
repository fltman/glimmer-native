#if GLIMMER_PSD   // Config/Features.xcconfig
import Foundation

/// Photoshop's text engine data (EngineData, inside a type layer's 'TySh' block): a PostScript-like dictionary of
/// `<< /Key value >>`, `[ arrays ]`, `(strings)` in UTF-16 with a byte-order mark, `/Names`, numbers and booleans.
/// Untrusted like the rest of the file: nesting, the number of values and every string are bounded, and anything
/// that doesn't parse ends the whole read with nil (the layer then comes in as pixels, as before) (2026-11-26).
indirect enum PSDEngineValue: Equatable {
    case dict([(key: String, value: PSDEngineValue)])
    case array([PSDEngineValue])
    case string(String)
    case name(String)
    case number(Double)
    case bool(Bool)

    static func == (a: PSDEngineValue, b: PSDEngineValue) -> Bool {
        switch (a, b) {
        case (.dict(let x), .dict(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        case (.array(let x), .array(let y)): x == y
        case (.string(let x), .string(let y)), (.name(let x), .name(let y)): x == y
        case (.number(let x), .number(let y)): x == y
        case (.bool(let x), .bool(let y)): x == y
        default: false
        }
    }

    subscript(key: String) -> PSDEngineValue? { if case .dict(let items) = self { items.first { $0.key == key }?.value } else { nil } }
    subscript(index: Int) -> PSDEngineValue? { if case .array(let a) = self, a.indices.contains(index) { a[index] } else { nil } }
    /// Follows keys and array indices: `value.at("EngineDict", "StyleRun", "RunArray", 0)`.
    func at(_ path: Any...) -> PSDEngineValue? {
        var v: PSDEngineValue? = self
        for step in path {
            if let k = step as? String { v = v?[k] } else if let i = step as? Int { v = v?[i] } else { return nil }
        }
        return v
    }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    var string: String? { if case .string(let s) = self { s } else { nil } }
    var array: [PSDEngineValue]? { if case .array(let a) = self { a } else { nil } }
}

enum PSDEngineData {
    static let maxDepth = 32
    static let maxValues = 200_000

    struct Failure: Error {}

    /// The engine data's top dictionary, or nil when it doesn't parse within the bounds.
    static func parse(_ data: Data) -> PSDEngineValue? {
        var p = Parser(bytes: [UInt8](data.prefix(4 << 20)))
        guard let value = try? p.value(depth: 0), case .dict = value else { return nil }
        return value
    }

    struct Parser {
        let bytes: [UInt8]
        var i = 0
        var values = 0

        mutating func skipSpace() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x00].contains(bytes[i]) { i += 1 }
        }

        mutating func value(depth: Int) throws -> PSDEngineValue {
            guard depth <= PSDEngineData.maxDepth else { throw Failure() }
            values += 1
            guard values <= PSDEngineData.maxValues else { throw Failure() }
            skipSpace()
            guard i < bytes.count else { throw Failure() }
            switch bytes[i] {
            case UInt8(ascii: "<"):
                guard i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "<") else { throw Failure() }
                i += 2
                var items: [(key: String, value: PSDEngineValue)] = []
                while true {
                    skipSpace()
                    guard i < bytes.count else { throw Failure() }
                    if bytes[i] == UInt8(ascii: ">") {
                        guard i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: ">") else { throw Failure() }
                        i += 2
                        return .dict(items)
                    }
                    guard bytes[i] == UInt8(ascii: "/") else { throw Failure() }
                    let key = name()
                    items.append((key, try value(depth: depth + 1)))
                }
            case UInt8(ascii: "["):
                i += 1
                var items: [PSDEngineValue] = []
                while true {
                    skipSpace()
                    guard i < bytes.count else { throw Failure() }
                    if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                    items.append(try value(depth: depth + 1))
                }
            case UInt8(ascii: "("):
                return .string(try string())
            case UInt8(ascii: "/"):
                return .name(name())
            default:
                let word = token()
                if word == "true" { return .bool(true) }
                if word == "false" { return .bool(false) }
                guard !word.isEmpty, word.count <= 40, let n = Double(word), n.isFinite else { throw Failure() }
                return .number(n)
            }
        }

        /// A name after its slash, up to a space or a delimiter.
        mutating func name() -> String {
            i += 1
            return token()
        }

        mutating func token() -> String {
            let start = i
            while i < bytes.count, ![0x20, 0x09, 0x0A, 0x0D, 0x00, 0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x2F].contains(bytes[i]) { i += 1 }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        /// A string between parentheses, a backslash escaping the next byte; UTF-16 big-endian after a byte-order mark.
        mutating func string() throws -> String {
            i += 1
            var raw: [UInt8] = []
            while true {
                guard i < bytes.count else { throw Failure() }   // never closed
                let b = bytes[i]
                if b == 0x5C {
                    guard i + 1 < bytes.count else { throw Failure() }
                    raw.append(bytes[i + 1]); i += 2; continue
                }
                if b == 0x29 { i += 1; break }
                raw.append(b); i += 1
            }
            if raw.count >= 2, raw[0] == 0xFE, raw[1] == 0xFF {
                var units: [UInt16] = []
                var k = 2
                while k + 1 < raw.count { units.append(UInt16(raw[k]) << 8 | UInt16(raw[k + 1])); k += 2 }
                return String(decoding: units, as: UTF16.self)
            }
            return String(decoding: raw, as: UTF8.self)
        }
    }
}
#endif
