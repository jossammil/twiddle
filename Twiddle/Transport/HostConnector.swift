import CoreBluetooth
import Observation
import UIKit

/// Connects *from* the iPhone to a computer, for when the computer can't pair
/// from its own Bluetooth settings.
///
/// A Mac or iPad signed in to the same Apple ID already knows this iPhone
/// (iCloud shares the Bluetooth keys), so it hides the iPhone's advertisement
/// from its Bluetooth list. Connecting from the phone instead opens a link the
/// computer accepts with the shared keys; the computer then finds Twiddle's
/// keyboard and mouse on that link and starts using them.
@Observable
final class HostConnector: NSObject {
    struct Nearby: Identifiable, Equatable {
        let id: UUID
        var name: String?
        var rssi: Int
        var isApple: Bool
        var lastSeen: Date
    }

    struct Saved: Identifiable, Codable, Equatable {
        let id: UUID
        var name: String
    }

    enum LinkState: Equatable {
        case connecting, linked
        case failed(String)
    }

    private(set) var isScanning = false
    private(set) var bluetoothOn = false
    private(set) var nearby: [UUID: Nearby] = [:]
    /// Computers connected this way before; reconnected automatically.
    private(set) var saved: [Saved] = [] {
        didSet { persist() }
    }
    private(set) var links: [UUID: LinkState] = [:]

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var pruneTimer: Timer?
    private static let savedKey = "connector.savedHosts"
    private static let appleCompanyID: UInt16 = 0x004C

    /// Services Apple devices expose; used to list computers already linked to this iPhone.
    private static let knownServices = [
        CBUUID(string: "D0611E78-BBB4-4591-A5F8-487910AE4366"), // Apple Continuity
        CBUUID(string: "9FA480E0-4967-4542-9390-D343DC5D04AE"), // Apple Nearby
        GATT.deviceInfoService,
        GATT.batteryService,
    ]

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let list = try? JSONDecoder().decode([Saved].self, from: data) {
            saved = list
        }
    }

    /// Creates the Bluetooth central and reconnects saved computers.
    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    func startScanning() {
        wantsScan = true
        start()
        beginScanIfReady()
    }

    func stopScanning() {
        wantsScan = false
        central?.stopScan()
        isScanning = false
        pruneTimer?.invalidate()
        pruneTimer = nil
    }

    func isSaved(_ id: UUID) -> Bool { saved.contains { $0.id == id } }

    func connect(_ id: UUID, name: String) {
        if let index = saved.firstIndex(where: { $0.id == id }) {
            saved[index].name = name
        } else {
            saved.append(Saved(id: id, name: name))
        }
        connect(id)
    }

    func forget(_ id: UUID) {
        saved.removeAll { $0.id == id }
        if let peripheral = peripherals[id] { central?.cancelPeripheralConnection(peripheral) }
        links[id] = nil
    }

    /// Computers to list: saved ones first, then what's nearby.
    var visibleNearby: [Nearby] {
        nearby.values
            .filter { !isSaved($0.id) }
            .sorted { ($0.isApple ? 1 : 0, $0.rssi) > ($1.isApple ? 1 : 0, $1.rssi) }
    }

    // MARK: Private

    private func connect(_ id: UUID) {
        guard let central, central.state == .poweredOn else { return }
        let peripheral = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let peripheral else {
            links[id] = .failed("Not found nearby")
            return
        }
        peripherals[id] = peripheral
        links[id] = peripheral.state == .connected ? .linked : .connecting
        // A pending connect never times out, so this also waits for the computer to come in range.
        central.connect(peripheral, options: nil)
    }

    private func beginScanIfReady() {
        guard wantsScan, let central, central.state == .poweredOn, !isScanning else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
        for peripheral in central.retrieveConnectedPeripherals(withServices: Self.knownServices) {
            peripherals[peripheral.identifier] = peripheral
            note(peripheral, rssi: -50, isApple: true, advertisedName: nil)
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-10)
        nearby = nearby.filter { $0.value.lastSeen > cutoff || links[$0.key] != nil }
    }

    private func note(_ peripheral: CBPeripheral, rssi: Int, isApple: Bool, advertisedName: String?) {
        let id = peripheral.identifier
        var entry = nearby[id] ?? Nearby(id: id, name: nil, rssi: rssi, isApple: isApple, lastSeen: .now)
        if let name = advertisedName ?? peripheral.name, !name.isEmpty { entry.name = name }
        entry.isApple = entry.isApple || isApple
        // Smooth RSSI so the list doesn't jump around.
        entry.rssi = rssi == 127 ? entry.rssi : (entry.rssi * 2 + rssi) / 3
        entry.lastSeen = .now
        nearby[id] = entry
    }

    private func reconnectSaved() {
        for host in saved { connect(host.id) }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.savedKey)
        }
    }
}

extension HostConnector: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothOn = central.state == .poweredOn
        if central.state == .poweredOn {
            reconnectSaved()
            beginScanIfReady()
        } else {
            isScanning = false
            links = [:]
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let maker = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .flatMap { $0.count >= 2 ? UInt16($0[0]) | UInt16($0[1]) << 8 : nil }
        if peripherals[peripheral.identifier] == nil { peripherals[peripheral.identifier] = peripheral }
        note(peripheral, rssi: RSSI.intValue, isApple: maker == Self.appleCompanyID,
             advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        links[peripheral.identifier] = .linked
        if let index = saved.firstIndex(where: { $0.id == peripheral.identifier }),
           let name = peripheral.name, !name.isEmpty {
            saved[index].name = name
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        links[peripheral.identifier] = .failed(error?.localizedDescription ?? "Couldn't connect")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        if isSaved(peripheral.identifier) {
            // Wait for it to come back.
            links[peripheral.identifier] = .connecting
            central.connect(peripheral, options: nil)
        } else {
            links[peripheral.identifier] = nil
        }
    }
}
