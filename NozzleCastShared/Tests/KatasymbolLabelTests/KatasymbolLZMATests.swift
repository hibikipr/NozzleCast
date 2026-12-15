import XCTest
@testable import KatasymbolLabel

final class KatasymbolLZMATests: XCTestCase {
    /// (input name, input length, FNV-1a of the input, stream length, FNV-1a of the stream, whole stream when short).
    /// Made by running the same encoder algorithm in JavaScript; every stream was decoded by LZMA-JS,
    /// the decoder the printer's reference driver ships, and matched the input.
    private let vectors: [(String, Int, String, Int, String, String?)] = [
        ("one", 1, "af63fc4c860222ec", 19, "cc0b5bb13d0b2ed2", "5d00200000010000000000000000207ffc0000"),
        ("three", 3, "bf6bca185d6e4119", 21, "2758c388894f9d45", "5d00200000030000000000000000038252bd212180"),
        ("zeros4000", 4000, "94eb5aa73e186ba5", 40, "36c7b802e34aec82", "5d00200000a00f00000000000000006ffdffffa3b7ff473e481572396151b89228e6a37174c82900"),
        ("pattern4000", 4000, "fb70ae8c28c61768", 1150, "56e3712dcf7650d3", nil),
        ("sparse4000", 4000, "845353e811dec302", 1300, "6f603ba9615c13f3", nil),
        ("noise777", 777, "1883ce8202ae3f73", 294, "51b7631466ab987d", nil),
        ("abc300", 300, "1a498171afa396c5", 25, "fa436b59cbc2b07b", "5d002000002c0100000000000000309888ad4b36ed1bb20000"),
        ("far4000", 4000, "ec6a6879dc0a914d", 315, "771e9a8e6f0dc8c9", nil),
        ("mixed4000", 4000, "9436dcbbadf31829", 1460, "a888260102d12fbe", nil),
    ]

    func testStreamsMatchTheReferenceEncoder() {
        for (name, inputLength, inputHash, length, hash, hex) in vectors {
            let input = lzmaInput(named: name)
            XCTAssertEqual(input.count, inputLength, name)
            XCTAssertEqual(fnv(input), inputHash, "\(name) input")
            let stream = KatasymbolLZMA.compress(input)
            XCTAssertEqual(stream.count, length, "\(name) length")
            XCTAssertEqual(fnv(stream), hash, "\(name) hash")
            if let hex { XCTAssertEqual(hexString(stream), hex, name) }
        }
    }

    func testStreamsDecodeToTheirInput() throws {
        for (name, _, _, _, _, _) in vectors {
            let input = lzmaInput(named: name)
            let decoded = try TestLZMADecoder.decode(KatasymbolLZMA.compress(input))
            XCTAssertEqual(decoded, input, name)
        }
    }

    func testHeaderIsLZMAAloneWithEightKilobyteDictionaryAndKnownSize() {
        let stream = KatasymbolLZMA.compress([UInt8](repeating: 0, count: 4000))
        // lc 3, lp 0, pb 2; dictionary 0x2000; size 4000 (0xFA0) as 64-bit little endian; first range byte 0.
        XCTAssertEqual(Array(stream.prefix(14)), [0x5D, 0x00, 0x20, 0x00, 0x00, 0xA0, 0x0F, 0, 0, 0, 0, 0, 0, 0x00])
    }

    func testEmptyInputGivesAHeaderAndFlush() throws {
        let stream = KatasymbolLZMA.compress([])
        XCTAssertEqual(stream.count, 18)
        XCTAssertEqual(try TestLZMADecoder.decode(stream), [])
    }

    func testRandomisedInputsRoundTrip() throws {
        var r = VectorRandom(seed: 2024)
        for round in 0..<60 {
            let n = round % 3 == 0 ? 4000 : 1 + r.next() % 4000
            let kind = round % 4
            let input: [UInt8] = (0..<n).map { i in
                switch kind {
                case 0: return 0
                case 1: return UInt8(truncatingIfNeeded: r.next())
                case 2: return r.next() % 7 == 0 ? UInt8(truncatingIfNeeded: r.next()) : 0
                default: return (i % 50 < 20) ? UInt8(truncatingIfNeeded: i &* 5) : 0
                }
            }
            let decoded = try TestLZMADecoder.decode(KatasymbolLZMA.compress(input))
            XCTAssertEqual(decoded, input, "round \(round), \(n) bytes, kind \(kind)")
        }
    }

    func testAZeroBufferCompressesToAFewBytes() {
        XCTAssertLessThan(KatasymbolLZMA.compress([UInt8](repeating: 0, count: 4000)).count, 64)
    }
}
