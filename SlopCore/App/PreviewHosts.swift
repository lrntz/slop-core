import SlopCoreKit
import SwiftUI

/// Preview hosts for screenshot-driven layout checks (Xcode canvas / MCP RenderPreview).
/// Compiled in all configurations because `#Preview` bodies are type-checked in Release builds too.
@MainActor
struct RootPreviewHost: View {
    let viewModel = ConnectionViewModel()
    var body: some View {
        RootView()
            .environment(viewModel)
            .frame(width: 1080, height: 720)
    }
}

@MainActor
struct ConnectionPreviewHost: View {
    let viewModel = ConnectionViewModel()
    var body: some View {
        NavigationStack {
            ConnectionView(selection: .constant(.connection))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct ScanningPreviewHost: View {
    let viewModel: ConnectionViewModel = {
        let vm = ConnectionViewModel()
        vm.simulateScanningForPreview(devices: [
            DiscoveredDevice(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, name: "MeshCore-A1B2C3", rssi: -42),
            DiscoveredDevice(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, name: "MeshCore-D4E5F6", rssi: -67),
            DiscoveredDevice(id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!, name: "Wio Tracker L1 Pro (long name)", rssi: -81),
        ])
        return vm
    }()

    var body: some View {
        NavigationStack {
            ConnectionView(selection: .constant(.connection))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct PairingPreviewHost: View {
    let viewModel: ConnectionViewModel = {
        let vm = ConnectionViewModel()
        vm.simulateAwaitingPairingForPreview()
        return vm
    }()

    var body: some View {
        NavigationStack {
            ConnectionView(selection: .constant(.connection))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct ConnectedPreviewHost: View {
    let viewModel: ConnectionViewModel = {
        let vm = ConnectionViewModel()
        vm.simulateConnectedForPreview(
            session: PreviewFixtures.session,
            battery: PreviewFixtures.battery,
            deviceName: "MeshCore-A1B2C3"
        )
        return vm
    }()

    var body: some View {
        NavigationStack {
            ConnectionView(selection: .constant(.connection))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct DevicePreviewHost: View {
    let viewModel = ConnectionViewModel()
    var body: some View {
        NavigationStack {
            DeviceView(selection: .constant(.device))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct ConnectedDevicePreviewHost: View {
    let viewModel: ConnectionViewModel = {
        let vm = ConnectionViewModel()
        vm.simulateConnectedForPreview(
            session: PreviewFixtures.session,
            battery: PreviewFixtures.battery,
            deviceName: "MeshCore-A1B2C3"
        )
        return vm
    }()

    var body: some View {
        NavigationStack {
            DeviceView(selection: .constant(.device))
                .environment(viewModel)
        }
        .frame(width: 900, height: 600)
    }
}

@MainActor
struct MessagesPreviewHost: View {
    var body: some View {
        NavigationStack { MessagesView(selection: .constant(.messages)) }
            .frame(width: 900, height: 600)
    }
}

@MainActor
struct ContactsPreviewHost: View {
    var body: some View {
        NavigationStack { ContactsView(selection: .constant(.contacts)) }
            .frame(width: 900, height: 600)
    }
}

@MainActor
struct DiscoveryPreviewHost: View {
    var body: some View {
        NavigationStack { DiscoveryView(selection: .constant(.discovery)) }
            .frame(width: 900, height: 600)
    }
}

@MainActor
struct SettingsPreviewHost: View {
    let viewModel = ConnectionViewModel()
    var body: some View {
        SettingsView()
            .environment(viewModel)
            .frame(width: 440, height: 320)
    }
}

/// Hand-built protocol frames so previews show realistic populated layouts.
@MainActor
enum PreviewFixtures {
    private static func padded(_ string: String, _ width: Int) -> Data {
        var bytes = [UInt8](string.data(using: .utf8) ?? Data())
        while bytes.count < width { bytes.append(0) }
        return Data(bytes.prefix(width))
    }

    private static func le32(_ value: UInt32) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)])
    }

    private static func le32s(_ value: Int32) -> Data { le32(UInt32(bitPattern: value)) }

    static var session: SessionInfo {
        var devicePayload = Data([12, 100, 8])
        devicePayload.append(le32(123456))
        devicePayload.append(padded("19 Feb 2025", 12))
        devicePayload.append(padded("Wio Tracker L1 Pro", 40))
        devicePayload.append(padded("1.12.0", 20))
        devicePayload.append(contentsOf: [1, 1])
        let deviceInfo = try! DeviceInfo(frame: CompanionFrame(code: 13, payload: devicePayload))

        var selfPayload = Data([1, 17, 22])
        selfPayload.append(Data((0 ..< 32).map { UInt8($0) }))
        selfPayload.append(le32s(48_200_000))
        selfPayload.append(le32s(-120_000))
        selfPayload.append(contentsOf: [1, 0, 0b0001_0101, 0])
        selfPayload.append(le32(910_525))
        selfPayload.append(le32(62_500))
        selfPayload.append(contentsOf: [7, 5])
        selfPayload.append("Test Node".data(using: .utf8)!)
        let selfInfo = try! SelfInfo(frame: CompanionFrame(code: 5, payload: selfPayload))

        return SessionInfo(selfInfo: selfInfo, deviceInfo: deviceInfo)
    }

    static var battery: BatteryInfo {
        var payload = Data([UInt8(3900 & 0xFF), UInt8((3900 >> 8) & 0xFF)])
        payload.append(le32(1024))
        payload.append(le32(8192))
        return try! BatteryInfo(frame: CompanionFrame(code: 12, payload: payload))
    }
}
