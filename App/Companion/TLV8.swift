import Foundation

/// HomeKit-style TLV8 encoding used inside pairing messages.
enum TLV8 {
    enum Tag: UInt8 {
        case method = 0x00
        case identifier = 0x01
        case salt = 0x02
        case publicKey = 0x03
        case proof = 0x04
        case encryptedData = 0x05
        case seqNo = 0x06
        case error = 0x07
        case backOff = 0x08
        case signature = 0x0A
        case name = 0x11
    }

    static func encode(_ items: [(Tag, Data)]) -> Data {
        var out = Data()
        for (tag, value) in items {
            if value.isEmpty {
                out.append(contentsOf: [tag.rawValue, 0])
                continue
            }
            var offset = 0
            while offset < value.count {
                let chunk = value[value.startIndex + offset ..< value.startIndex + min(offset + 255, value.count)]
                out.append(tag.rawValue)
                out.append(UInt8(chunk.count))
                out.append(chunk)
                offset += chunk.count
            }
        }
        return out
    }

    static func decode(_ data: Data) -> [UInt8: Data] {
        let bytes = [UInt8](data)
        var result: [UInt8: Data] = [:]
        var lastTag: UInt8?
        var i = 0
        while i + 2 <= bytes.count {
            let tag = bytes[i]
            let len = Int(bytes[i + 1])
            let end = min(i + 2 + len, bytes.count)
            let value = Data(bytes[(i + 2)..<end])
            if tag == lastTag {
                result[tag, default: Data()].append(value)  // fragment continuation
            } else {
                result[tag] = value
            }
            lastTag = tag
            i = end
        }
        return result
    }
}

extension Dictionary where Key == UInt8, Value == Data {
    subscript(tag: TLV8.Tag) -> Data? { self[tag.rawValue] }
}
