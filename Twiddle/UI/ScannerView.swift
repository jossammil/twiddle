import AVFoundation
import HIDKit
import SwiftUI
import UIKit

/// Reads text off a computer's screen: one QR code, or a series of moving ones
/// made by the page in web/clip or by Plank.
struct ScannerView: View {
    /// The page that shows a computer's clipboard as codes.
    static let page = "https://jossammil.github.io/twiddle/clip/"

    var onText: (String) -> Void
    @Environment(InputHub.self) private var hub
    @Environment(\.openURL) private var openURL
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var scanner = CodeScanner()
    @State private var wasAwake = false

    var body: some View {
        // Beside the picture when the phone is on its side.
        let layout = verticalSizeClass == .compact ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 14))
        layout {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(.black)
                switch scanner.state {
                case .starting:
                    ProgressView()
                case .running:
                    CameraPreview(session: scanner.camera.session)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                        .accessibilityLabel("Camera")
                case .notAllowed:
                    problem("Twiddle isn't allowed to use the camera.", symbol: "video.slash") {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(.bordered)
                    }
                case .noCamera:
                    problem("There is no camera to use here.", symbol: "video.slash") { EmptyView() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    ProgressView(value: Double(scanner.have), total: Double(max(scanner.need, 1)))
                        .tint(Theme.accent)
                        .opacity(scanner.need > 1 ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(status)
                        .font(.callout.weight(.medium).monospacedDigit())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(scanner.warning == nil ? Theme.label : Theme.warning)
                }

                if scanner.need <= 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("On the computer, open this page and show the text there:")
                        Text(verbatim: String(Self.page.dropFirst("https://".count)))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        if hub.status.isConnected {
                            Button {
                                hub.type(Self.page + "\n")
                            } label: {
                                Label("Type the address into the computer", systemImage: "keyboard")
                            }
                            .buttonStyle(KeyButtonStyle(height: 40, font: .system(size: 14, weight: .medium, design: .rounded)))
                            Text("First click in the browser's address bar.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: verticalSizeClass == .compact ? 300 : .infinity)
        }
        .padding()
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Scan Text")
        .navigationBarTitleDisplayMode(.inline)
        .task { await scanner.start() }
        .onAppear {
            wasAwake = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            scanner.stop()
            UIApplication.shared.isIdleTimerDisabled = wasAwake
        }
        .onChange(of: scanner.text) { _, text in
            guard let text else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onText(text)
        }
    }

    private var status: String {
        if let warning = scanner.warning { return warning }
        if scanner.need > 1 { return "\(scanner.have) of \(scanner.need) codes" }
        return "Point the camera at the code"
    }

    private func problem(_ text: String, symbol: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(Theme.secondaryLabel)
            Text(text).multilineTextAlignment(.center)
            action()
        }
        .padding()
    }
}

/// Turns what the camera sees into text.
@Observable
final class CodeScanner: NSObject {
    enum State { case starting, running, notAllowed, noCamera }

    private(set) var state = State.starting
    private(set) var have = 0
    private(set) var need = 0
    private(set) var warning: String?
    /// The whole text, once it has been read.
    private(set) var text: String?

    @ObservationIgnored let camera = Camera()
    @ObservationIgnored private var reader = ClipReader()
    @ObservationIgnored private var lastCode: String?

    func start() async {
        #if targetEnvironment(simulator)
        await playTestCodes()
        #else
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            state = .notAllowed
            return
        }
        guard !Task.isCancelled else { return }
        state = await camera.start(delegate: self) ? .running : .noCamera
        #endif
    }

    func stop() { camera.stop() }

    func read(_ code: String) {
        // The camera sees each code several times.
        guard text == nil, code != lastCode else { return }
        lastCode = code
        let outcome = reader.add(code)
        have = reader.have
        need = reader.need
        switch outcome {
        case .progress:
            warning = nil
        case .finished(let whole):
            finish(whole)
        case .otherCode:
            // An ordinary code holds its text as it is. In the middle of a longer
            // text it is only something else that came into view.
            if have == 0, !code.isEmpty { finish(code) }
        case .opener:
            if have == 0 { warning = "Point the camera at the big, moving code" }
        case .needsUpdate:
            warning = "This code was made by a newer version. Update Twiddle to read it."
        case .damaged:
            warning = "The text did not come through whole. Keep scanning."
        }
    }

    private func finish(_ whole: String) {
        warning = nil
        camera.stop()
        text = whole
    }

    #if targetEnvironment(simulator)
    /// The simulator has no camera. Give it a file with one code's text per line:
    /// SIMCTL_CHILD_TWIDDLE_CODES=/path/codes.txt xcrun simctl launch booted …
    private func playTestCodes() async {
        guard let path = ProcessInfo.processInfo.environment["TWIDDLE_CODES"],
              let codes = try? String(contentsOfFile: path, encoding: .utf8) else {
            state = .noCamera
            return
        }
        state = .running
        for code in codes.split(separator: "\n") {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            read(String(code))
        }
    }
    #endif
}

extension CodeScanner: AVCaptureMetadataOutputObjectsDelegate {
    /// Called on the main queue (see `Camera`).
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        let codes = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        MainActor.assumeIsolated {
            for code in codes { read(code) }
        }
    }
}

/// The capture session. Starting and stopping it blocks, so that happens on its own queue.
nonisolated final class Camera: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "twiddle.camera")
    private var isSetUp = false

    /// False if there is no camera that can read codes.
    func start(delegate: any AVCaptureMetadataOutputObjectsDelegate & Sendable) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let ready = isSetUp || setUp(delegate: delegate)
                if ready, !session.isRunning { session.startRunning() }
                continuation.resume(returning: ready)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func setUp(delegate: any AVCaptureMetadataOutputObjectsDelegate) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Dense codes need the pixels.
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        let output = AVCaptureMetadataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.metadataObjectTypes = [.qr]
        output.setMetadataObjectsDelegate(delegate, queue: .main)
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        }
        isSetUp = true
        return true
    }
}

/// The camera picture, kept upright when the phone turns.
private struct CameraPreview: UIViewRepresentable {
    var session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Twiddle can lock the screen one way up, so follow the screen, not the phone.
            guard let connection = preview.connection else { return }
            let angle: CGFloat = switch window?.windowScene?.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: 180
            case .landscapeRight: 0
            case .portraitUpsideDown: 270
            default: 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }
}
