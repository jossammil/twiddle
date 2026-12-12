import Foundation
import Testing
@testable import HIDKit

/// Expected values were computed independently with Python (`pow`, hashlib,
/// and the `cryptography` package's AES and DES).
struct RFBTests {
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    private func data(_ hex: String) -> Data {
        var d = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            d.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        return d
    }

    @Test func modPowMatchesReference() {
        let result = BigUInt.modPow(BigUInt(bigEndian: data("deadbeefcafebabe1234")),
                                    BigUInt(bigEndian: data("010001")),
                                    BigUInt(bigEndian: data("fffffffb0000000100000007")))
        #expect(hex(result!.bigEndian(count: 12)) == "6fff2c513ffb3439053f5e26")
    }

    @Test func vncPasswordResponse() {
        let response = RFB.vncPasswordResponse(challenge: Data(0..<16), password: "password")
        #expect(response.map(hex) == "b866924125c8eebb9debc1db61c538e2")
    }

    @Test func appleRemoteDesktopResponse() {
        let prime = data("ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece65381ffffffffffffffff")
        let serverKey = data("efb2efd382c60a5d272cb20930bc7893aac78ddc5f58df8ca4ee97e694f6e1a356fe278d9c82e61b51096afe72b5d94f361bb863fcb5d27f52728da694117168f4f9f2e6aa961696cd4e8cc91ba48f8b4e1e7d0725edeb05a3bd2756fdc6c7db49adb8299d974c1cbd11511683ae0d67d86df080e725dc3adbb14455be80b425")
        let response = RFB.ardResponse(generator: Data([0, 2]), prime: prime, serverKey: serverKey,
                                       username: "tester", password: "test-pass",
                                       privateKey: Data(1...32), filler: Data(count: 128))
        #expect(response.map(hex) == "1f8b27d1f05332344d42c891a57c7c26b935951c7d6cedba9cb13bc3eda18dd1b935951c7d6cedba9cb13bc3eda18dd1b935951c7d6cedba9cb13bc3eda18dd1f8f785026960fc8c81b2b3fad32167aab935951c7d6cedba9cb13bc3eda18dd1b935951c7d6cedba9cb13bc3eda18dd1b935951c7d6cedba9cb13bc3eda18dd1457120764f3a1e6fd58103e41a4093a6c8bc1d97cb8759de41c21afdd2d3048a5ef3d88ce24aa6ba4fe30bcfb0b0f75abf1a8aeaff3723f1bf53740c902005e1199fabad7c538e94a7034fd585339a02f3634893f748929d2a7257643e398130541ae64124c17d4507a97f1cbebeb7b933642b8df479eb59e36cfeffbf1671dd")
    }

    @Test func pointerMovesAndClampsVirtualCursor() {
        var mapper = VNCInputMapper(width: 100, height: 50)
        let out = mapper.messages(for: [.move(dx: 10, dy: -5), .move(dx: 2, dy: 0)])
        // Consecutive moves become one pointer message.
        #expect(out == RFB.pointerEvent(buttons: 0, x: 62, y: 20))
        _ = mapper.messages(for: [.move(dx: 500, dy: 500)])
        #expect(mapper.x == 99 && mapper.y == 49)
    }

    @Test func clickAndScrollUseButtonMasks() {
        var mapper = VNCInputMapper(width: 100, height: 100)
        let click = mapper.messages(for: InputEvent.click(.right))
        #expect(click == RFB.pointerEvent(buttons: 4, x: 50, y: 50) + RFB.pointerEvent(buttons: 0, x: 50, y: 50))
        let scroll = mapper.messages(for: [.scroll(dx: 0, dy: 1.5)])
        // One wheel-up click (button 4 = mask bit 3); the half click is kept for later.
        #expect(scroll == RFB.pointerEvent(buttons: 8, x: 50, y: 50) + RFB.pointerEvent(buttons: 0, x: 50, y: 50))
        let more = mapper.messages(for: [.scroll(dx: 0, dy: 0.5)])
        #expect(more.count == 12)
    }

    @Test func keysUseKeysymsAndReleaseAll() {
        var mapper = VNCInputMapper()
        let down = mapper.messages(for: [.key(.leftGUI, down: true), .key(KeyUsage(0x06), down: true)]) // ⌘ + c
        #expect(down == RFB.keyEvent(0xFFE7, down: true) + RFB.keyEvent(0x63, down: true))
        let release = mapper.messages(for: [.releaseAll])
        #expect(release == RFB.keyEvent(0x63, down: false) + RFB.keyEvent(0xFFE7, down: false))
    }
}
