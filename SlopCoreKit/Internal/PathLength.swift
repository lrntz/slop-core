import Foundation

/// Decoding of the firmware's encoded path-length byte
/// (`mesh::Packet::isValidPathLen` / `writePath` in `src/Packet.cpp`):
/// low 6 bits = hop (hash) count, top 2 bits + 1 = hash size in bytes.
/// `0xFF` is never a valid path length — it is a sentinel whose meaning
/// depends on context (unknown outgoing path / direct-routed message).
enum PathLength {
    static let unknownSentinel: UInt8 = 0xFF
    static let maxPathBytes = 64

    static func decode(_ byte: UInt8) -> (hashCount: Int, hashSize: Int, byteCount: Int)? {
        guard byte != unknownSentinel else { return nil }
        let hashCount = Int(byte & 63)
        let hashSize = Int(byte >> 6) + 1
        guard hashSize < 4, hashCount * hashSize <= maxPathBytes else { return nil }
        return (hashCount, hashSize, hashCount * hashSize)
    }
}
