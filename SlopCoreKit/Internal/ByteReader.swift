import Foundation

/// Bounds-checked cursor over frame payloads. Returns nil past the end
/// instead of trapping — frames come from another device.
struct ByteReader {
    private let bytes: [UInt8]
    private(set) var offset: Int = 0

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var remaining: Int { bytes.count - offset }

    mutating func readUInt8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readInt8() -> Int8? {
        readUInt8().map { Int8(bitPattern: $0) }
    }

    mutating func readUInt16LE() -> UInt16? {
        guard remaining >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func readUInt32LE() -> UInt32? {
        guard remaining >= 4 else { return nil }
        defer { offset += 4 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    mutating func readInt32LE() -> Int32? {
        readUInt32LE().map { Int32(bitPattern: $0) }
    }

    mutating func readBytes(_ count: Int) -> Data? {
        guard count >= 0, remaining >= count else { return nil }
        defer { offset += count }
        return Data(bytes[offset ..< offset + count])
    }

    mutating func readRest() -> Data {
        guard offset < bytes.count else { return Data() }
        defer { offset = bytes.count }
        return Data(bytes[offset...])
    }

    /// UTF-8 string from a fixed-width, null-padded field.
    mutating func readFixedUTF8(_ count: Int) -> String? {
        readBytes(count).map { Self.fixedString($0) }
    }

    static func fixedString(_ data: Data) -> String {
        let bytes = [UInt8](data)
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        return String(decoding: bytes[..<end], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
