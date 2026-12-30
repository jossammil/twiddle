import Foundation
import Observation

/// Texts that came to the phone: the last 20, in memory only. They are never
/// written to disk, and go away when Twiddle quits.
@Observable
final class Clips {
    struct Clip: Identifiable, Equatable {
        enum Source { case scanned, pasted }

        let id = UUID()
        var text: String
        var source: Source
        var date = Date.now
    }

    static let limit = 20
    private(set) var all: [Clip] = []

    /// Newest first. A text that is already there moves to the top.
    func add(_ text: String, from source: Clip.Source) {
        guard !text.isEmpty else { return }
        all.removeAll { $0.text == text }
        all.insert(Clip(text: text, source: source), at: 0)
        if all.count > Self.limit { all.removeLast(all.count - Self.limit) }
    }

    func remove(_ clip: Clip) { all.removeAll { $0.id == clip.id } }
    func clear() { all = [] }
}
