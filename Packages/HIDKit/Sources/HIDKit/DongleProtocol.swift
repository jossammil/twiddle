/// Messages between the app and the Twiddle USB dongle.
///
/// The app offers one extra GATT characteristic, "Twiddle Control". The dongle
/// subscribes to it (that's how the app knows it is a dongle and not a
/// computer). The app sends commands as notifications; the dongle writes its
/// status back whenever something changes. firmware/dongle/main/phone_link.c
/// and relay.c hold the other side.
public enum DongleProtocol {
    public static let serviceUUID = "7E1D5A00-3C4B-4F6E-9A21-8B5C0D7E1F30"
    public static let characteristicUUID = "7E1D5A01-3C4B-4F6E-9A21-8B5C0D7E1F30"
    public static let version: UInt8 = 1

    enum Message: UInt8 {
        case status = 0x01
    }

    enum Opcode: UInt8 {
        case prefer = 0x01
        case openPairing = 0x02
        case forgetBluetooth = 0x03
        case requestStatus = 0x04
    }
}

/// Where the dongle sends what it receives from the phone.
public enum DongleOutput: UInt8, Sendable, Codable {
    /// Nothing to send to; as a preference, "automatic" (USB if plugged in, else Bluetooth).
    case none = 0
    case usb = 1
    case bluetooth = 2
}

public enum DongleCommand: Equatable, Sendable {
    /// Send input here while it's connected (the other output otherwise); `.none` = automatic.
    case prefer(DongleOutput)
    /// Let a new Bluetooth device pair with the dongle for two minutes.
    case openPairing
    /// Forget every Bluetooth device paired with the dongle.
    case forgetBluetooth
    case requestStatus

    public var bytes: [UInt8] {
        switch self {
        case .prefer(let output): [DongleProtocol.Opcode.prefer.rawValue, output.rawValue]
        case .openPairing: [DongleProtocol.Opcode.openPairing.rawValue]
        case .forgetBluetooth: [DongleProtocol.Opcode.forgetBluetooth.rawValue]
        case .requestStatus: [DongleProtocol.Opcode.requestStatus.rawValue]
        }
    }
}

/// What the dongle reports about itself.
///
///     [0] 0x01 status   [1] protocol version   [2] firmware major   [3] minor
///     [4] flags: 1 USB host, 2 Bluetooth device connected, 4 pairing open, 8 has paired devices
///     [5] preferred output   [6] output in use
///     [7…12] Bluetooth device address, least significant byte first (zeros when none)
///     [13…] Bluetooth device name, UTF-8
public struct DongleStatus: Equatable, Sendable {
    public var firmwareMajor: UInt8
    public var firmwareMinor: UInt8
    public var usbMounted: Bool
    public var bluetoothConnected: Bool
    public var pairingOpen: Bool
    public var hasBluetoothDevices: Bool
    public var preference: DongleOutput
    public var output: DongleOutput
    /// The connected Bluetooth device's address, as 12 hex digits ("A1B2C3D4E5F6"); nil if none.
    public var bluetoothAddress: String?
    public var bluetoothName: String?

    public init(firmwareMajor: UInt8 = 0, firmwareMinor: UInt8 = 0, usbMounted: Bool = false,
                bluetoothConnected: Bool = false, pairingOpen: Bool = false, hasBluetoothDevices: Bool = false,
                preference: DongleOutput = .none, output: DongleOutput = .none,
                bluetoothAddress: String? = nil, bluetoothName: String? = nil) {
        self.firmwareMajor = firmwareMajor
        self.firmwareMinor = firmwareMinor
        self.usbMounted = usbMounted
        self.bluetoothConnected = bluetoothConnected
        self.pairingOpen = pairingOpen
        self.hasBluetoothDevices = hasBluetoothDevices
        self.preference = preference
        self.output = output
        self.bluetoothAddress = bluetoothAddress
        self.bluetoothName = bluetoothName
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count >= 13, bytes[0] == DongleProtocol.Message.status.rawValue, bytes[1] >= 1 else { return nil }
        firmwareMajor = bytes[2]
        firmwareMinor = bytes[3]
        let flags = bytes[4]
        usbMounted = flags & 1 != 0
        bluetoothConnected = flags & 2 != 0
        pairingOpen = flags & 4 != 0
        hasBluetoothDevices = flags & 8 != 0
        preference = DongleOutput(rawValue: bytes[5]) ?? .none
        output = DongleOutput(rawValue: bytes[6]) ?? .none
        let address = bytes[7...12]
        bluetoothAddress = address.allSatisfy { $0 == 0 } ? nil
            : address.reversed().map { String(format: "%02X", $0) }.joined()
        let nameBytes = bytes.dropFirst(13).prefix { $0 != 0 }
        let name = String(decoding: nameBytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        bluetoothName = name.isEmpty ? nil : name
    }

    public var bytes: [UInt8] {
        var flags: UInt8 = 0
        if usbMounted { flags |= 1 }
        if bluetoothConnected { flags |= 2 }
        if pairingOpen { flags |= 4 }
        if hasBluetoothDevices { flags |= 8 }
        var result: [UInt8] = [DongleProtocol.Message.status.rawValue, DongleProtocol.version,
                               firmwareMajor, firmwareMinor, flags, preference.rawValue, output.rawValue]
        var address = [UInt8](repeating: 0, count: 6)
        if let hex = bluetoothAddress, hex.count == 12 {
            let chars = Array(hex)
            for i in 0..<6 {
                address[5 - i] = UInt8(String(chars[i * 2...i * 2 + 1]), radix: 16) ?? 0
            }
        }
        result += address
        result += Array((bluetoothName ?? "").utf8)
        return result
    }

    public var firmware: String { "\(firmwareMajor).\(firmwareMinor)" }
}
