import CryptoKit
import Foundation

/// One channel slot, parsed from `RESP_CODE_CHANNEL_INFO` (0x12):
/// code, channel index, name (32B null-padded), secret (16B).
///
/// Security: the firmware returns each slot's 16-byte channel secret in this
/// frame. Following the same discipline as the BLE PIN in `DeviceInfo`, the
/// secret bytes are consumed during parsing and deliberately not stored on
/// this type — only whether the secret is the well-known public-channel
/// secret or all-zero (an empty slot). Secrets must never reach logs or UI.
public struct ChannelInfo: Sendable, Equatable, Identifiable {
    public let index: UInt8
    public let name: String
    /// True when the slot's secret is not all zero, i.e. the slot is configured.
    public let hasNonZeroSecret: Bool
    /// True when the slot uses the well-known public-channel secret.
    public let isPublicChannel: Bool

    public init(index: UInt8, name: String, hasNonZeroSecret: Bool, isPublicChannel: Bool) {
        self.index = index
        self.name = name
        self.hasNonZeroSecret = hasNonZeroSecret
        self.isPublicChannel = isPublicChannel
    }

    public init(frame: CompanionFrame) throws {
        guard frame.code == CompanionResponseCode.channelInfo.rawValue else {
            throw CompanionClientError.unexpectedFrame(frame)
        }

        var reader = ByteReader(frame.payload)
        guard let index = reader.readUInt8(),
              let name = reader.readFixedUTF8(32),
              let secret = reader.readBytes(16)
        else {
            throw CompanionClientError.malformedFrame("ChannelInfo: truncated frame")
        }
        self.index = index
        self.name = name
        self.hasNonZeroSecret = secret.contains { $0 != 0 }
        self.isPublicChannel = secret == ChannelSecret.publicChannel
        // `secret` goes out of scope here; it is never stored or logged.
    }

    public var id: UInt8 { index }

    /// An unused slot: no name and an all-zero secret (firmware lifecycle rule).
    public var isEmpty: Bool { name.isEmpty && !hasNonZeroSecret }

    public var displayName: String {
        if isEmpty { "Empty slot" }
        else if name.isEmpty { "Unnamed channel" }
        else { name }
    }
}

/// Creation and derivation of 16-byte channel secrets.
///
/// Rules from the firmware/protocol docs: an all-zero secret is never a
/// private channel — `SHA256(16 zero bytes)` is a globally known hash, so a
/// named slot must always carry a real secret. Secrets produced here are
/// returned to the caller for one purpose: building `CMD_SET_CHANNEL`.
/// Callers must not log them.
public enum ChannelSecret {
    /// Length of channel secrets on the wire (128-bit).
    public static let byteCount = 16

    /// Well-known secret of the built-in public channel
    /// (base64 `izOH6cXN6mrJ5e26oRXNcg==`).
    public static let publicChannel: Data = Data([
        0x8B, 0x33, 0x87, 0xE9, 0xC5, 0xCD, 0xEA, 0x6A,
        0xC9, 0xE5, 0xED, 0xBA, 0xA1, 0x15, 0xCD, 0x72,
    ])

    public static func isAllZero(_ secret: Data) -> Bool {
        secret.allSatisfy { $0 == 0 }
    }

    /// A fresh CSPRNG secret for a new private channel. Never all-zero.
    public static func random() throws -> Data {
        var secret = Data(repeating: 0, count: byteCount)
        while isAllZero(secret) {
            let status = secret.withUnsafeMutableBytes { buffer in
                SecRandomCopyBytes(kSecRandomDefault, byteCount, buffer.baseAddress!)
            }
            guard status == errSecSuccess else {
                throw CompanionClientError.transport("Could not generate a secure random channel secret.")
            }
        }
        return secret
    }

    /// Secret for a `#hashtag` channel: the first 16 bytes of `SHA256(name)`.
    /// The name is hashed exactly as given and must include the leading `#`.
    /// Hashtag traffic is encrypted on-air but anyone who knows the name can
    /// derive this secret — hashtag channels are public topic channels.
    public static func hashtag(named name: String) throws -> Data {
        guard name.hasPrefix("#"), name.count > 1 else {
            throw CompanionClientError.illegalArgument(
                "A hashtag channel name must start with “#” and contain more than 1 character."
            )
        }
        let digest = SHA256.hash(data: Data(name.utf8))
        return Data(digest.prefix(byteCount))
    }
}
