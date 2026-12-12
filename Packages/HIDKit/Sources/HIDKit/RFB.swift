import CommonCrypto
import CryptoKit
import Foundation

/// The parts of the Remote Framebuffer (VNC) protocol Twiddle needs to drive a
/// computer's built-in screen sharing: the handshake, sign-in, and input
/// messages. Twiddle never draws the screen.
public enum RFB {
    /// Twiddle speaks plain RFB 3.8, which macOS accepts alongside its own 3.889.
    public static let clientVersion = Data("RFB 003.008\n".utf8)

    public enum Security: UInt8, Sendable {
        case none = 1
        /// VNC password (DES challenge).
        case vncPassword = 2
        /// Apple Remote Desktop: Mac user name and password (Diffie-Hellman + AES).
        case appleRemoteDesktop = 30
    }

    public enum Encoding {
        public static let raw: Int32 = 0
        public static let desktopSize: Int32 = -223
        public static let cursorPosition: Int32 = -232
    }

    // MARK: Client messages

    public static func setEncodings(_ encodings: [Int32]) -> Data {
        var d = Data([2, 0])
        d.appendBE(UInt16(encodings.count))
        for e in encodings { d.appendBE(UInt32(bitPattern: e)) }
        return d
    }

    public static func updateRequest(incremental: Bool, x: UInt16 = 0, y: UInt16 = 0,
                                     width: UInt16 = 1, height: UInt16 = 1) -> Data {
        var d = Data([3, incremental ? 1 : 0])
        d.appendBE(x)
        d.appendBE(y)
        d.appendBE(width)
        d.appendBE(height)
        return d
    }

    public static func keyEvent(_ keysym: UInt32, down: Bool) -> Data {
        var d = Data([4, down ? 1 : 0, 0, 0])
        d.appendBE(keysym)
        return d
    }

    public static func pointerEvent(buttons: UInt8, x: UInt16, y: UInt16) -> Data {
        var d = Data([5, buttons])
        d.appendBE(x)
        d.appendBE(y)
        return d
    }

    // MARK: Sign-in

    /// Response to a VNC password challenge: the challenge DES-encrypted with
    /// the password (first 8 bytes, each byte's bits mirrored, as VNC does).
    public static func vncPasswordResponse(challenge: Data, password: String) -> Data? {
        guard challenge.count == 16 else { return nil }
        var key = [UInt8](repeating: 0, count: 8)
        for (i, byte) in password.utf8.prefix(8).enumerated() { key[i] = mirrored(byte) }
        return crypt(algorithm: CCAlgorithm(kCCAlgorithmDES), key: key, data: challenge)
    }

    /// Response to Apple Remote Desktop sign-in (security type 30).
    ///
    /// The server sends a Diffie-Hellman generator, prime and public key. Both
    /// sides derive the same secret; its MD5 is the AES-128 key for the user
    /// name and password (64 bytes each, NUL-terminated). The reply is the
    /// encrypted credentials followed by the client's public key.
    public static func ardResponse(generator: Data, prime: Data, serverKey: Data,
                                   username: String, password: String,
                                   privateKey: Data? = nil, filler: Data? = nil) -> Data? {
        let length = prime.count
        guard length > 0, serverKey.count == length, prime.last.map({ $0 & 1 == 1 }) == true else { return nil }
        let p = BigUInt(bigEndian: prime)
        let priv = privateKey ?? randomBytes(32)
        guard let publicKey = BigUInt.modPow(BigUInt(bigEndian: generator), BigUInt(bigEndian: priv), p),
              let secret = BigUInt.modPow(BigUInt(bigEndian: serverKey), BigUInt(bigEndian: priv), p) else { return nil }
        let key = Array(Insecure.MD5.hash(data: secret.bigEndian(count: length)))

        var credentials = filler.map { [UInt8]($0.prefix(128)) } ?? [UInt8](randomBytes(128))
        if credentials.count < 128 { credentials += [UInt8](repeating: 0, count: 128 - credentials.count) }
        let user = Array(username.utf8.prefix(63)), pass = Array(password.utf8.prefix(63))
        credentials.replaceSubrange(0..<user.count, with: user)
        credentials[user.count] = 0
        credentials.replaceSubrange(64..<64 + pass.count, with: pass)
        credentials[64 + pass.count] = 0

        guard let encrypted = crypt(algorithm: CCAlgorithm(kCCAlgorithmAES), key: key, data: Data(credentials)) else { return nil }
        return encrypted + publicKey.bigEndian(count: length)
    }

