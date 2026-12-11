/// One HID input report: report ID plus payload (the ID is not part of `payload`).
public struct HIDReport: Equatable, Sendable {
    public var id: UInt8
    public var payload: [UInt8]

    public init(id: UInt8, payload: [UInt8]) {
        self.id = id
        self.payload = payload
    }
}

/// Turns `InputEvent`s into input reports that match `ReportDescriptor`,
/// keeping the pressed-key and button state between events.
public struct ReportBuilder: Sendable {
    public private(set) var modifiers: Modifiers = []
    /// Non-modifier keys currently down, in press order (at most 6).
    public private(set) var keys: [KeyUsage] = []
    public private(set) var buttons: UInt8 = 0
    public private(set) var consumer: ConsumerUsage?
    public private(set) var systemBits: UInt8 = 0

    private var moveRemainder = (x: 0.0, y: 0.0)
    private var scrollRemainder = (x: 0.0, y: 0.0)

    public static let maxKeys = 6

    public init() {}

    public mutating func apply(_ event: InputEvent) -> [HIDReport] {
        switch event {
        case let .key(usage, down):
            if let bit = usage.modifierBit {
                let before = modifiers
                if down { modifiers.insert(bit) } else { modifiers.remove(bit) }
                return before == modifiers ? [] : [keyboardReport]
            }
            if down {
                guard !keys.contains(usage) else { return [] }
                if keys.count == Self.maxKeys { keys.removeFirst() }
                keys.append(usage)
            } else {
                guard let index = keys.firstIndex(of: usage) else { return [] }
                keys.remove(at: index)
            }
            return [keyboardReport]

        case let .button(button, down):
            let before = buttons
            if down { buttons |= button.bit } else { buttons &= ~button.bit }
            return before == buttons ? [] : [mouseReport(dx: 0, dy: 0, wheel: 0, pan: 0)]

        case let .move(dx, dy):
            let x = dx + moveRemainder.x
            let y = dy + moveRemainder.y
            var ix = Int(x.rounded(.towardZero))
            var iy = Int(y.rounded(.towardZero))
            moveRemainder = (x - Double(ix), y - Double(iy))
            var reports: [HIDReport] = []
            while ix != 0 || iy != 0 {
                let sx = ix.clamped(to: -32767...32767)
                let sy = iy.clamped(to: -32767...32767)
                reports.append(mouseReport(dx: sx, dy: sy, wheel: 0, pan: 0))
                ix -= sx
                iy -= sy
            }
            return reports

        case let .scroll(dx, dy):
            let x = dx + scrollRemainder.x
            let y = dy + scrollRemainder.y
            var ix = Int(x.rounded(.towardZero))
            var iy = Int(y.rounded(.towardZero))
            scrollRemainder = (x - Double(ix), y - Double(iy))
            var reports: [HIDReport] = []
            while ix != 0 || iy != 0 {
                let sx = ix.clamped(to: -127...127)
                let sy = iy.clamped(to: -127...127)
                reports.append(mouseReport(dx: 0, dy: 0, wheel: sy, pan: sx))
                ix -= sx
                iy -= sy
            }
            return reports

        case let .consumer(usage, down):
            if down {
                consumer = usage
            } else if consumer == usage {
                consumer = nil
            } else {
                return []
            }
            return [consumerReport]

        case let .system(control, down):
            let before = systemBits
            if down { systemBits |= control.bit } else { systemBits &= ~control.bit }
            return before == systemBits ? [] : [systemReport]

        case .releaseAll:
            modifiers = []
            keys = []
            buttons = 0
            consumer = nil
            systemBits = 0
            moveRemainder = (0, 0)
            scrollRemainder = (0, 0)
            return [keyboardReport, mouseReport(dx: 0, dy: 0, wheel: 0, pan: 0), consumerReport, systemReport]
        }
    }

    public mutating func apply(_ events: [InputEvent]) -> [HIDReport] {
        events.flatMap { apply($0) }
    }

    // MARK: Reports

    public var keyboardReport: HIDReport {
        var payload: [UInt8] = [modifiers.rawValue, 0]
        payload += keys.map(\.rawValue)
        payload += Array(repeating: 0, count: Self.maxKeys - keys.count)
        return HIDReport(id: ReportDescriptor.ReportID.keyboard, payload: payload)
    }

    public var consumerReport: HIDReport {
        let raw = consumer?.rawValue ?? 0
        return HIDReport(id: ReportDescriptor.ReportID.consumer, payload: [UInt8(raw & 0xFF), UInt8(raw >> 8)])
    }

    public var systemReport: HIDReport {
        HIDReport(id: ReportDescriptor.ReportID.system, payload: [systemBits])
    }

    public func mouseReport(dx: Int, dy: Int, wheel: Int, pan: Int) -> HIDReport {
        let x = UInt16(bitPattern: Int16(dx))
        let y = UInt16(bitPattern: Int16(dy))
        return HIDReport(id: ReportDescriptor.ReportID.mouse, payload: [
            buttons,
            UInt8(x & 0xFF), UInt8(x >> 8),
            UInt8(y & 0xFF), UInt8(y >> 8),
            UInt8(bitPattern: Int8(wheel)),
            UInt8(bitPattern: Int8(pan)),
        ])
    }

    /// Empty (all-released) reports, sent when a host first subscribes.
    public static var baselineReports: [HIDReport] {
        var builder = ReportBuilder()
        return builder.apply(.releaseAll)
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

/// Merges queued mouse-motion reports so a congested link sends fewer, larger moves.
public enum ReportCoalescer {
    /// Returns true if `next` was folded into `last`.
    public static func merge(_ next: HIDReport, into last: inout HIDReport) -> Bool {
        guard next.id == ReportDescriptor.ReportID.mouse, last.id == next.id,
              next.payload.count == ReportDescriptor.Size.mouse,
              last.payload.count == ReportDescriptor.Size.mouse,
              next.payload[0] == last.payload[0] else { return false }
        func i16(_ p: [UInt8], _ i: Int) -> Int { Int(Int16(bitPattern: UInt16(p[i]) | UInt16(p[i + 1]) << 8)) }
        func i8(_ p: [UInt8], _ i: Int) -> Int { Int(Int8(bitPattern: p[i])) }
        let x = i16(last.payload, 1) + i16(next.payload, 1)
        let y = i16(last.payload, 3) + i16(next.payload, 3)
        let w = i8(last.payload, 5) + i8(next.payload, 5)
        let p = i8(last.payload, 6) + i8(next.payload, 6)
        guard (-32767...32767).contains(x), (-32767...32767).contains(y),
              (-127...127).contains(w), (-127...127).contains(p) else { return false }
        let ux = UInt16(bitPattern: Int16(x)), uy = UInt16(bitPattern: Int16(y))
        last.payload = [
            last.payload[0],
            UInt8(ux & 0xFF), UInt8(ux >> 8),
            UInt8(uy & 0xFF), UInt8(uy >> 8),
            UInt8(bitPattern: Int8(w)), UInt8(bitPattern: Int8(p)),
        ]
        return true
    }
}
