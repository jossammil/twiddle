import Foundation
import Testing
@testable import HIDKit

@Suite struct DescriptorTests {
    /// Walks the short items of the descriptor and checks it is well formed:
    /// item sizes fit, collections balance, report IDs are the ones we expect.
    @Test func descriptorIsWellFormed() {
        let bytes = ReportDescriptor.bytes
        var i = 0
        var depth = 0
        var reportIDs: [UInt8] = []
        while i < bytes.count {
            let prefix = bytes[i]
            let size = [0, 1, 2, 4][Int(prefix & 0x03)]
            let tag = prefix & 0xFC
            #expect(i + size < bytes.count, "item at \(i) overruns")
            if tag == 0xA0 { depth += 1 }
            if tag == 0xC0 { depth -= 1; #expect(depth >= 0) }
            if tag == 0x84 { reportIDs.append(bytes[i + 1]) }
            i += 1 + size
        }
        #expect(depth == 0)
        #expect(reportIDs == [1, 2, 3, 4])
    }

    /// Sums Report Size × Report Count for Input items per report ID.
    @Test func inputSizesMatchBuilder() {
        let bytes = ReportDescriptor.bytes
        var i = 0
        var reportSize = 0, reportCount = 0
        var current: UInt8 = 0
        var bits: [UInt8: Int] = [:]
        while i < bytes.count {
            let prefix = bytes[i]
            let size = [0, 1, 2, 4][Int(prefix & 0x03)]
            let tag = prefix & 0xFC
            var value = 0
            for k in 0..<size { value |= Int(bytes[i + 1 + k]) << (8 * k) }
            switch tag {
            case 0x74: reportSize = value
            case 0x94: reportCount = value
            case 0x84: current = UInt8(value)
            case 0x80: bits[current, default: 0] += reportSize * reportCount
            default: break
            }
            i += 1 + size
        }
        #expect(bits[1] == ReportDescriptor.Size.keyboard * 8)
        #expect(bits[2] == ReportDescriptor.Size.mouse * 8)
        #expect(bits[3] == ReportDescriptor.Size.consumer * 8)
        #expect(bits[4] == ReportDescriptor.Size.system * 8)

        let baseline = ReportBuilder.baselineReports
        for report in baseline {
            #expect(report.payload.count * 8 == bits[report.id])
        }
    }
}

@Suite struct ReportBuilderTests {
    @Test func keyComboProducesOrderedReports() {
        var b = ReportBuilder()
        let reports = b.apply(KeyCombo([.command, .shift], .digit4).events)
        #expect(reports.map(\.payload) == [
            [0x02, 0, 0, 0, 0, 0, 0, 0],
            [0x0A, 0, 0, 0, 0, 0, 0, 0],
            [0x0A, 0, 0x21, 0, 0, 0, 0, 0],
            [0x0A, 0, 0, 0, 0, 0, 0, 0],
            [0x02, 0, 0, 0, 0, 0, 0, 0],
            [0x00, 0, 0, 0, 0, 0, 0, 0],
        ])
        #expect(reports.allSatisfy { $0.id == 1 })
    }

    @Test func movesAccumulateFractions() {
        var b = ReportBuilder()
        #expect(b.apply(.move(dx: 0.4, dy: -0.4)).isEmpty)
        let r = b.apply(.move(dx: 0.7, dy: -0.7))
        #expect(r.count == 1)
        #expect(r[0].payload == [0, 1, 0, 0xFF, 0xFF, 0, 0])
    }

    @Test func largeMovesSplit() {
        var b = ReportBuilder()
        let r = b.apply(.move(dx: 40000, dy: 0))
        #expect(r.count == 2)
    }

    @Test func buttonsPersistInMoves() {
        var b = ReportBuilder()
        _ = b.apply(.button(.left, down: true))
        let r = b.apply(.move(dx: 3, dy: 0))
        #expect(r[0].payload[0] == 1)
        let up = b.apply(.button(.left, down: false))
        #expect(up[0].payload == [0, 0, 0, 0, 0, 0, 0])
    }

    @Test func consumerPressRelease() {
        var b = ReportBuilder()
        let r = b.apply(InputEvent.press(.volumeUp))
        #expect(r.map(\.payload) == [[0xE9, 0x00], [0x00, 0x00]])
        #expect(r.allSatisfy { $0.id == 3 })
    }

    @Test func rolloverDropsOldestKey() {
        var b = ReportBuilder()
        for usage in [KeyUsage.a, .b, .c, .d, .e, .f, .g] { _ = b.apply(.key(usage, down: true)) }
        #expect(b.keys == [.b, .c, .d, .e, .f, .g])
    }

    @Test func coalescerMergesSameButtons() {
        let b = ReportBuilder()
        var first = b.mouseReport(dx: 5, dy: -3, wheel: 0, pan: 0)
        let next = b.mouseReport(dx: 2, dy: 1, wheel: 1, pan: 0)
        #expect(ReportCoalescer.merge(next, into: &first))
        #expect(first == b.mouseReport(dx: 7, dy: -2, wheel: 1, pan: 0))
    }
}

