import Compression
import Foundation

/// Text sent from a computer's screen as QR codes.
///
/// The web page in web/clip (and Plank) makes the codes; web/clip/PROTOCOL.md
/// describes them, and web/clip/src/clipcode.js is the other side of this file.
/// Every code is a link whose part after the # holds one frame, so that phones
/// without Twiddle can open the page and read the text there:
///
///     https://…/clip/#TC1<letters>Z
///
/// The letters hold bytes, two in three letters of a 41-letter alphabet:
///
///     [0] flags: 1 = compressed (raw deflate); others: made by a newer version
///     [1…3] length of the whole payload   [4…7] CRC-32 of the text, UTF-8
///     [8…10] frame number   [11…] one block, or several combined with XOR
///
/// All numbers have their most significant byte first.
public enum ClipCode {
    public static let mark = "TC1"
    /// The small code beside the moving ones: it only opens the page on other phones.
    static let opener = "/#SCAN"
    static let end: UInt8 = UInt8(ascii: "Z")
    static let headerSize = 11
    static let deflated: UInt8 = 1
    static let maxBlocks = 4096
    /// The most text that is unpacked, so a hostile code can't fill the memory.
    static let maxText = 32 * 1024 * 1024

    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ$*+-/".utf8)
    private static let values: [UInt8: Int] = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) })

    struct Frame: Equatable {
        var flags: UInt8
        var total: Int
        var crc: UInt32
        var number: Int
        var data: [UInt8]

        var blockCount: Int { (total + data.count - 1) / data.count }
    }

    enum Problem: Error, Equatable {
        case opener
        /// Some other QR code.
        case foreign
        /// From a later version of the format.
        case newer
        case damaged
    }

    static func bytes(from letters: ArraySlice<UInt8>) -> [UInt8]? {
        guard letters.count % 3 != 1 else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(letters.count / 3 * 2 + 1)
        var index = letters.startIndex
        while index < letters.endIndex {
            let next = min(index + 3, letters.endIndex)
            var value = 0
            for letter in letters[index..<next] {
                guard let digit = values[letter] else { return nil }
                value = value * 41 + digit
            }
            if next - index == 3 {
                guard value <= 0xFFFF else { return nil }
                result.append(UInt8(value >> 8))
            } else {
                guard value <= 0xFF else { return nil }
            }
            result.append(UInt8(value & 0xFF))
            index = next
        }
        return result
    }

    static func frame(_ scanned: String) throws(Problem) -> Frame {
        if scanned.hasSuffix(opener) { throw .opener }
        let all = Array(scanned.utf8)
        let hash = all.lastIndex(of: UInt8(ascii: "#"))
        let part = all[(hash.map { $0 + 1 } ?? 0)...]
        if hash != nil, part.count > 3, part.starts(with: "TC".utf8),
           (UInt8(ascii: "2")...UInt8(ascii: "9")).contains(part[part.startIndex + 2]) {
            throw .newer
        }
        guard part.count > mark.utf8.count, part.starts(with: mark.utf8), part.last == end else { throw .foreign }
        guard let bytes = bytes(from: part.dropFirst(mark.utf8.count).dropLast()), bytes.count > headerSize else {
            throw .damaged
        }
        guard bytes[0] & ~deflated == 0 else { throw .newer }
        func number(_ range: ClosedRange<Int>) -> Int { bytes[range].reduce(0) { $0 << 8 | Int($1) } }
        let frame = Frame(flags: bytes[0], total: number(1...3), crc: UInt32(number(4...7)), number: number(8...10),
                          data: Array(bytes[headerSize...]))
        guard frame.total > 0, frame.blockCount <= maxBlocks else { throw .damaged }
        return frame
    }

    /// Which blocks a frame combines, as bits. The first `count` frames are the
    /// blocks themselves; later ones mix about half of them each, chosen by the
    /// frame's number. Must match `frameBlocks` in clipcode.js bit for bit.
    static func blocks(inFrame number: Int, of count: Int) -> [UInt32] {
        var mask = [UInt32](repeating: 0, count: (count + 31) / 32)
        func only(_ block: Int) { mask[block / 32] = 1 << UInt32(block % 32) }
        if number < count {
            only(number)
            return mask
        }
        var state = UInt32(truncatingIfNeeded: number)
        for word in mask.indices {
            state &+= 0x9E37_79B9
            var z = state
            z = (z ^ (z >> 16)) &* 0x21F0_AAAD
            z = (z ^ (z >> 15)) &* 0x735A_2D97
            mask[word] = z ^ (z >> 15)
        }
        if count % 32 != 0 { mask[mask.count - 1] &= (1 << UInt32(count % 32)) - 1 }
        if mask.allSatisfy({ $0 == 0 }) { only(number % count) }
        return mask
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { value, _ in value & 1 != 0 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
    }

    /// Undoes raw deflate; nil if the data is broken or unpacks to too much.
    static func inflate(_ bytes: [UInt8]) -> [UInt8]? {
        let input = Data(bytes)
        var offset = 0
        var output = Data()
        do {
            let filter = try InputFilter(.decompress, using: .zlib) { (length: Int) -> Data? in
                let chunk = input[offset..<min(offset + length, input.count)]
                offset += chunk.count
                return chunk.isEmpty ? nil : chunk
            }
            while let chunk = try filter.readData(ofLength: 65536), !chunk.isEmpty {
                output.append(chunk)
                if output.count > maxText { return nil }
            }
        } catch {
            return nil
        }
        return [UInt8](output)
    }
}

