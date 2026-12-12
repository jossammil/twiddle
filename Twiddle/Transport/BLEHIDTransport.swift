import CoreBluetooth
import HIDKit
import Observation
import UIKit

/// GATT identifiers. iOS refuses the 16-bit short form of SIG-reserved UUIDs
/// when *adding* services, but accepts the same UUID spelled out in full on the
/// Bluetooth base UUID. Advertising still uses the short form.
enum GATT {
    static func sig(_ short: String) -> CBUUID {
        CBUUID(string: "0000\(short)-0000-1000-8000-00805F9B34FB")
    }

    static let hidAdvertised = CBUUID(string: "1812")
    static let hidService = sig("1812")
    static let hidInformation = sig("2A4A")
    static let reportMap = sig("2A4B")
    static let controlPoint = sig("2A4C")
    static let report = sig("2A4D")
    static let protocolMode = sig("2A4E")
    static let reportReference = sig("2908")

    static let deviceInfoService = sig("180A")
    static let manufacturerName = sig("2A29")
    static let modelNumber = sig("2A24")
    static let pnpID = sig("2A50")

    static let batteryService = sig("180F")
    static let batteryLevel = sig("2A19")

    /// pid.codes open-source vendor ID and a test product ID.
    static let vendorID: UInt16 = 0x1209
    static let productID: UInt16 = 0x0007
    static let productVersion: UInt16 = 0x0100
}

/// What the app has learned about the Bluetooth link, for pacing and the stats readout.
struct LinkStats: Equatable {
    /// Reports iOS accepted before it reported the link busy (its send buffer).
    var buffer: Int?
    /// The buffer took every probe without filling up, so it couldn't be measured.
    var bufferIsDeep = false
    /// Reports per second the link delivered while backed up.
    var capacity: Double?
    /// Pointer reports per second Auto is aiming for.
    var targetRate: Double = 45
    /// Reports sent in the last second.
    var sentPerSecond = 0
    /// Times Bluetooth reported busy during normal use.
    var busyCount = 0
    var measuring = false
}

/// Makes the phone a Bluetooth LE HID keyboard + mouse (HID over GATT).
///
/// The computer pairs with it from its own Bluetooth settings; nothing is
/// installed on the computer.
@Observable
final class BLEHIDTransport: NSObject, MultiHostTransport {
    let kind = TransportKind.bluetooth
    private(set) var status: TransportStatus = .off
    /// Keyboard LED state reported by the host (bit 1 = Caps Lock).
    private(set) var ledState: UInt8 = 0
    private(set) var connectedHosts = 0 {
        didSet { if oldValue != connectedHosts { onHostsChanged?(connectedHosts) } }
    }
    /// Called when the number of computers using the keyboard/mouse changes.
    @ObservationIgnored var onHostsChanged: ((Int) -> Void)?
    /// Every device connected right now, oldest first.
    private(set) var hosts: [ConnectedHost] = []
    /// The device that gets input; the others stay connected but idle.
    private(set) var activeHostID: String?
    @ObservationIgnored var onActiveHostChanged: ((String?) -> Void)?
    /// Keep advertising while connected, so a second device can connect too.
    var stayVisible = true {
        didSet { if oldValue != stayVisible { restartAdvertising() } }
    }
    @ObservationIgnored private var centrals: [String: CBCentral] = [:]

    var advertisedName: String {
        didSet { if oldValue != advertisedName { restartAdvertising() } }
    }

    /// Most pointer/scroll reports per second: -1 = automatic, 0 = no limit.
    ///
    /// iOS accepts reports into its own send buffer faster than the link
    /// delivers them; once that buffer fills, every report waits behind it and
    /// the cursor trails the finger. So motion is paced below what the link
    /// carries, and anything in between is summed into the next report.
    @ObservationIgnored var motionRate: Double = -1
    private(set) var stats = LinkStats()