@Suite struct KeyMapTests {
    @Test func typesShiftedAndPlain() {
        let (events, skipped) = KeyMap.events(typing: "Hi!")
        #expect(skipped == 0)
        var b = ReportBuilder()
        let keyDowns = b.apply(events).filter { $0.payload[2] != 0 }.map { ($0.payload[0], $0.payload[2]) }
        #expect(keyDowns.map(\.0) == [0x02, 0x00, 0x02])
        #expect(keyDowns.map(\.1) == [0x0B, 0x0C, 0x1E])
    }

    @Test func foldsSmartQuotesAndSkipsEmoji() {
        let (events, skipped) = KeyMap.events(typing: "it’s 😀")
        #expect(skipped == 1)
        #expect(events.count == KeyMap.events(typing: "it's ").events.count)
    }

    @Test func windowsLineBreaksAreOneReturn() {
        let (events, skipped) = KeyMap.events(typing: "a\r\nb\n")
        #expect(skipped == 0)
        #expect(events == KeyMap.events(typing: "a\nb\n").events)
    }

    @Test func keysymsCoverBasics() {
        #expect(KeyMap.keysym(for: .a) == 0x61)
        #expect(KeyMap.keysym(for: .returnKey) == 0xFF0D)
        #expect(KeyMap.keysym(for: .f12) == 0xFFC9)
        #expect(KeyMap.keysym(for: .leftGUI) == 0xFFE7)
    }

    @Test func labels() {
        #expect(KeyMap.label(for: .f5) == "F5")
        #expect(KeyMap.label(for: .q) == "Q")
        #expect(KeyMap.label(for: .slash) == "/")
    }
}

@Suite struct GestureTests {
    func mapper() -> GestureMapper {
        var s = GestureSettings()
        s.acceleration = false
        s.pointerSpeed = 1
        return GestureMapper(settings: s)
    }

