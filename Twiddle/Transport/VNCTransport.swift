import Foundation
import HIDKit
import Network
import Observation
import Security

/// A computer to control over Wi-Fi, through its built-in screen sharing.
struct VNCTarget: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Shown in the app.
    var name: String
    /// Host name or address; empty when connecting to a Bonjour service.
    var host: String = ""
    var port: UInt16 = 5900
    /// Bonjour service name (from the nearby list), when there is one.
    var serviceName: String?
    var username: String = ""

    var endpoint: NWEndpoint {
        if let serviceName, host.isEmpty {
            return .service(name: serviceName, type: "_rfb._tcp", domain: "local.", interface: nil)
        }
        return .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 5900)
    }

    var password: String {
        get { Keychain.read(account: id.uuidString) ?? "" }
        nonmutating set { Keychain.write(newValue, account: id.uuidString) }
    }
}

/// Drives a Mac (or any VNC server) over the network: macOS Screen Sharing
/// is built in, so still nothing is installed on the computer. Input only;
/// the screen is never drawn.
@Observable
final class VNCTransport: InputTransport {
    let kind = TransportKind.wifi
    private(set) var status: TransportStatus = .off
    private(set) var target: VNCTarget?
    /// Screen size the server reported.
    private(set) var screen: (width: Int, height: Int)?
    private(set) var serverName: String?

    /// Pointer speed setting (1 = one screen point per unit of motion).
    var speed: Double = 1 { didSet { mapper.speed = effectiveSpeed } }

    /// Retina Macs share their screen in pixels, two per point.
    private var effectiveSpeed: Double {
        speed * ((screen?.width ?? 0) > 3200 ? 2 : 1)
    }

    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var keepAlive: Timer?
    @ObservationIgnored private var mapper = VNCInputMapper()
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var wantsRunning = false
    @ObservationIgnored private var bytesPerPixel = 4
    @ObservationIgnored private var retryDelay = 2.0

    func configure(_ target: VNCTarget?) {
        guard target != self.target else { return }
        self.target = target
        if wantsRunning { reconnect() }
    }

    func start() {
        wantsRunning = true
        if connection == nil { reconnect() }
    }

    func stop() {
        wantsRunning = false
        if ready { send([.releaseAll]) }
        disconnect()
        status = .off
    }

    func send(_ events: [InputEvent]) {
        guard ready, let connection else { return }
        let data = mapper.messages(for: events)
        guard !data.isEmpty else { return }
        connection.send(content: data, completion: .idempotent)
    }

    /// Connect again now (after changing settings, or from a Retry button).
    func reconnect() {
        disconnect()
        guard wantsRunning else { return }
        guard let target, !target.host.isEmpty || target.serviceName != nil else {
            status = .unavailable("Set up Wi-Fi in Settings")
            return
        }
        status = .connecting(target.name)
        let connection = NWConnection(to: target.endpoint, using: .tcp)
        self.connection = connection
        connection.start(queue: .main)
        session = Task { [weak self] in
            do {
                try await self?.run(connection, target: target)
            } catch is CancellationError {
            } catch {
                self?.failed(error, connection: connection)
            }
        }
    }

    // MARK: Session

    private func disconnect() {
        session?.cancel()
        session = nil
        keepAlive?.invalidate()
        keepAlive = nil
        connection?.cancel()
        connection = nil
        ready = false
    }

