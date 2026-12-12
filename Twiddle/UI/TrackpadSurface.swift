import HIDKit
import SwiftUI
import UIKit

/// The multitouch trackpad area.
struct TrackpadSurface: View {
    @Environment(InputHub.self) private var hub
    @Environment(Library.self) private var library
    @State private var fingers = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.surfaceEdge, lineWidth: 1)
                )
            EdgeZones(settings: hub.settings)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .allowsHitTesting(false)
            TouchSurfaceRepresentable(hub: hub, settings: hub.settings.gestureSettings, onFingers: { count in
                fingers = count
            }, onPending: run)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if fingers == 0 {
                VStack(spacing: 6) {
                    Image(systemName: "hand.point.up.left")
                        .font(.system(size: 26, weight: .light))
                    Text("Tap to click · two fingers to scroll · three to swipe")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Theme.secondaryLabel.opacity(0.6))
                .padding(.horizontal, 30)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if hub.settings.showLinkStats && hub.settings.transport == .bluetooth && hub.simulated == nil {
                Text(hub.bluetooth.stats.summary)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(10)
                    .allowsHitTesting(false)
            } else if hub.settings.transport == .bluetooth, let sim = hub.simulated, let last = sim.log.last {
                Text("\(sim.eventCount) events · last report \(last)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: fingers == 0)
        .accessibilityLabel("Trackpad")
    }

    /// Gesture actions the mapper can't send by itself.
    private func run(_ actions: [GestureAction]) {
        for action in actions {
            switch action {
            case let .macro(id):
                if let macro = library.pages.lazy.flatMap(\.macros).first(where: { $0.id == id }) {
                    hub.run(macro.steps)
                } else {
                    hub.notice("That gesture's macro was deleted")
                }
            case .switchDevice:
                hub.switchToNextDevice()
            default:
                break
            }
        }
    }
}

/// Faint stripes where one finger scrolls.
private struct EdgeZones: View {
    let settings: AppSettings

    var body: some View {
        let width = CGFloat(settings.edgeWidth)
        let fill = Theme.accent.opacity(0.07)
        ZStack {
            if settings.edgeScroll == .left || settings.edgeScroll == .both {
                HStack { Rectangle().fill(fill).frame(width: width); Spacer(minLength: 0) }
            }
            if settings.edgeScroll == .right || settings.edgeScroll == .both {
                HStack { Spacer(minLength: 0); Rectangle().fill(fill).frame(width: width) }
            }
            if settings.bottomEdgeHorizontal {
                VStack { Spacer(minLength: 0); Rectangle().fill(fill).frame(height: width) }
            }
        }
    }
}

private struct TouchSurfaceRepresentable: UIViewRepresentable {
    let hub: InputHub
    let settings: GestureSettings
    let onFingers: (Int) -> Void
    let onPending: ([GestureAction]) -> Void

    func makeUIView(context: Context) -> TouchSurfaceView {
        let view = TouchSurfaceView()
        view.hub = hub
        view.mapper = GestureMapper(settings: settings)
        view.onFingers = onFingers
        view.onPending = onPending
        return view
    }

    func updateUIView(_ view: TouchSurfaceView, context: Context) {
        view.hub = hub
        view.mapper.settings = settings
        view.onFingers = onFingers
        view.onPending = onPending
    }

    static func dismantleUIView(_ view: TouchSurfaceView, coordinator: ()) {
        view.shutdown()
    }
}

final class TouchSurfaceView: UIView {
    var hub: InputHub?
    var mapper = GestureMapper()
    var onFingers: ((Int) -> Void)?
    var onPending: (([GestureAction]) -> Void)?
    private var wasEdgeScrolling = false

    private var ids: [ObjectIdentifier: Int] = [:]
    private var nextID = 0
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        mapper.surfaceSize = (Double(bounds.width), Double(bounds.height))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { handle(event) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { handle(event) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { handle(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { handle(event) }

    private func handle(_ event: UIEvent?) {
        let all = event?.allTouches?.filter { $0.view === self } ?? []
        var points: [TouchPoint] = []
        var live = Set<ObjectIdentifier>()
        for touch in all where touch.phase != .ended && touch.phase != .cancelled {
            let key = ObjectIdentifier(touch)
            live.insert(key)
            let id = ids[key] ?? {
                nextID += 1
                ids[key] = nextID
                return nextID
            }()
            let p = touch.location(in: self)
            points.append(TouchPoint(id: id, x: p.x, y: p.y))
        }
        ids = ids.filter { live.contains($0.key) }

        let time = event?.timestamp ?? CACurrentMediaTime()
        let events = mapper.update(touches: points, time: time)
        if events.contains(where: { if case .button(_, true) = $0 { true } else { false } }) {
            hub?.haptic(0.6)
        }
        hub?.send(events)
        let pending = mapper.takePending()
        if !pending.isEmpty {
            hub?.haptic(0.6)
            onPending?(pending)
        }
        if mapper.isEdgeScrolling && !wasEdgeScrolling { hub?.haptic(0.3) }
        wasEdgeScrolling = mapper.isEdgeScrolling
        onFingers?(points.count)
        if points.isEmpty && mapper.hasInertia { startInertia() } else if !points.isEmpty { stopInertia() }
    }

    private func startInertia() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopInertia() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        hub?.send(mapper.tick(time: link.timestamp))
        if !mapper.hasInertia { stopInertia() }
    }

    func shutdown() {
        stopInertia()
        hub?.send(mapper.cancel())
    }
}
