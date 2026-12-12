import Foundation
import Testing
@testable import HIDKit

@Suite struct DongleProtocolTests {
    @Test func statusRoundTrips() {
        let status = DongleStatus(firmwareMajor: 1, firmwareMinor: 1, usbMounted: true, bluetoothConnected: true,
                                  pairingOpen: false, hasBluetoothDevices: true, preference: .bluetooth,
                                  output: .bluetooth, bluetoothAddress: "A1B2C3D4E5F6", bluetoothName: "Quest 3")
        #expect(DongleStatus(bytes: status.bytes) == status)
        #expect(status.firmware == "1.1")
    }

    @Test func parsesTheFirmwareLayout() {
        // As relay.c writes it: address least significant byte first.
        let bytes: [UInt8] = [0x01, 1, 1, 1, 0b0101, 0, 1, 0xF6, 0xE5, 0xD4, 0xC3, 0xB2, 0xA1] + Array("TV".utf8) + [0]
        let status = DongleStatus(bytes: bytes)
        #expect(status?.usbMounted == true)
        #expect(status?.bluetoothConnected == false)
        #expect(status?.pairingOpen == true)
        #expect(status?.output == .usb)
        #expect(status?.preference == DongleOutput.none)
        #expect(status?.bluetoothAddress == "A1B2C3D4E5F6")
        #expect(status?.bluetoothName == "TV")
    }

    @Test func emptyAddressAndNameAreNil() {
        let status = DongleStatus(bytes: [0x01, 1, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0])
        #expect(status?.bluetoothAddress == nil)
        #expect(status?.bluetoothName == nil)
    }

    @Test func rejectsShortOrForeignMessages() {
        #expect(DongleStatus(bytes: [0x01, 1, 1]) == nil)
        #expect(DongleStatus(bytes: [0x02] + [UInt8](repeating: 0, count: 12)) == nil)
    }

    @Test func commandBytes() {
        #expect(DongleCommand.prefer(.usb).bytes == [0x01, 1])
        #expect(DongleCommand.prefer(.none).bytes == [0x01, 0])
        #expect(DongleCommand.openPairing.bytes == [0x02])
        #expect(DongleCommand.forgetBluetooth.bytes == [0x03])
        #expect(DongleCommand.requestStatus.bytes == [0x04])
    }
}