    private func failed(_ error: Error, connection: NWConnection) {
        guard connection === self.connection else { return }
        disconnect()
        let message = (error as? VNCError)?.message ?? error.localizedDescription
        status = .failed(message)
        if case .signInFailed = error as? VNCError { return } // Don't retry a wrong password.
        guard wantsRunning else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.wantsRunning, self.connection == nil else { return }
                self.reconnect()
            }
        }
    }

    private func run(_ connection: NWConnection, target: VNCTarget) async throws {
        let io = Wire(connection)
        let version = try await io.read(12)
        guard version.starts(with: Data("RFB ".utf8)) else { throw VNCError.protocolError("That isn't a screen sharing server") }
        try await io.write(RFB.clientVersion)

        let count = Int(try await io.read(1)[0])
        if count == 0 { throw VNCError.protocolError(try await io.reason()) }
        let offered = [UInt8](try await io.read(count))
        let password = target.password

        if offered.contains(RFB.Security.appleRemoteDesktop.rawValue), !target.username.isEmpty {
            try await io.write(Data([RFB.Security.appleRemoteDesktop.rawValue]))
            let header = try await io.read(4)
            let generator = header.prefix(2)
            let length = Int(header[2]) << 8 | Int(header[3])
            let prime = try await io.read(length)
            let serverKey = try await io.read(length)
            guard let response = RFB.ardResponse(generator: generator, prime: prime, serverKey: serverKey,
                                                 username: target.username, password: password)
            else { throw VNCError.protocolError("Couldn't compute the sign-in response") }
            try await io.write(response)
        } else if offered.contains(RFB.Security.vncPassword.rawValue) {
            try await io.write(Data([RFB.Security.vncPassword.rawValue]))
            let challenge = try await io.read(16)
            guard let response = RFB.vncPasswordResponse(challenge: challenge, password: password)
            else { throw VNCError.protocolError("Couldn't compute the password response") }
            try await io.write(response)
        } else if offered.contains(RFB.Security.none.rawValue) {
            try await io.write(Data([RFB.Security.none.rawValue]))
        } else if offered.contains(RFB.Security.appleRemoteDesktop.rawValue) {
            throw VNCError.signInFailed("Enter the Mac's user name and password")
        } else {
            throw VNCError.protocolError("This computer only offers sign-in methods Twiddle doesn't know (\(offered.map(String.init).joined(separator: ", ")))")
        }

        let result = try await io.read(4)
        if result != Data([0, 0, 0, 0]) {
            let why = (try? await io.reason()) ?? ""
            throw VNCError.signInFailed(why.isEmpty ? "Wrong user name or password" : why)
        }

        try await io.write(Data([1])) // ClientInit: share the session with others
        let initData = try await io.read(24)
        let width = Int(initData[0]) << 8 | Int(initData[1])
        let height = Int(initData[2]) << 8 | Int(initData[3])
        bytesPerPixel = max(1, Int(initData[4]) / 8)
        let nameLength = Int(initData[20]) << 24 | Int(initData[21]) << 16 | Int(initData[22]) << 8 | Int(initData[23])
        let name = String(decoding: try await io.read(min(nameLength, 4096)), as: UTF8.self)

        mapper = VNCInputMapper(width: width, height: height)
        screen = (width, height)
        mapper.speed = effectiveSpeed
        serverName = name
        try await io.write(RFB.setEncodings([RFB.Encoding.raw, RFB.Encoding.desktopSize, RFB.Encoding.cursorPosition]))
        try await io.write(RFB.updateRequest(incremental: false))
        ready = true
        retryDelay = 2
        status = .connected(name.isEmpty ? target.name : name)
        startKeepAlive()

        try await readMessages(io)
    }

    /// Reads (and mostly skips) what the server sends, so the connection keeps flowing.
    private func readMessages(_ io: Wire) async throws {
        while !Task.isCancelled {
            let type = try await io.read(1)[0]
            switch type {
            case 0: // FramebufferUpdate
                let header = try await io.read(3)
                let rects = Int(header[1]) << 8 | Int(header[2])
                for _ in 0..<rects {
                    let r = try await io.read(12)
                    let x = Int(r[0]) << 8 | Int(r[1]), y = Int(r[2]) << 8 | Int(r[3])
                    let w = Int(r[4]) << 8 | Int(r[5]), h = Int(r[6]) << 8 | Int(r[7])
                    let encoding = Int32(bitPattern: UInt32(r[8]) << 24 | UInt32(r[9]) << 16 | UInt32(r[10]) << 8 | UInt32(r[11]))
                    switch encoding {
                    case RFB.Encoding.raw:
                        try await io.skip(w * h * bytesPerPixel)
                    case RFB.Encoding.desktopSize:
                        mapper.resize(width: w, height: h)
                        screen = (w, h)
                        mapper.speed = effectiveSpeed
                    case RFB.Encoding.cursorPosition:
                        mapper.setCursor(x: x, y: y)
                    default:
                        throw VNCError.protocolError("Unexpected screen data (encoding \(encoding))")
                    }
                }
            case 1: // SetColourMapEntries
                let header = try await io.read(5)
                try await io.skip(6 * (Int(header[3]) << 8 | Int(header[4])))
            case 2: // Bell
                break
            case 3: // ServerCutText (clipboard)
                let header = try await io.read(7)
                try await io.skip(Int(header[3]) << 24 | Int(header[4]) << 16 | Int(header[5]) << 8 | Int(header[6]))
            default:
                throw VNCError.protocolError("Unexpected message \(type) from the server")
            }
        }
    }

    /// A tiny update request every few seconds keeps the session alive and
    /// brings back the real cursor position if the server reports it.
    private func startKeepAlive() {
        keepAlive?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.ready, let connection = self.connection else { return }
                connection.send(content: RFB.updateRequest(incremental: true), completion: .idempotent)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        keepAlive = timer
    }
}

enum VNCError: Error {
    case protocolError(String)
    case signInFailed(String)
    case closed

    var message: String {
        switch self {
        case let .protocolError(why), let .signInFailed(why): why
        case .closed: "The computer closed the connection"
        }
    }
}

/// Exact-length reads and writes on an NWConnection.
private struct Wire {
    let connection: NWConnection

    init(_ connection: NWConnection) { self.connection = connection }

    func read(_ count: Int) async throws -> Data {
        guard count > 0 else { return Data() }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: isComplete ? VNCError.closed : VNCError.protocolError("Short read"))
                }
            }
        }
    }

    func skip(_ count: Int) async throws {
        var left = count
        while left > 0 {
            let chunk = min(left, 65_536)
            _ = try await read(chunk)
            left -= chunk
        }
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    /// A length-prefixed reason string (RFB 3.8 failure messages).
    func reason() async throws -> String {
        let length = try await read(4)
        let n = Int(length[0]) << 24 | Int(length[1]) << 16 | Int(length[2]) << 8 | Int(length[3])
        return String(decoding: try await read(min(n, 4096)), as: UTF8.self)
    }
}

/// Stores Wi-Fi passwords in the iOS Keychain (this device only).
enum Keychain {
    private static let service = "io.github.jossammil.twiddle.vnc"
    /// Used when the Keychain isn't available (some containers), for this run only.
    nonisolated(unsafe) private static var memory: [String: String] = [:]

    static func read(account: String) -> String? {
        if let value = memory[account] { return value }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        memory[account] = value.isEmpty ? nil : value
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