    @ObservationIgnored private var manager: CBPeripheralManager?
    @ObservationIgnored private var builder = ReportBuilder()
    @ObservationIgnored private var pendingServices = 0
    @ObservationIgnored private var servicesReady = false
    @ObservationIgnored private var wantsRunning = false
    @ObservationIgnored private var inputs: [UInt8: CBMutableCharacteristic] = [:]
    @ObservationIgnored private var keyboardOutput: CBMutableCharacteristic?
    @ObservationIgnored private var hidInformation: CBMutableCharacteristic?
    @ObservationIgnored private var reportMap: CBMutableCharacteristic?
    @ObservationIgnored private var protocolMode: CBMutableCharacteristic?
    @ObservationIgnored private var controlPoint: CBMutableCharacteristic?
    @ObservationIgnored private var battery: CBMutableCharacteristic?
    /// Characteristic subscriptions per central.
    @ObservationIgnored private var subscriptions: [UUID: Int] = [:]
    @ObservationIgnored private var queue: [HIDReport] = []
    @ObservationIgnored private var batteryObserver: NSObjectProtocol?
    /// Motion waiting for its slot, already summed.
    @ObservationIgnored private var pendingMotion: HIDReport?
    @ObservationIgnored private var lastMotionSent: CFTimeInterval = 0
    @ObservationIgnored private var motionFlushScheduled = false
    /// Button byte of the last mouse report queued, to tell motion from clicks.
    @ObservationIgnored private var lastButtons: UInt8 = 0
    /// No motion before this time, so a backed-up buffer can empty.
    @ObservationIgnored private var motionHoldUntil: CFTimeInterval = 0

    private enum Calibration: Equatable {
        case idle, filling, draining
        case measuring(start: CFTimeInterval, sent: Int)
    }
    @ObservationIgnored private var calibration = Calibration.idle
    @ObservationIgnored private var calibrationWork: [DispatchWorkItem] = []
    @ObservationIgnored private var statsTimer: Timer?
    @ObservationIgnored private var sentCounter = 0
    @ObservationIgnored private var lastBusy: CFTimeInterval = 0
    private static let probeLimit = 64

    init(advertisedName: String) {
        self.advertisedName = advertisedName
        super.init()
    }

    // MARK: InputTransport

