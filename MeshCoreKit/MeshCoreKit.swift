//
//  MeshCoreKit.swift
//  MeshCoreKit
//
//  Transport-independent MeshCore companion protocol layer.
//  See `Protocol/`, `Models/`, `Transport/`, and `Client/` in this target.
//

import Foundation

/// Namespace anchor for the kit target. Protocol constants live in `CompanionCodes`.
public enum MeshCoreKit {
    /// Current app-target protocol version sent in `CMD_DEVICE_QUERY`.
    public static let appTargetVersion: UInt8 = 3
}
