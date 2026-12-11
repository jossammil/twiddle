import HIDKit
import Observation

/// Stand-in used in the iOS Simulator (which has no Bluetooth): it records
/// events so the interface can be tried and screenshotted.
@Observable
final class SimulatedTransport: InputTransport {
    let kind = TransportKind.bluetooth
    private(set) var status: TransportStatus = .off
    private(set) var log: [String] = []
    private(set) var eventCount = 0
    @ObservationIgnored private var builder = ReportBuilder()

    func start() { status = .connected("Simulator (log only)") }
    func stop() { status = .off }

    func send(_ events: [InputEvent]) {
        eventCount += events.count
        let reports = builder.apply(events)
        for report in reports where report.id != ReportDescriptor.ReportID.mouse || report.payload[0] != 0 || report.payload[5] != 0 {
            log.append("#\(report.id) " + report.payload.map { String(format: "%02X", $0) }.joined(separator: " "))
        }
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