/// Collects scanned codes, in any order, until the text is whole.
public struct ClipReader: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// One frame of a longer text. `isNew` is false if it added nothing.
        case progress(isNew: Bool)
        /// The whole text. Scanning it again gives `.progress(isNew: false)`.
        case finished(String)
        /// A QR code from somewhere else.
        case otherCode
        /// The small code that opens the page on phones without Twiddle. Nothing to read.
        case opener
        /// Made by a later version of the page or Plank than this app can read.
        case needsUpdate
        /// The text did not come through whole; collecting starts again.
        case damaged
    }

    /// How many useful frames have been read, of how many `need`ed. Any frames will do.
    public private(set) var have = 0
    public private(set) var need = 0

    private struct Key: Equatable {
        var flags: UInt8
        var total: Int
        var crc: UInt32
        var size: Int
    }

    /// An equation: the blocks in `mask`, combined, give `data`.
    private struct Row {
        var mask: [UInt32]
        var data: [UInt8]
    }

    private var key: Key?
    private var rows: [Row?] = []
    private var isDone = false

    public init() {}

    public mutating func reset() { self = ClipReader() }

    public mutating func add(_ scanned: String) -> Outcome {
        let frame: ClipCode.Frame
        do {
            frame = try ClipCode.frame(scanned)
        } catch {
            switch error {
            case .foreign: return .otherCode
            case .opener: return .opener
            case .newer: return .needsUpdate
            // One misread frame costs nothing: the next one makes up for it.
            case .damaged: return .progress(isNew: false)
            }
        }
        let key = Key(flags: frame.flags, total: frame.total, crc: frame.crc, size: frame.data.count)
        if key != self.key {
            // Another text, or the same one cut differently: start again.
            reset()
            self.key = key
            need = frame.blockCount
            rows = Array(repeating: nil, count: need)
        }
        guard !isDone, take(Row(mask: ClipCode.blocks(inFrame: frame.number, of: need), data: frame.data)) else {
            return .progress(isNew: false)
        }
        guard have == need else { return .progress(isNew: true) }

        let payload = solve(total: frame.total)
        rows = []
        isDone = true
        guard let utf8 = frame.flags & ClipCode.deflated != 0 ? ClipCode.inflate(payload) : payload,
              ClipCode.crc32(utf8) == frame.crc else {
            reset()
            return .damaged
        }
        return .finished(String(decoding: utf8, as: UTF8.self))
    }

    /// Keeps the row under its first block, after taking out the blocks that
    /// other rows begin with. False if nothing is left of it.
    private mutating func take(_ new: Row) -> Bool {
        var row = new
        while let word = row.mask.firstIndex(where: { $0 != 0 }) {
            let first = word * 32 + row.mask[word].trailingZeroBitCount
            guard let other = rows[first] else {
                rows[first] = row
                have += 1
                return true
            }
            for i in word..<row.mask.count { row.mask[i] ^= other.mask[i] }
            Self.combine(&row.data, with: other.data)
        }
        return false
    }

    private mutating func solve(total: Int) -> [UInt8] {
        var solved = [[UInt8]](repeating: [], count: need)
        for block in stride(from: need - 1, through: 0, by: -1) {
            guard var row = rows[block] else { return [] }
            for later in (block + 1)..<max(need, block + 1) where row.mask[later / 32] >> UInt32(later % 32) & 1 != 0 {
                Self.combine(&row.data, with: solved[later])
            }
            solved[block] = row.data
        }
        return Array(solved.joined().prefix(total))
    }

    private static func combine(_ data: inout [UInt8], with other: [UInt8]) {
        data.withUnsafeMutableBufferPointer { a in
            other.withUnsafeBufferPointer { b in
                for i in 0..<min(a.count, b.count) { a[i] ^= b[i] }
            }
        }
    }
}