    private static func mirrored(_ byte: UInt8) -> UInt8 {
        var b = byte, r: UInt8 = 0
        for _ in 0..<8 { r = (r << 1) | (b & 1); b >>= 1 }
        return r
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max) }
        return Data(bytes)
    }

    /// Block-cipher encryption in ECB mode without padding.
    private static func crypt(algorithm: CCAlgorithm, key: [UInt8], data: Data) -> Data? {
        var out = [UInt8](repeating: 0, count: data.count + 16)
        var moved = 0
        let status = data.withUnsafeBytes { input in
            CCCrypt(CCOperation(kCCEncrypt), algorithm, CCOptions(kCCOptionECBMode),
                    key, key.count, nil, input.baseAddress, data.count, &out, out.count, &moved)
        }
        guard status == kCCSuccess else { return nil }
        return Data(out.prefix(moved))
    }
}

/// Turns input events into RFB messages. VNC pointers are absolute, so this
/// keeps a virtual cursor that relative motion moves around the screen.
public struct VNCInputMapper: Sendable {
    public var width: Int
    public var height: Int
    public private(set) var x: Double
    public private(set) var y: Double
    /// Screen pixels per unit of motion.
    public var speed: Double = 1

    private var buttons: UInt8 = 0
    private var keysDown: [UInt32] = []
    private var scrollRemainder = (x: 0.0, y: 0.0)

    public init(width: Int = 1920, height: Int = 1080) {
        self.width = width
        self.height = height
        x = Double(width) / 2
        y = Double(height) / 2
    }

    /// The server reported where the cursor really is (it may have moved by other means).
    public mutating func setCursor(x: Int, y: Int) {
        self.x = Double(x)
        self.y = Double(y)
        clamp()
    }

    public mutating func resize(width: Int, height: Int) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        clamp()
    }

    public mutating func messages(for events: [InputEvent]) -> Data {
        var out = Data()
        var moved = false
        func flushMove() {
            if moved { out += pointer() }
            moved = false
        }
        for event in events {
            switch event {
            case let .move(dx, dy):
                x += dx * speed
                y += dy * speed
                clamp()
                moved = true
            case let .button(button, down):
                flushMove()
                guard let bit = Self.maskBit(button) else { continue }
                if down { buttons |= bit } else { buttons &= ~bit }
                out += pointer()
            case let .scroll(dx, dy):
                flushMove()
                out += scroll(dx: dx, dy: dy)
            case let .key(usage, down):
                flushMove()
                guard let sym = KeyMap.keysym(for: usage) else { continue }
                out += key(sym, down: down)
            case let .consumer(usage, down):
                flushMove()
                guard let sym = Self.mediaKeysyms[usage] else { continue }
                out += key(sym, down: down)
            case .system:
                continue
            case .releaseAll:
                flushMove()
                for sym in keysDown.reversed() { out += RFB.keyEvent(sym, down: false) }
                keysDown = []
                if buttons != 0 {
                    buttons = 0
                    out += pointer()
                }
            }
        }
        flushMove()
        return out
    }

    private mutating func key(_ sym: UInt32, down: Bool) -> Data {
        if down {
            if !keysDown.contains(sym) { keysDown.append(sym) }
        } else {
            keysDown.removeAll { $0 == sym }
        }
        return RFB.keyEvent(sym, down: down)
    }

    private func pointer() -> Data {
        RFB.pointerEvent(buttons: buttons, x: UInt16(x.rounded(.down)), y: UInt16(y.rounded(.down)))
    }

    /// Wheel clicks are buttons 4/5 (up/down) and 6/7 (left/right), pressed and released.
    private mutating func scroll(dx: Double, dy: Double) -> Data {
        let sx = dx + scrollRemainder.x, sy = dy + scrollRemainder.y
        let ix = Int(sx.rounded(.towardZero)), iy = Int(sy.rounded(.towardZero))
        scrollRemainder = (sx - Double(ix), sy - Double(iy))
        var out = Data()
        func clicks(_ count: Int, _ bit: UInt8) {
            for _ in 0..<min(abs(count), 30) {
                out += RFB.pointerEvent(buttons: buttons | bit, x: UInt16(x), y: UInt16(y))
                out += pointer()
            }
        }
        clicks(iy, iy > 0 ? 1 << 3 : 1 << 4)
        clicks(ix, ix > 0 ? 1 << 6 : 1 << 5)
        return out
    }

    private mutating func clamp() {
        x = min(max(x, 0), Double(width - 1))
        y = min(max(y, 0), Double(height - 1))
    }

    private static func maskBit(_ button: MouseButton) -> UInt8? {
        switch button {
        case .left: 1
        case .middle: 2
        case .right: 4
        case .back, .forward: nil
        }
    }

    /// XF86 keysyms for media keys; servers that don't know them ignore them.
    static let mediaKeysyms: [ConsumerUsage: UInt32] = [
        .playPause: 0x1008FF14, .nextTrack: 0x1008FF17, .previousTrack: 0x1008FF16,
        .mute: 0x1008FF12, .volumeDown: 0x1008FF11, .volumeUp: 0x1008FF13,
        .brightnessUp: 0x1008FF02, .brightnessDown: 0x1008FF03, .eject: 0x1008FF2C,
    ]
}

