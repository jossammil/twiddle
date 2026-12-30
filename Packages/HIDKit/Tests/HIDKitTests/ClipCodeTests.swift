import Foundation
import Testing
@testable import HIDKit

@Suite struct ClipCodeTests {
    /// Codes made by the web page's own code (web/clip/test/make-vectors.mjs).
    struct Vectors: Decodable {
        struct Mix: Decodable { var n: Int, count: Int, blocks: [Int] }
        struct Frame: Decodable { var n: Int, link: String }
        struct Message: Decodable { var about: String, text: String, blockSize: Int, blocks: Int, frames: [Frame] }
        var mixes: [Mix]
        var messages: [Message]
    }

    static let vectors: Vectors = {
        let file = URL(filePath: #filePath).appending(path: "../../../../../web/clip/test/vectors.json").standardized
        return try! JSONDecoder().decode(Vectors.self, from: Data(contentsOf: file))
    }()

    @Test func readsWhatThePageWrites() {
        #expect(Self.vectors.messages.count >= 6)
        for message in Self.vectors.messages {
            var reader = ClipReader()
            for (index, frame) in message.frames.enumerated() {
                let outcome = reader.add(frame.link)
                #expect(reader.need == message.blocks)
                #expect(reader.have == index + 1)
                let expected: ClipReader.Outcome = index == message.frames.count - 1 ? .finished(message.text) : .progress(isNew: true)
                #expect(outcome == expected, "\(message.about), frame \(frame.n)")
                // Equal strings can still differ in their bytes ("é" as one letter or two).
                if case .finished(let text) = outcome { #expect(Array(text.utf8) == Array(message.text.utf8)) }
            }
            #expect(reader.add(message.frames[0].link) == .progress(isNew: false))
        }
    }

    @Test func framesMixTheSameBlocks() {
        for mix in Self.vectors.mixes {
            let mask = ClipCode.blocks(inFrame: mix.n, of: mix.count)
            #expect((0..<mix.count).filter { mask[$0 / 32] >> UInt32($0 % 32) & 1 != 0 } == mix.blocks, "\(mix.n) of \(mix.count)")
        }
    }

    @Test func framesInAnyOrder() {
        for message in Self.vectors.messages {
            var reader = ClipReader()
            var last: ClipReader.Outcome?
            for frame in message.frames.reversed() {
                last = reader.add(frame.link)
                #expect(reader.add(frame.link) == .progress(isNew: false))
            }
            #expect(last == .finished(message.text), "\(message.about)")
        }
    }

    @Test func anotherTextStartsAgain() {
        let long = Self.vectors.messages.first { $0.blocks > 2 }!
        let short = Self.vectors.messages.first { $0.blocks == 1 }!
        var reader = ClipReader()
        #expect(reader.add(long.frames[0].link) == .progress(isNew: true))
        #expect(reader.add(short.frames[0].link) == .finished(short.text))
        #expect(reader.need == 1)
    }

    @Test func otherCodes() {
        let good = Self.vectors.messages[0].frames[0].link
        var reader = ClipReader()
        #expect(reader.add("https://example.com/#top") == .otherCode)
        #expect(reader.add("Just some words") == .otherCode)
        #expect(reader.add("") == .otherCode)
        #expect(reader.add("https://jossammil.github.io/twiddle/clip/#SCAN") == .opener)
        #expect(reader.add("TC1") == .otherCode)
        #expect(reader.add("TC1Z") == .progress(isNew: false))
        #expect(reader.add(String(good.dropLast())) == .otherCode)
        #expect(reader.add(good.replacingOccurrences(of: "#TC1", with: "#TC2")) == .needsUpdate)
        #expect(reader.add(String(good.dropLast(3)) + "..Z") == .progress(isNew: false))
        // The part after the # is enough by itself.
        #expect(reader.add(String(good.split(separator: "#")[1])) == .finished("Hello, phone!"))
    }

    @Test func damageIsNoticed() {
        // One letter of the text changed: "Hello" with the same check sum can't be right.
        let good = Self.vectors.messages[0].frames[0].link
        var letters = Array(good)
        let index = letters.count - 3
        letters[index] = letters[index] == "0" ? "1" : "0"
        var reader = ClipReader()
        #expect(reader.add(String(letters)) == .damaged)
        #expect(reader.need == 0)
        #expect(reader.add(good) == .finished("Hello, phone!"))
    }

    @Test func unpackingStopsAtNonsense() {
        #expect(ClipCode.inflate([0xFF, 0xFF, 0xFF, 0xFF]) == nil)
        #expect(ClipCode.crc32(Array("123456789".utf8)) == 0xCBF4_3926)
    }
}
