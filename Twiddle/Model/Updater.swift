import Foundation
import Observation
import UIKit

/// What CI publishes next to each build as `build.json`.
struct BuildInfo: Codable, Equatable {
    struct Change: Codable, Equatable, Identifiable {
        var commit: String
        var date: String
        var summary: String
        var id: String { commit }
    }

    var channel: String
    var version: String
    var build: Int
    var commit: String
    var date: String
    var ipaURL: URL
    var changes: [Change]
}

enum UpdateChannel: String, CaseIterable, Identifiable {
    case nightly, stable
    var id: String { rawValue }

    var title: String {
        switch self {
        case .nightly: "Nightly (every change)"
        case .stable: "Releases only"
        }
    }

    var buildInfoURL: URL {
        switch self {
        case .nightly: URL(string: "https://github.com/jossammil/twiddle/releases/download/nightly/build.json")!
        case .stable: URL(string: "https://github.com/jossammil/twiddle/releases/latest/download/build.json")!
        }
    }
}

/// Checks GitHub for a newer build and hands the download to whatever installed the app.
///
/// iOS doesn't let an app replace itself, so installing is done by LiveContainer,
/// SideStore or AltStore; this finds the build and opens the right one.
@Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate
        case available(BuildInfo)
        case failed(String)
    }

    /// Where the app could be installed from.
    enum Installer: String, Identifiable {
        case liveContainer, sideStore, altStore
        var id: String { rawValue }
        var name: String {
            switch self {
            case .liveContainer: "LiveContainer"
            case .sideStore: "SideStore"
            case .altStore: "AltStore"
            }
        }
    }

    private(set) var state = State.idle
    private(set) var lastChecked: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastChecked = defaults.object(forKey: "updateLastChecked") as? Date
    }

    // MARK: This build

    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    static var currentCommit: String { Bundle.main.infoDictionary?["TwiddleCommit"] as? String ?? "dev" }
    static var isDevBuild: Bool { currentCommit == "dev" || currentCommit.isEmpty }

    /// The channel this copy was built for, so a nightly build follows nightlies.
    static var builtChannel: UpdateChannel? {
        UpdateChannel(rawValue: Bundle.main.infoDictionary?["TwiddleChannel"] as? String ?? "")
    }

    static var currentDescription: String {
        if isDevBuild { return "Development build" }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let short = String(currentCommit.prefix(7))
        return version == "0.0.0" ? "Nightly build \(currentBuild) · \(short)" : "\(version) (build \(currentBuild))"
    }

    /// Running inside LiveContainer? It sets this for the apps it runs.
    static var isInLiveContainer: Bool { getenv("LC_HOME_PATH") != nil }

    /// LiveContainer's own URL scheme ("livecontainer", or "livecontainer2" for a second copy).
    static var liveContainerScheme: String {
        let selector = NSSelectorFromString("lcAppUrlScheme")
        if UserDefaults.responds(to: selector),
           let scheme = (UserDefaults.self as AnyObject).perform(selector)?.takeUnretainedValue() as? String,
           !scheme.isEmpty {
            return scheme
        }
        return "livecontainer"
    }

    /// Installers that can take the update, best first.
    var installers: [Installer] {
        // Inside LiveContainer a store would install a second, separate copy.
        if Self.isInLiveContainer { return [.liveContainer] }
        var list: [Installer] = []
        if UIApplication.shared.canOpenURL(URL(string: "sidestore://")!) { list.append(.sideStore) }
        if UIApplication.shared.canOpenURL(URL(string: "altstore://")!) { list.append(.altStore) }
        return list
    }

    // MARK: Checking

    /// Checks if it's been a while (or `force`).
    func check(channel: UpdateChannel, force: Bool = false) {
        if !force, let lastChecked, Date.now.timeIntervalSince(lastChecked) < 6 * 3600 {
            if case .available = state { return }
            if state != .idle { return }
        }
        task?.cancel()
        state = .checking
        task = Task { [weak self] in
            let result = await Self.fetch(channel.buildInfoURL)
            guard let self, !Task.isCancelled else { return }
            self.lastChecked = .now
            self.defaults.set(Date.now, forKey: "updateLastChecked")
            switch result {
            case let .success(info):
                self.state = Self.isNewer(info) ? .available(info) : .upToDate
            case let .failure(message):
                self.state = .failed(message)
            }
        }
    }

    private enum FetchResult { case success(BuildInfo), failure(String) }

    private static func fetch(_ url: URL) async -> FetchResult {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Twiddle", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                return .failure("No build published on this channel yet")
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failure("GitHub answered \(http.statusCode)")
            }
            return .success(try JSONDecoder().decode(BuildInfo.self, from: data))
        } catch is DecodingError {
            return .failure("Couldn't read the build information")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func isNewer(_ info: BuildInfo) -> Bool {
        if info.commit == currentCommit { return false }
        return isDevBuild || info.build > currentBuild
    }

    /// Changes in `info` that this build doesn't have yet.
    static func newChanges(in info: BuildInfo) -> [BuildInfo.Change] {
        guard let index = info.changes.firstIndex(where: { $0.commit == currentCommit }) else {
            return info.changes
        }
        return Array(info.changes[..<index])
    }

    // MARK: Installing

    /// Opens `installer` with the new build.
    func install(_ info: BuildInfo, with installer: Installer) async {
        let encoded = info.ipaURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        switch installer {
        case .liveContainer:
            // LiveContainer can only install from its own app list, so copy the
            // link and switch back to it.
            UIPasteboard.general.url = info.ipaURL
            let url = URL(string: "\(Self.liveContainerScheme)://livecontainer-launch?bundle-name=ui")!
            _ = await UIApplication.shared.open(url)
        case .sideStore:
            _ = await UIApplication.shared.open(URL(string: "sidestore://install?url=\(encoded)")!)
        case .altStore:
            _ = await UIApplication.shared.open(URL(string: "altstore://install?url=\(encoded)")!)
        }
    }

    func download(_ info: BuildInfo) {
        UIApplication.shared.open(info.ipaURL)
    }
}