    func start() {
        wantsRunning = true
        if let manager {
            if manager.state == .poweredOn { setUpServicesIfNeeded() }
            return
        }
        manager = CBPeripheralManager(delegate: self, queue: nil, options: [
            CBPeripheralManagerOptionShowPowerAlertKey: true,
        ])
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notifyBattery() }
        }
    }

    func stop() {
        send([.releaseAll])
        wantsRunning = false
        manager?.stopAdvertising()
        manager?.removeAllServices()
        servicesReady = false
        inputs = [:]
        subscriptions = [:]
        queue = []
        pendingMotion = nil
        resetLink()
        forgetHosts()
        status = .off
    }

    // MARK: Several devices

    static func hostID(_ central: CBCentral) -> String { "ble:" + central.identifier.uuidString }

    /// Only the active device gets reports (nil sends to all, used before any is chosen).
    private var target: [CBCentral]? {
        activeHostID.flatMap { centrals[$0] }.map { [$0] }
    }

    func activate(_ id: String) {
        guard id != activeHostID, centrals[id] != nil else { return }
        // Let go of anything held on the device being left.
        send([.releaseAll])
        flush()
        queue = []
        pendingMotion = nil
        builder = ReportBuilder()
        lastButtons = 0
        activeHostID = id
        onActiveHostChanged?(id)
        measureLink(after: [0.3])
        updateStatus()
    }

    private func forgetHosts() {
        centrals = [:]
        hosts = []
        connectedHosts = 0
        if activeHostID != nil {
            activeHostID = nil
            onActiveHostChanged?(nil)
        }
    }

    func send(_ events: [InputEvent]) {
        let reports = builder.apply(events)
        guard connectedHosts > 0 else { return }
        for report in reports {
            if isMotion(report) {
                if var pending = pendingMotion, ReportCoalescer.merge(report, into: &pending) {
                    pendingMotion = pending
                } else {
                    if let pending = pendingMotion { enqueue(pending) }
                    pendingMotion = report
                }
            } else {
                // Keep order: motion that came before a click goes out first.
                if let pending = pendingMotion {
                    enqueue(pending)
                    pendingMotion = nil
                }
                enqueue(report)
            }
        }
        flush()
        pumpMotion()
    }

    /// Releases anything held (used when the app goes to the background).
    func releaseAll() {
        send([.releaseAll])
    }

    // MARK: Setup

    private func setUpServicesIfNeeded() {
        guard wantsRunning, let manager, manager.state == .poweredOn else { return }
        if servicesReady {
            restartAdvertising()
            return
        }
        guard pendingServices == 0 else { return }
        manager.removeAllServices()
        inputs = [:]

        // Device Information
        let manufacturer = CBMutableCharacteristic(type: GATT.manufacturerName, properties: [.read],
                                                   value: Data("Twiddle".utf8), permissions: [.readable])
        let model = CBMutableCharacteristic(type: GATT.modelNumber, properties: [.read],
                                            value: Data("Twiddle for iPhone".utf8), permissions: [.readable])
        var pnp = Data([0x02]) // vendor ID source: USB-IF
        pnp.appendLE(GATT.vendorID)
        pnp.appendLE(GATT.productID)
        pnp.appendLE(GATT.productVersion)
        let pnpID = CBMutableCharacteristic(type: GATT.pnpID, properties: [.read], value: pnp, permissions: [.readable])
        let deviceInfo = CBMutableService(type: GATT.deviceInfoService, primary: true)
        deviceInfo.characteristics = [manufacturer, model, pnpID]

        // Battery
        let batteryLevel = CBMutableCharacteristic(type: GATT.batteryLevel, properties: [.read, .notify],
                                                   value: nil, permissions: [.readable])
        battery = batteryLevel
        let batteryService = CBMutableService(type: GATT.batteryService, primary: true)
        batteryService.characteristics = [batteryLevel]

        // HID. Encryption-required permissions make the host pair (bond) before use.
        let info = CBMutableCharacteristic(type: GATT.hidInformation, properties: [.read],
                                           value: nil, permissions: [.readEncryptionRequired])
        let map = CBMutableCharacteristic(type: GATT.reportMap, properties: [.read],
                                          value: nil, permissions: [.readEncryptionRequired])
        let mode = CBMutableCharacteristic(type: GATT.protocolMode, properties: [.read, .writeWithoutResponse],
                                           value: nil, permissions: [.readEncryptionRequired, .writeEncryptionRequired])
        let control = CBMutableCharacteristic(type: GATT.controlPoint, properties: [.writeWithoutResponse],
                                              value: nil, permissions: [.writeEncryptionRequired])
        hidInformation = info
        reportMap = map
        protocolMode = mode
        controlPoint = control

        var characteristics: [CBMutableCharacteristic] = [info, map, mode, control]
        let inputIDs: [UInt8] = [
            ReportDescriptor.ReportID.keyboard,
            ReportDescriptor.ReportID.mouse,
            ReportDescriptor.ReportID.consumer,
            ReportDescriptor.ReportID.system,
        ]
        for id in inputIDs {
            let report = CBMutableCharacteristic(type: GATT.report, properties: [.read, .notify],
                                                 value: nil, permissions: [.readEncryptionRequired])
            report.descriptors = [CBMutableDescriptor(type: GATT.reportReference, value: Data([id, 0x01]))]
            inputs[id] = report
            characteristics.append(report)
        }
        let output = CBMutableCharacteristic(type: GATT.report, properties: [.read, .write, .writeWithoutResponse],
                                             value: nil, permissions: [.readEncryptionRequired, .writeEncryptionRequired])
        output.descriptors = [CBMutableDescriptor(type: GATT.reportReference,
                                                  value: Data([ReportDescriptor.ReportID.keyboard, 0x02]))]
        keyboardOutput = output
        characteristics.append(output)

        let hid = CBMutableService(type: GATT.hidService, primary: true)
        hid.characteristics = characteristics

        pendingServices = 3
        manager.add(deviceInfo)
        manager.add(batteryService)
        manager.add(hid)
    }

    private func restartAdvertising() {
        guard let manager, manager.state == .poweredOn, servicesReady, wantsRunning else { return }
        manager.stopAdvertising()
        guard connectedHosts == 0 || stayVisible else { return }
        manager.startAdvertising([
            CBAdvertisementDataLocalNameKey: advertisedName,
            CBAdvertisementDataServiceUUIDsKey: [GATT.hidAdvertised],
        ])
    }

    // MARK: Sending

    /// Pointer reports per second in effect right now; 0 = no limit.
    private var effectiveRate: Double {
        motionRate < 0 ? stats.targetRate : motionRate
    }

    private func isMotion(_ report: HIDReport) -> Bool {
        report.id == ReportDescriptor.ReportID.mouse && report.payload.first == lastButtons
            && (effectiveRate > 0 || calibration != .idle)
    }

    /// Sends the pending motion if its slot has come, otherwise schedules it.
    private func pumpMotion() {
        guard pendingMotion != nil, calibration == .idle else { return }
        let rate = effectiveRate
        let interval = rate > 0 ? 1 / rate : 0
        let now = CACurrentMediaTime()
        let due = max(lastMotionSent + interval, motionHoldUntil)
        if now >= due - 0.0005 && queue.isEmpty {
            enqueue(pendingMotion!)
            pendingMotion = nil
            // Keep a steady cadence, but don't bank time while idle.
            lastMotionSent = now - due < interval ? max(due, now - interval / 2) : now
            flush()
            return
        }
        // Either too soon, or Bluetooth is still busy (peripheralManagerIsReady will pump).
        guard !motionFlushScheduled, queue.isEmpty else { return }
        motionFlushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(due - now, 0.001)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.motionFlushScheduled = false
                self.pumpMotion()
            }
        }
    }

    private func enqueue(_ report: HIDReport) {
        // Everything in the queue is still unsent, so motion can be folded together.
        if var last = queue.last, ReportCoalescer.merge(report, into: &last) {
            queue[queue.count - 1] = last
            return
        }
        if queue.count >= 256 {
            // Badly congested: drop queued motion, keep keys, and resync the buttons.
            queue.removeAll { $0.id == ReportDescriptor.ReportID.mouse }
            queue.append(builder.mouseReport(dx: 0, dy: 0, wheel: 0, pan: 0))
        }
        if report.id == ReportDescriptor.ReportID.mouse, let buttons = report.payload.first {
            lastButtons = buttons
        }
        queue.append(report)
    }

    private func flush() {
        guard let manager, calibration == .idle else { return }
        while let report = queue.first {
            guard let characteristic = inputs[report.id] else {
                queue.removeFirst()
                continue
            }
            if manager.updateValue(Data(report.payload), for: characteristic, onSubscribedCentrals: target) {
                queue.removeFirst()
                sentCounter += 1
            } else {
                linkWasBusy()
                return // resumes in peripheralManagerIsReady(toUpdateSubscribers:)
            }
        }
    }

    /// iOS's send buffer is full, so everything sent now waits behind it.
    /// Slow down, and hold motion back until the buffer has emptied.
    private func linkWasBusy() {
        let now = CACurrentMediaTime()
        stats.busyCount += 1
        if motionRate < 0, now - lastBusy > 0.25 {
            stats.targetRate = max(15, stats.targetRate * 0.8)
        }
        lastBusy = now
        if let buffer = stats.buffer, let capacity = stats.capacity, capacity > 0 {
            motionHoldUntil = now + Double(buffer) / capacity
        } else {
            motionHoldUntil = now + 0.1
        }
    }

    // MARK: Measuring the link

    /// Measures the link after `delays` seconds (each), e.g. once the host has
    /// settled its connection parameters.
    func measureLink(after delays: [Double] = [0]) {
        calibrationWork.forEach { $0.cancel() }
        calibrationWork = delays.map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.beginCalibration() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private var probe: Data { Data(builder.mouseReport(dx: 0, dy: 0, wheel: 0, pan: 0).payload) }

    /// Fills iOS's send buffer with empty mouse reports (they move nothing) to
    /// learn its size, then times how fast the link empties it.
    private func beginCalibration() {
        guard connectedHosts > 0, calibration == .idle, let manager,
              let mouse = inputs[ReportDescriptor.ReportID.mouse] else { return }
        flush()
        guard queue.isEmpty else {
            measureLink(after: [0.5])
            return
        }
        stats.measuring = true
        calibration = .filling
        var accepted = 0
        while accepted < Self.probeLimit,
              manager.updateValue(probe, for: mouse, onSubscribedCentrals: target) {
            accepted += 1
        }
        stats.buffer = accepted
        if accepted >= Self.probeLimit {
            // Never filled: can't time the drain. Pace cautiously.
            stats.bufferIsDeep = true
            finishCalibration(capacity: nil, drainTime: Double(accepted) / 30)
            return
        }
        stats.bufferIsDeep = false
        calibration = .measuring(start: CACurrentMediaTime(), sent: 0)
        // In case the host goes quiet mid-measurement.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, case let .measuring(start, sent) = self.calibration else { return }
                self.finishCalibration(capacity: Double(sent) / (CACurrentMediaTime() - start),
                                       drainTime: 0.2)
            }
        }
    }

    /// Called whenever iOS has room again while measuring.
    private func continueCalibration() {
        guard case .measuring(let start, var sent) = calibration, let manager,
              let mouse = inputs[ReportDescriptor.ReportID.mouse] else { return }
        while manager.updateValue(probe, for: mouse, onSubscribedCentrals: target) {
            sent += 1
        }
        let elapsed = CACurrentMediaTime() - start
        if elapsed >= 0.5 && sent >= 4 {
            let capacity = Double(sent) / elapsed
            finishCalibration(capacity: capacity, drainTime: Double(stats.buffer ?? 0) / capacity)
        } else {
            calibration = .measuring(start: start, sent: sent)
        }
    }

    private func finishCalibration(capacity: Double?, drainTime: Double) {
        calibration = .draining
        if let capacity, capacity.isFinite {
            stats.capacity = capacity
            // Leave headroom so the buffer stays empty.
            stats.targetRate = min(max(capacity * 0.7, 15), 120)
        } else {
            stats.targetRate = 40
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + min(drainTime, 3) + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.calibration = .idle
                self.stats.measuring = false
                self.flush()
                self.pumpMotion()
            }
        }
    }

    private func startStatsTimer() {
        guard statsTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickStats() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer
    }

    private func tickStats() {
        stats.sentPerSecond = sentCounter
        sentCounter = 0
        // Creep back up after slowing down, toward the measured headroom.
        if motionRate < 0, CACurrentMediaTime() - lastBusy > 3 {
            let ceiling = stats.capacity.map { min(max($0 * 0.7, 15), 120) } ?? 45
            if stats.targetRate < ceiling { stats.targetRate = min(ceiling, stats.targetRate * 1.08) }
        }
    }

    private func resetLink() {
        calibrationWork.forEach { $0.cancel() }
        calibrationWork = []
        calibration = .idle
        statsTimer?.invalidate()
        statsTimer = nil
        motionHoldUntil = 0
        stats = LinkStats()
    }

    private var batteryPercent: UInt8 {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? 100 : UInt8(max(0, min(100, (level * 100).rounded())))
    }

    private func notifyBattery() {
        guard let manager, let battery, connectedHosts > 0 else { return }
        manager.updateValue(Data([batteryPercent]), for: battery, onSubscribedCentrals: nil)
    }

    private func updateStatus() {
        guard wantsRunning else {
            status = .off
            return
        }
        if connectedHosts > 0 {
            status = .connected(connectedHosts == 1 ? "Computer connected" : "\(connectedHosts) devices connected")
        } else if servicesReady {
            status = .waiting
        }
    }

    private func value(for characteristic: CBCharacteristic) -> Data? {
        if characteristic === reportMap { return Data(ReportDescriptor.bytes) }
        if characteristic === hidInformation { return Data([0x11, 0x01, 0x00, 0x02]) } // HID 1.11, no country, normally connectable
        if characteristic === protocolMode { return Data([0x01]) } // report protocol
        if characteristic === keyboardOutput { return Data([ledState]) }
        if characteristic === battery { return Data([batteryPercent]) }
        if let id = inputs.first(where: { $0.value === characteristic })?.key {
            switch id {
            case ReportDescriptor.ReportID.keyboard: return Data(builder.keyboardReport.payload)
            case ReportDescriptor.ReportID.mouse: return Data(builder.mouseReport(dx: 0, dy: 0, wheel: 0, pan: 0).payload)
            case ReportDescriptor.ReportID.consumer: return Data(builder.consumerReport.payload)
            default: return Data(builder.systemReport.payload)
            }
        }
        return nil
    }
}