    @Test func oneFingerMoves() {
        var g = mapper()
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0)], time: 0)
        let e = g.update(touches: [TouchPoint(id: 1, x: 10, y: 5)], time: 0.016)
        #expect(e == [.move(dx: 10, dy: 5)])
    }

    @Test func tapClicks() {
        var g = mapper()
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0)], time: 0)
        let e = g.update(touches: [], time: 0.1)
        #expect(e == InputEvent.click(.left))
    }

    /// Pinch with one finger held still, the way most people pinch on a phone lying flat.
    @Test func anchoredPinchZooms() {
        var g = mapper()
        var events: [InputEvent] = []
        events += g.update(touches: [TouchPoint(id: 1, x: 100, y: 200), TouchPoint(id: 2, x: 140, y: 200)], time: 0)
        for i in 1...20 {
            let x = 140 + Double(i) * 5
            events += g.update(touches: [TouchPoint(id: 1, x: 100, y: 200), TouchPoint(id: 2, x: x, y: 200 - Double(i))],
                               time: Double(i) * 0.016)
        }
        let zoomIn = SystemAction.zoomIn.combo(for: .mac)!.events
        #expect(Array(events.prefix(zoomIn.count)) == zoomIn)
        #expect(!events.contains { if case .scroll = $0 { true } else { false } })
    }

    @Test func parallelTwoFingersScroll() {
        var g = mapper()
        var events: [InputEvent] = []
        events += g.update(touches: [TouchPoint(id: 1, x: 100, y: 300), TouchPoint(id: 2, x: 150, y: 300)], time: 0)
        for i in 1...10 {
            let y = 300 - Double(i) * 6
            events += g.update(touches: [TouchPoint(id: 1, x: 100, y: y), TouchPoint(id: 2, x: 151, y: y)],
                               time: Double(i) * 0.016)
        }
        #expect(events.contains { if case .scroll = $0 { true } else { false } })
        #expect(!events.contains { if case .key = $0 { true } else { false } })
    }

    /// Uneven touch sample spacing at a steady speed shouldn't make the pointer surge.
    @Test func accelerationIsSmoothed() {
        var s = GestureSettings()
        s.pointerSpeed = 1
        var g = GestureMapper(settings: s)
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0)], time: 0)
        var gains: [Double] = []
        var x = 0.0, t = 0.0
        for i in 0..<60 {
            let step = i % 2 == 0 ? 2.0 : 6.0 // jittery samples, steady 250 pt/s on average
            x += step
            t += 0.016
            if case let .move(dx, _) = g.update(touches: [TouchPoint(id: 1, x: x, y: 0)], time: t).first {
                gains.append(dx / step)
            }
        }
        let tail = gains.suffix(20)
        #expect(tail.max()! - tail.min()! < 0.25)
    }

    @Test func twoFingerTapRightClicks() {
        var g = mapper()
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0)], time: 0)
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0), TouchPoint(id: 2, x: 30, y: 0)], time: 0.01)
        let e = g.update(touches: [], time: 0.12)
        #expect(e == InputEvent.click(.right))
    }

    @Test func tapThenDragHoldsButton() {
        var g = mapper()
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 0)], time: 0)
        _ = g.update(touches: [], time: 0.1)
        let down = g.update(touches: [TouchPoint(id: 2, x: 0, y: 0)], time: 0.2)
        #expect(down == [.button(.left, down: true)])
        _ = g.update(touches: [TouchPoint(id: 2, x: 40, y: 0)], time: 0.3)
        let up = g.update(touches: [], time: 0.6)
        #expect(up == [.button(.left, down: false)])
    }

    @Test func twoFingerScrollNaturalOnMac() {
        var g = mapper()
        let a0 = TouchPoint(id: 1, x: 0, y: 100), b0 = TouchPoint(id: 2, x: 40, y: 100)
        _ = g.update(touches: [a0], time: 0)
        _ = g.update(touches: [a0, b0], time: 0.01)
        _ = g.update(touches: [TouchPoint(id: 1, x: 0, y: 90), TouchPoint(id: 2, x: 40, y: 90)], time: 0.02)
        let e = g.update(touches: [TouchPoint(id: 1, x: 0, y: 80), TouchPoint(id: 2, x: 40, y: 80)], time: 0.03)
        guard case let .scroll(_, dy) = e.first else {
            Issue.record("expected scroll, got \(e)")
            return
        }
        #expect(dy > 0) // fingers up → wheel up on a natural-scrolling Mac
    }

    @Test func threeFingerSwipeUpIsMissionControl() {
        var g = mapper()
        let t = { (y: Double) in [TouchPoint(id: 1, x: 0, y: y), TouchPoint(id: 2, x: 30, y: y), TouchPoint(id: 3, x: 60, y: y)] }
        _ = g.update(touches: t(200), time: 0)
        _ = g.update(touches: t(180), time: 0.02)
        let e = g.update(touches: t(100), time: 0.05)
        #expect(e == SystemAction.missionControl.combo(for: .mac)!.events)
        #expect(g.update(touches: t(20), time: 0.08).isEmpty) // fires once
    }
}