// MARK: - Big integers for Diffie-Hellman

/// Just enough unsigned big-integer arithmetic for modular exponentiation
/// (Montgomery multiplication, odd modulus). Little-endian 32-bit limbs.
struct BigUInt {
    var limbs: [UInt32]

    init(limbs: [UInt32]) { self.limbs = limbs }

    init(bigEndian data: Data) {
        let bytes = [UInt8](data)
        var limbs = [UInt32](repeating: 0, count: max(1, (bytes.count + 3) / 4))
        for (i, byte) in bytes.reversed().enumerated() {
            limbs[i / 4] |= UInt32(byte) << (8 * UInt32(i % 4))
        }
        self.limbs = limbs
    }

    func bigEndian(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let limb = i / 4
            guard limb < limbs.count else { break }
            bytes[count - 1 - i] = UInt8(truncatingIfNeeded: limbs[limb] >> (8 * UInt32(i % 4)))
        }
        return Data(bytes)
    }

    var isZero: Bool { limbs.allSatisfy { $0 == 0 } }

    /// base^exponent mod modulus, for an odd modulus.
    static func modPow(_ base: BigUInt, _ exponent: BigUInt, _ modulus: BigUInt) -> BigUInt? {
        var m = modulus.limbs
        while m.count > 1 && m.last == 0 { m.removeLast() }
        guard m[0] & 1 == 1 else { return nil }
        let n = m.count

        // m' = -m⁻¹ mod 2³² (Newton's iteration)
        var inv: UInt32 = 1
        for _ in 0..<5 { inv = inv &* (2 &- m[0] &* inv) }
        let mPrime = 0 &- inv

        func geq(_ a: [UInt32], _ b: [UInt32]) -> Bool {
            for i in stride(from: n - 1, through: 0, by: -1) where a[i] != b[i] { return a[i] > b[i] }
            return true
        }
        func subtract(_ a: inout [UInt32], _ b: [UInt32]) {
            var borrow: Int64 = 0
            for i in 0..<n {
                let d = Int64(a[i]) - Int64(b[i]) - borrow
                a[i] = UInt32(truncatingIfNeeded: d)
                borrow = d < 0 ? 1 : 0
            }
        }
        /// x mod m for any length x, by shifting in one bit at a time.
        func reduce(_ x: [UInt32]) -> [UInt32] {
            var r = [UInt32](repeating: 0, count: n)
            for limb in x.reversed() {
                for bit in stride(from: 31, through: 0, by: -1) {
                    let top = r[n - 1] >> 31
                    for i in stride(from: n - 1, to: 0, by: -1) { r[i] = (r[i] << 1) | (r[i - 1] >> 31) }
                    r[0] = (r[0] << 1) | ((limb >> UInt32(bit)) & 1)
                    if top == 1 || geq(r, m) { subtract(&r, m) }
                }
            }
            return r
        }
        func montMul(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
            var t = [UInt32](repeating: 0, count: n + 2)
            for i in 0..<n {
                var carry: UInt64 = 0
                for j in 0..<n {
                    let s = UInt64(t[j]) + UInt64(a[j]) * UInt64(b[i]) + carry
                    t[j] = UInt32(truncatingIfNeeded: s)
                    carry = s >> 32
                }
                var s = UInt64(t[n]) + carry
                t[n] = UInt32(truncatingIfNeeded: s)
                t[n + 1] = UInt32(s >> 32)

                let q = t[0] &* mPrime
                s = UInt64(t[0]) + UInt64(q) * UInt64(m[0])
                carry = s >> 32
                for j in 1..<n {
                    s = UInt64(t[j]) + UInt64(q) * UInt64(m[j]) + carry
                    t[j - 1] = UInt32(truncatingIfNeeded: s)
                    carry = s >> 32
                }
                s = UInt64(t[n]) + carry
                t[n - 1] = UInt32(truncatingIfNeeded: s)
                t[n] = t[n + 1] + UInt32(s >> 32)
            }
            var result = Array(t[0..<n])
            if t[n] != 0 || geq(result, m) { subtract(&result, m) }
            return result
        }

        // R² mod m, with R = 2^(32n)
        var r2Source = [UInt32](repeating: 0, count: 2 * n + 1)
        r2Source[2 * n] = 1
        let r2 = reduce(r2Source)
        var one = [UInt32](repeating: 0, count: n)
        one[0] = 1

        let b = montMul(reduce(base.limbs), r2)
        var x = montMul(one, r2) // R mod m
        for limb in exponent.limbs.reversed() {
            for bit in stride(from: 31, through: 0, by: -1) {
                x = montMul(x, x)
                if (limb >> UInt32(bit)) & 1 == 1 { x = montMul(x, b) }
            }
        }
        return BigUInt(limbs: montMul(x, one))
    }
}

extension Data {
    mutating func appendBE(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }

    mutating func appendBE(_ value: UInt32) {
        append(UInt8(value >> 24))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}