extension BLEHIDTransport: @preconcurrency CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        switch peripheral.state {
        case .poweredOn:
            servicesReady = false
            pendingServices = 0
            setUpServicesIfNeeded()
        case .poweredOff:
            status = .unavailable("Bluetooth is off")
            servicesReady = false
            subscriptions = [:]
            resetLink()
            forgetHosts()
        case .unauthorized:
            status = .unauthorized
        case .unsupported:
            status = .unavailable("Bluetooth isn't available here")
        case .resetting:
            status = .connecting("Bluetooth")
        default:
            break
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        pendingServices = max(0, pendingServices - 1)
        if let error {
            status = .failed("Couldn't add \(service.uuid): \(error.localizedDescription)")
            return
        }
        if pendingServices == 0 {
            servicesReady = true
            updateStatus()
            restartAdvertising()
        }
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error { status = .failed("Advertising failed: \(error.localizedDescription)") }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didSubscribeTo characteristic: CBCharacteristic) {
        let isNewHost = subscriptions[central.identifier, default: 0] == 0
        subscriptions[central.identifier, default: 0] += 1
        connectedHosts = subscriptions.count
        if isNewHost {
            let id = Self.hostID(central)
            centrals[id] = central
            hosts.append(ConnectedHost(id: id, since: .now))
            peripheral.setDesiredConnectionLatency(.low, for: central)
            startStatsTimer()
            if activeHostID == nil {
                activeHostID = id
                onActiveHostChanged?(id)
                // Measure once subscriptions settle, and again after the host has
                // had time to change the connection parameters.
                measureLink(after: [1.5, 8])
            } else {
                // The device just reached for is the one to use.
                activate(id)
                measureLink(after: [1.5, 8])
            }
        }
        if characteristic === battery {
            peripheral.updateValue(Data([batteryPercent]), for: battery!, onSubscribedCentrals: [central])
        } else if let data = value(for: characteristic), let mutable = characteristic as? CBMutableCharacteristic {
            // Hosts may stall until they get a first (empty) report.
            peripheral.updateValue(data, for: mutable, onSubscribedCentrals: [central])
        }
        if !stayVisible { peripheral.stopAdvertising() }
        updateStatus()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didUnsubscribeFrom characteristic: CBCharacteristic) {
        let remaining = subscriptions[central.identifier, default: 1] - 1
        subscriptions[central.identifier] = remaining > 0 ? remaining : nil
        connectedHosts = subscriptions.count
        if remaining <= 0 {
            let id = Self.hostID(central)
            centrals[id] = nil
            hosts.removeAll { $0.id == id }
            if activeHostID == id {
                queue = []
                pendingMotion = nil
                lastButtons = 0
                builder = ReportBuilder()
                activeHostID = hosts.last?.id
                onActiveHostChanged?(activeHostID)
                if activeHostID != nil { measureLink(after: [0.3]) }
            }
        }
        if connectedHosts == 0 {
            queue = []
            pendingMotion = nil
            resetLink()
            lastButtons = 0
            builder = ReportBuilder()
            restartAdvertising()
        }
        updateStatus()
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        if case .measuring = calibration {
            continueCalibration()
            return
        }
        flush()
        pumpMotion()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard let data = value(for: request.characteristic) else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        guard request.offset <= data.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = data.subdata(in: request.offset..<data.count)
        peripheral.respond(to: request, withResult: .success)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            if request.characteristic === keyboardOutput, let byte = request.value?.first {
                ledState = byte
            }
            // Protocol Mode and Control Point writes (boot mode, suspend) need no action:
            // we always send report-protocol reports.
        }
        if let first = requests.first {
            peripheral.respond(to: first, withResult: .success)
        }
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }
}
