import Foundation

/// Apple's OPACK binary serialization, used by the Companion protocol.
indirect enum OPACK: Equatable {
    struct Pair: Equatable {
        var key: OPACK
        var value: OPACK
    }

    case null
    case bool(Bool)
    case int(UInt64)
    case double(Double)
    case string(String)
    case data(Data)
    case uuid(UUID)
    case array([OPACK])
    case dict([Pair])

    static func dict(_ pairs: [(String, OPACK)]) -> OPACK {
        .dict(pairs.map { Pair(key: .string($0.0), value: $0.1) })
    }

    subscript(key: String) -> OPACK? {
        guard case .dict(let pairs) = self else { return nil }
        return pairs.first { $0.key == .string(key) }?.value
    }

    var intValue: UInt64? { if case .int(let v) = self { return v } else { return nil } }
    var stringValue: String? { if case .string(let v) = self { return v } else { return nil } }
    var dataValue: Data? { if case .data(let v) = self { return v } else { return nil } }

    // MARK: Encoding

    func encoded() -> Data {
        var out = Data()
        encode(into: &out)
        return out
    }

    private static func le(_ v: UInt64, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: v >> (8 * UInt64($0))) }
    }

    private func encode(into out: inout Data) {
        switch self {
        case .null: out.append(0x04)
        case .bool(let b): out.append(b ? 0x01 : 0x02)
        case .uuid(let u):
            out.append(0x05)
            withUnsafeBytes(of: u.uuid) { out.append(contentsOf: $0) }
        case .int(let v):
            if v < 0x28 { out.append(UInt8(v) + 8) }
            else if v <= 0xFF { out.append(0x30); out.append(contentsOf: Self.le(v, 1)) }
            else if v <= 0xFFFF { out.append(0x31); out.append(contentsOf: Self.le(v, 2)) }
            else if v <= 0xFFFF_FFFF { out.append(0x32); out.append(contentsOf: Self.le(v, 4)) }
            else { out.append(0x33); out.append(contentsOf: Self.le(v, 8)) }
        case .double(let d):
            out.append(0x36)
            out.append(contentsOf: Self.le(d.bitPattern, 8))
        case .string(let s):
            let bytes = Data(s.utf8)
            Self.appendSized(bytes, small: 0x40, big: 0x60, into: &out)
        case .data(let d):
            Self.appendSized(d, small: 0x70, big: 0x90, into: &out)
        case .array(let items):
            if items.count < 15 {
                out.append(0xD0 + UInt8(items.count))
                items.forEach { $0.encode(into: &out) }
            } else {
                out.append(0xDF)
                items.forEach { $0.encode(into: &out) }
                out.append(0x03)
            }
        case .dict(let pairs):
            out.append(pairs.count < 15 ? 0xE0 + UInt8(pairs.count) : 0xEF)
            for p in pairs {
                p.key.encode(into: &out)
                p.value.encode(into: &out)
            }
            if pairs.count >= 15 { out.append(0x03) }
        }
    }

    private static func appendSized(_ bytes: Data, small: UInt8, big: UInt8, into out: inout Data) {
        let n = bytes.count
        if n <= 0x20 { out.append(small + UInt8(n)) }
        else if n <= 0xFF { out.append(big + 1); out.append(contentsOf: le(UInt64(n), 1)) }
        else if n <= 0xFFFF { out.append(big + 2); out.append(contentsOf: le(UInt64(n), 2)) }
        else if n <= 0xFF_FFFF { out.append(big + 3); out.append(contentsOf: le(UInt64(n), 3)) }
        else { out.append(big + 4); out.append(contentsOf: le(UInt64(n), 4)) }
        out.append(bytes)
    }

    // MARK: Decoding

    struct DecodeError: Error {}

    static func decode(_ data: Data) throws -> OPACK {
        var decoder = Decoder(bytes: [UInt8](data))
        return try decoder.next()
    }

    private struct Decoder {
        let bytes: [UInt8]
        var pos = 0
        var objects: [OPACK] = []

        mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard pos + n <= bytes.count else { throw DecodeError() }
            defer { pos += n }
            return bytes[pos..<pos + n]
        }

        mutating func uint(_ n: Int) throws -> UInt64 {
            try take(n).reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }

        mutating func next() throws -> OPACK {
            let tag = try take(1).first!
            var value: OPACK
            var remember = true
            switch tag {
            case 0x01: value = .bool(true); remember = false
            case 0x02: value = .bool(false); remember = false
            case 0x04: value = .null; remember = false
            case 0x05:
                let b = Array(try take(16))
                value = .uuid(UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                                          b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])))
            case 0x06: value = .double(Double(bitPattern: try uint(8)))
            case 0x08...0x2F: value = .int(UInt64(tag - 8)); remember = false
            case 0x35: value = .double(Double(Float(bitPattern: UInt32(try uint(4)))))
            case 0x36: value = .double(Double(bitPattern: try uint(8)))
            case 0x30...0x33: value = .int(try uint(1 << Int(tag & 0x0F)))
            case 0x40...0x60:
                value = .string(String(decoding: try take(Int(tag - 0x40)), as: UTF8.self))
            case 0x61...0x64:
                let n = Int(try uint(Int(tag & 0x0F)))
                value = .string(String(decoding: try take(n), as: UTF8.self))
            case 0x70...0x90: value = .data(Data(try take(Int(tag - 0x70))))
            case 0x91...0x94:
                let n = Int(try uint(Int(tag & 0x0F)))
                value = .data(Data(try take(n)))
            case 0xA0...0xC0:
                let i = Int(tag - 0xA0)
                guard i < objects.count else { throw DecodeError() }
                value = objects[i]; remember = false
            case 0xC1...0xC4:
                let i = Int(try uint(Int(tag - 0xC0)))
                guard i < objects.count else { throw DecodeError() }
                value = objects[i]; remember = false
            case 0xD0...0xDF:
                var items: [OPACK] = []
                if tag == 0xDF {
                    while try peek() != 0x03 { items.append(try next()) }
                    pos += 1
                } else {
                    for _ in 0..<Int(tag & 0x0F) { items.append(try next()) }
                }
                value = .array(items)
            case 0xE0...0xEF:
                var pairs: [Pair] = []
                if tag == 0xEF {
                    while try peek() != 0x03 { pairs.append(Pair(key: try next(), value: try next())) }
                    pos += 1
                } else {
                    for _ in 0..<Int(tag & 0x0F) { pairs.append(Pair(key: try next(), value: try next())) }
                }
                value = .dict(pairs)
            default:
                throw DecodeError()
            }
            if remember && !objects.contains(value) { objects.append(value) }
            return value
        }

        func peek() throws -> UInt8 {
            guard pos < bytes.count else { throw DecodeError() }
            return bytes[pos]
        }
    }
}
