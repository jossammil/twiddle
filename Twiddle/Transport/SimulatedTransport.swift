import Foundation
import HIDKit
import Observation

/// Stand-in used in the iOS Simulator (which has no Bluetooth): it records
/// events so the interface can be tried and screenshotted, and pretends two
/// devices are connected so switching can be tried too.
@Observable
final class SimulatedTransport: MultiHostTransport {
    let kind = TransportKind.bluetooth
    private(set) var status: TransportStatus = .off
    private(set) var log: [String] = []
    private(set) var eventCount = 0
    private(set) var hosts: [ConnectedHost] = []
    private(set) var activeHostID: String?
    @ObservationIgnored var onActiveHostChanged: ((String?) -> Void)?
    @ObservationIgnored private var builder = ReportBuilder()

    func start() {
        status = .connected("Simulator (log only)")
        guard hosts.isEmpty else { return }
        hosts = [ConnectedHost(id: "sim:computer", since: .now), ConnectedHost(id: "sim:dongle", since: .now)]
        activate("sim:computer")
    }

    func stop() {
        status = .off
        hosts = []
        activeHostID = nil
        onActiveHostChanged?(nil)
    }

    func activate(_ id: String) {
        guard id != activeHostID, hosts.contains(where: { $0.id == id }) else { return }
        send([.releaseAll])
        builder = ReportBuilder()
        activeHostID = id
        log.append("→ \(id)")
        onActiveHostChanged?(id)
    }

    func send(_ events: [InputEvent]) {
        eventCount += events.count
        let reports = builder.apply(events)
        for report in reports where report.id != ReportDescriptor.ReportID.mouse || report.payload[0] != 0 || report.payload[5] != 0 {
            log.append("#\(report.id) " + report.payload.map { String(format: "%02X", $0) }.joined(separator: " "))
        }
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