@Suite struct MacroTests {
    @Test func roundTripsJSON() throws {
        let page = MacroPage(name: "Test", macros: [
            Macro(title: "Shot", icon: "camera", steps: [.combo(KeyCombo([.command, .shift], .digit4)), .delay(milliseconds: 100), .text("hi"), .consumer(.mute)]),
        ])
        let data = try JSONEncoder().encode(page)
        let decoded = try JSONDecoder().decode(MacroPage.self, from: data)
        #expect(decoded == page)
    }

    @Test func expandsWaits() {
        let items = MacroPlan.expand([.combo(KeyCombo(.command, .c)), .delay(milliseconds: 50), .system(.paste)], platform: .windows)
        #expect(items.count == 3)
        #expect(items[1] == .wait(milliseconds: 50))
        #expect(items[2] == .events(KeyCombo(.control, .v).events))
    }
}

@Suite struct GestureBindingTests {
    func mapper(_ change: (inout GestureSettings) -> Void = { _ in }) -> GestureMapper {
        var s = GestureSettings()
        s.acceleration = false
        s.pointerSpeed = 1
        change(&s)
        var g = GestureMapper(settings: s)
        g.surfaceSize = (300, 400)
        return g
    }

    func fingers(_ n: Int, x: Double = 100, y: Double) -> [TouchPoint] {
        (0..<n).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 30, y: y) }
    }

    @Test func rightEdgeScrollsWithOneFinger() {
        var g = mapper { $0.edgeScroll = .right }
        _ = g.update(touches: [TouchPoint(id: 1, x: 290, y: 200)], time: 0)
        #expect(g.isEdgeScrolling)
        let e = g.update(touches: [TouchPoint(id: 1, x: 291, y: 180)], time: 0.016)
        guard case let .scroll(dx, dy) = e.first else {
            Issue.record("expected scroll, got \(e)")
            return
        }
        #expect(dx == 0)
        #expect(dy > 0)
    }

    @Test func edgeTapStillClicks() {
        var g = mapper { $0.edgeScroll = .both }
        _ = g.update(touches: [TouchPoint(id: 1, x: 5, y: 200)], time: 0)
        #expect(g.update(touches: [], time: 0.1) == InputEvent.click(.left))
    }

    @Test func middleOfPadStillMovesWithEdgesOn() {
        var g = mapper { $0.edgeScroll = .both }
        _ = g.update(touches: [TouchPoint(id: 1, x: 150, y: 200)], time: 0)
        #expect(g.update(touches: [TouchPoint(id: 1, x: 160, y: 200)], time: 0.016) == [.move(dx: 10, dy: 0)])
    }

    @Test func bottomEdgeScrollsSideways() {
        var g = mapper { $0.bottomEdgeHorizontal = true }
        _ = g.update(touches: [TouchPoint(id: 1, x: 150, y: 390)], time: 0)
        let e = g.update(touches: [TouchPoint(id: 1, x: 170, y: 391)], time: 0.016)
        guard case let .scroll(dx, dy) = e.first else {
            Issue.record("expected scroll, got \(e)")
            return
        }
        #expect(dy == 0)
        #expect(dx != 0)
    }

    @Test func fourFingerSwipeUsesItsOwnBinding() {
        var g = mapper { $0.bindings[.fourSwipeUp] = .system(.lockScreen) }
        _ = g.update(touches: fingers(4, y: 300), time: 0)
        _ = g.update(touches: fingers(4, y: 280), time: 0.02)
        let e = g.update(touches: fingers(4, y: 200), time: 0.05)
        #expect(e == SystemAction.lockScreen.combo(for: .mac)!.events)
    }

    @Test func macroBindingIsHandedToTheApp() {
        let id = UUID()
        var g = mapper { $0.bindings[.threeTap] = .macro(id) }
        _ = g.update(touches: fingers(3, y: 200), time: 0)
        #expect(g.update(touches: [], time: 0.1).isEmpty)
        #expect(g.takePending() == [.macro(id)])
        #expect(g.takePending().isEmpty)
    }

    @Test func noneDisablesAGesture() {
        var g = mapper { $0.bindings[.threeSwipeUp] = GestureAction.none }
        _ = g.update(touches: fingers(3, y: 300), time: 0)
        _ = g.update(touches: fingers(3, y: 280), time: 0.02)
        #expect(g.update(touches: fingers(3, y: 200), time: 0.05).isEmpty)
    }

    @Test func pinchUsesBinding() {
        var g = mapper { $0.bindings[.pinchOut] = .media(.volumeUp) }
        var events: [InputEvent] = []
        events += g.update(touches: [TouchPoint(id: 1, x: 100, y: 200), TouchPoint(id: 2, x: 140, y: 200)], time: 0)
        for i in 1...20 {
            events += g.update(touches: [TouchPoint(id: 1, x: 100, y: 200), TouchPoint(id: 2, x: 140 + Double(i) * 5, y: 200)],
                               time: Double(i) * 0.016)
        }
        #expect(events.prefix(2) == InputEvent.press(.volumeUp)[...])
    }
}

