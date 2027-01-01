import CoreBluetooth
import Foundation

// MARK: - BLE (Nordic UART Service naming, as used by MeshCore firmware)

public enum MeshCoreBLE {
    public static let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    /// App → firmware (write).
    public static let rxCharacteristicUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    /// Firmware → app (read/notify).
    public static let txCharacteristicUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    /// `MAX_FRAME_SIZE` in the firmware's `BaseSerialInterface.h` (176);
    /// one frame per GATT operation, this is only an upper bound on frames
    /// the firmware's command buffer will hold.
    public static let maxFrameSize = 176
}

// MARK: - Commands (app → firmware), from meshcore-dev/MeshCore examples/companion_radio/MyMesh.cpp

public enum CompanionCommandCode: UInt8 {
    case appStart = 1
    case sendTextMessage = 2
    case sendChannelTextMessage = 3
    case getContacts = 4
    case getDeviceTime = 5
    case setDeviceTime = 6
    case sendSelfAdvert = 7
    case setAdvertName = 8
    case addUpdateContact = 9
    case syncNextMessage = 10
    case setRadioParams = 11
    case setRadioTXPower = 12
    case resetPath = 13
    case setAdvertLatLon = 14
    case removeContact = 15
    case shareContact = 16
    case exportContact = 17
    case importContact = 18
    case reboot = 19
    case getBatteryAndStorage = 20
    case setTuningParams = 21
    case deviceQuery = 22
    case exportPrivateKey = 23
    case importPrivateKey = 24
    case sendRawData = 25
    case sendLogin = 26
    case sendStatusRequest = 27
    case hasConnection = 28
    case logout = 29
    case getContactByKey = 30
    case getChannel = 31
    case setChannel = 32
    case signStart = 33
    case signData = 34
    case signFinish = 35
    case sendTracePath = 36
    case setDevicePIN = 37
    case setOtherParams = 38
    case sendTelemetryRequest = 39
    case getCustomVars = 40
    case setCustomVar = 41
    case getAdvertPath = 42
    case getTuningParams = 43
    case sendBinaryRequest = 50
    case factoryReset = 51
    case sendPathDiscoveryRequest = 52
    case setFloodScopeKey = 54
    case sendControlData = 55
    case getStats = 56
    case sendAnonRequest = 57
    case setAutoAddConfig = 58
    case getAutoAddConfig = 59
    case getAllowedRepeatFreq = 60
    case setPathHashMode = 61
    case sendChannelData = 62
    case setDefaultFloodScope = 63
    case getDefaultFloodScope = 64
    case sendRawPacket = 65
    case runCLICommand = 66
}

// MARK: - Responses (firmware → app, direct replies)

public enum CompanionResponseCode: UInt8 {
    case ok = 0
    case error = 1
    case contactsStart = 2
    case contact = 3
    case endOfContacts = 4
    case selfInfo = 5
    case sent = 6
    case contactMessageReceived = 7
    case channelMessageReceived = 8
    case currentTime = 9
    case noMoreMessages = 10
    case exportContact = 11
    case batteryAndStorage = 12
    case deviceInfo = 13
    case privateKey = 14
    case disabled = 15
    case contactMessageReceivedV3 = 16
    case channelMessageReceivedV3 = 17
    case channelInfo = 18
    case signStart = 19
    case signature = 20
    case customVars = 21
    case advertPath = 22
    case tuningParams = 23
    case stats = 24
    case autoAddConfig = 25
    case allowedRepeatFreq = 26
    case channelDataReceived = 27
    case defaultFloodScope = 28
    case cliReply = 29
}

// MARK: - Pushes (firmware → app, asynchronous; high bit set)

public enum CompanionPushCode: UInt8 {
    case advert = 0x80
    case pathUpdated = 0x81
    case sendConfirmed = 0x82
    case messageWaiting = 0x83
    case rawData = 0x84
    case loginSuccess = 0x85
    case loginFailure = 0x86
    case statusResponse = 0x87
    case logRxData = 0x88
    case traceData = 0x89
    case newAdvert = 0x8A
    case telemetryResponse = 0x8B
    case binaryResponse = 0x8C
    case pathDiscoveryResponse = 0x8D
    case controlData = 0x8E
    case contactDeleted = 0x8F
    case contactsFull = 0x90
}

// MARK: - Error codes (second byte of PACKET_ERROR)

public enum CompanionErrorCode: UInt8, Error {
    case unsupportedCommand = 1
    case notFound = 2
    case tableFull = 3
    case badState = 4
    case fileIOError = 5
    case illegalArgument = 6

    public var localizedDescriptionText: String {
        switch self {
        case .unsupportedCommand: "The device does not support that command."
        case .notFound: "Not found on the device."
        case .tableFull: "The device is busy (queue or table full). Try again shortly."
        case .badState: "The device is in the wrong state for that operation."
        case .fileIOError: "The device hit a storage error."
        case .illegalArgument: "Invalid argument."
        }
    }
}
