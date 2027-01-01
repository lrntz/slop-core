//
//  SlopCoreKit.swift
//  SlopCoreKit
//
//  Transport-independent MeshCore companion protocol layer.
//  See `Protocol/`, `Models/`, `Transport/`, and `Client/` in this target.
//

import Foundation

/// Namespace anchor for the kit target. Protocol constants live in `CompanionCodes`.
public enum SlopCoreKit {
    /// Current app-target protocol version sent in `CMD_DEVICE_QUERY`.
    public static let appTargetVersion: UInt8 = 3

    /// Maximum UTF-8 byte length of a composed text message.
    /// Firmware `MAX_TEXT_LEN` is 10 × CIPHER_BLOCK_SIZE (16) = 160 bytes;
    /// longer direct messages fail to compose on the radio. For channel
    /// messages the firmware additionally prefixes the node name, so its
    /// truncation budget is smaller than this by that prefix length.
    public static let maxTextUTF8Bytes = 160
}