@Suite struct PlatformTests {
    @Test func androidHomeAndBackAreConsumerKeys() {
        for platform in [HostPlatform.quest, .androidTV] {
            #expect(SystemAction.home.steps(for: platform) == [.consumer(.acHome)])
            #expect(SystemAction.back.steps(for: platform) == [.consumer(.acBack)])
            #expect(SystemAction.copy.steps(for: platform) == [.combo(KeyCombo(.control, .c))])
        }
    }

    @Test func unsupportedActionsAreNil() {
        #expect(SystemAction.nextSpace.steps(for: .quest) == nil)
        #expect(SystemAction.home.steps(for: .mac) == nil)
        #expect(SystemAction.quitApp.isAvailable(on: .androidTV) == false)
        #expect(SystemAction.back.steps(for: .mac) == [.combo(KeyCombo(.command, .leftBracket))])
    }

    @Test func everyActionHasStepsSomewhere() {
        for action in SystemAction.allCases {
            #expect(HostPlatform.allCases.contains { action.isAvailable(on: $0) }, "\(action)")
        }
    }

    @Test func androidScrollsLikeWindows() {
        #expect(!HostPlatform.quest.defaultNaturalScroll)
        #expect(HostPlatform.quest.primary == .control)
    }
}

@Suite struct MacroStepTests {
    @Test func heldButtonIsReleasedAtTheEnd() {
        let items = MacroPlan.expand([.buttonDown(.left), .scroll(dx: 0, dy: 3)], platform: .quest)
        #expect(items.last == .events([.button(.left, down: false)]))
    }

    @Test func releasedButtonIsNotReleasedTwice() {
        let items = MacroPlan.expand([.buttonDown(.left), .buttonUp(.left)], platform: .quest)
        #expect(items == [.events([.button(.left, down: true)]), .events([.button(.left, down: false)])])
    }

    @Test func repeatExpands() {
        let items = MacroPlan.expand([.repeatSteps(count: 3, steps: [.scroll(dx: 0, dy: -1)])], platform: .mac)
        #expect(items.count == 3)
    }

    @Test func systemStepUsesConsumerKeyOnAndroid() {
        #expect(MacroPlan.immediateEvents([.system(.back)], platform: .quest) == InputEvent.press(.acBack))
    }

    @Test func newStepsRoundTripJSON() throws {
        let steps: [MacroStep] = [.keyDown(.leftShift), .move(dx: 5, dy: -5), .repeatSteps(count: 2, steps: [.click(.left)])]
        let decoded = try JSONDecoder().decode([MacroStep].self, from: JSONEncoder().encode(steps))
        #expect(decoded == steps)
    }
}
