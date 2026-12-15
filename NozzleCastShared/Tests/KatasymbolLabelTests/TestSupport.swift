import Foundation
import NiimbotLabel
@testable import KatasymbolLabel

/// 64-bit FNV-1a, to compare long byte strings with vectors made by the reference implementation.
func fnv(_ bytes: [UInt8]) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in bytes {
        h ^= UInt64(b)
        h = h &* 0x0000_0100_0000_01b3
    }
    return String(format: "%016llx", h)
}

func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

/// The same pseudo-random generator the vector script uses.
struct VectorRandom {
    var seed: Int
    mutating func next() -> Int {
        seed = (seed &* 1_103_515_245 &+ 12345) & 0x7fff_ffff
        return seed
    }
}

/// The inputs the golden LZMA streams were made from (see the script that produced the vectors).
func lzmaInput(named name: String) -> [UInt8] {
    func make(_ n: Int, _ f: (Int) -> Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: f($0)) } }
    switch name {
    case "one": return [0x41]
    case "three": return make(3) { $0 + 7 }
    case "zeros4000": return make(4000) { _ in 0 }
    case "pattern4000": return make(4000) { i in (i >= 14 && (i - 14) % 12 < 6) ? ((i * 7) >> 3) : 0 }
    case "sparse4000":
        var r = VectorRandom(seed: 12345)
        return make(4000) { _ in r.next() % 7 == 0 ? r.next() : 0 }
    case "noise777":
        var r = VectorRandom(seed: 999)
        return make(777) { _ in r.next() }
    case "abc300": return make(300) { 97 + ($0 % 3) }
    case "far4000":
        var r = VectorRandom(seed: 4242)
        var b = make(3000) { _ in r.next() & 0xff }
        for i in 3000..<4000 { b.append(b[i - 3000 + 5]) }
        return b
    case "mixed4000":
        var r = VectorRandom(seed: 77)
        return make(4000) { i in (i % 97 < 40) ? (i * 31) : ((r.next() % 5 == 0) ? r.next() : 0) }
    default: fatalError("unknown input \(name)")
    }
}

/// A plain LZMA ("LZMA-alone") decoder, written independently of the encoder so a round trip in the
/// tests proves the stream is valid. Supports what the printer streams use: any lc/lp/pb, known size.
enum TestLZMADecoder {
    struct Failure: Error { let reason: String }

    static func decode(_ input: [UInt8]) throws -> [UInt8] {
        guard input.count >= 13 else { throw Failure(reason: "short header") }
        let props = Int(input[0])
        let lc = props % 9
        let lp = (props / 9) % 5
        let pb = props / 45
        var size = 0
        for i in 0..<8 { size |= Int(input[5 + i]) << (8 * i) }
        var pos = 13
        var range: UInt32 = 0xFFFF_FFFF
        var code: UInt32 = 0
        guard input[pos] == 0 else { throw Failure(reason: "first byte") }
        pos += 1
        for _ in 0..<4 { code = (code << 8) | UInt32(input[pos]); pos += 1 }

        func nextByte() throws -> UInt32 {
            guard pos < input.count else { throw Failure(reason: "ran out of input") }
            defer { pos += 1 }
            return UInt32(input[pos])
        }
        func decodeBit(_ probs: inout [UInt16], _ i: Int) throws -> Int {
            let p = UInt32(probs[i])
            let bound = (range >> 11) * p
            var bit: Int
            if code < bound {
                range = bound
                probs[i] = UInt16(p + ((2048 - p) >> 5))
                bit = 0
            } else {
                range -= bound
                code -= bound
                probs[i] = UInt16(p - (p >> 5))
                bit = 1
            }
            if range < 0x0100_0000 {
                range <<= 8
                code = (code << 8) | (try nextByte())
            }
            return bit
        }
        func direct(_ bits: Int) throws -> Int {
            var result = 0
            for _ in 0..<bits {
                range >>= 1
                code = code &- range
                let t = 0 &- (code >> 31)
                code = code &+ (range & t)
                result = (result << 1) + Int(t &+ 1)
                if range < 0x0100_0000 {
                    range <<= 8
                    code = (code << 8) | (try nextByte())
                }
            }
            return result
        }
        func tree(_ probs: inout [UInt16], _ offset: Int, _ bits: Int) throws -> Int {
            var m = 1
            for _ in 0..<bits { m = (m << 1) | (try decodeBit(&probs, offset + m)) }
            return m - (1 << bits)
        }
        func reverse(_ probs: inout [UInt16], _ offset: Int, _ bits: Int) throws -> Int {
            var m = 1
            var sym = 0
            for i in 0..<bits {
                let b = try decodeBit(&probs, offset + m)
                m = (m << 1) | b
                sym |= b << i
            }
            return sym
        }

        var isMatch = [UInt16](repeating: 1024, count: 12 << 4)
        var isRep = [UInt16](repeating: 1024, count: 12)
        var isRepG0 = [UInt16](repeating: 1024, count: 12)
        var isRepG1 = [UInt16](repeating: 1024, count: 12)
        var isRepG2 = [UInt16](repeating: 1024, count: 12)
        var isRep0Long = [UInt16](repeating: 1024, count: 12 << 4)
        var literal = [UInt16](repeating: 1024, count: 0x300 << (lc + lp))
        var posSlot = [UInt16](repeating: 1024, count: 4 * 64)
        var posSpecial = [UInt16](repeating: 1024, count: 115)
        var align = [UInt16](repeating: 1024, count: 16)
        struct LenProbs {
            var choice = [UInt16](repeating: 1024, count: 2)
            var low = [UInt16](repeating: 1024, count: 16 * 8)
            var mid = [UInt16](repeating: 1024, count: 16 * 8)
            var high = [UInt16](repeating: 1024, count: 256)
        }
        var lenProbs = LenProbs()
        var repLenProbs = LenProbs()

        func decodeLength(_ lp: inout LenProbs, _ posState: Int) throws -> Int {
            if try decodeBit(&lp.choice, 0) == 0 { return try tree(&lp.low, posState * 8, 3) }
            if try decodeBit(&lp.choice, 1) == 0 { return 8 + (try tree(&lp.mid, posState * 8, 3)) }
            return 16 + (try tree(&lp.high, 0, 8))
        }

        var out: [UInt8] = []
        out.reserveCapacity(size)
        var state = 0
        var rep0 = 0, rep1 = 0, rep2 = 0, rep3 = 0
        while out.count < size {
            let posState = out.count & ((1 << pb) - 1)
            if try decodeBit(&isMatch, (state << 4) + posState) == 0 {
                let prev = out.last.map(Int.init) ?? 0
                let litState = ((out.count & ((1 << lp) - 1)) << lc) + (prev >> (8 - lc))
                let base = 0x300 * litState
                var symbol = 1
                if state >= 7 {
                    var matchByte = Int(out[out.count - rep0 - 1])
                    repeat {
                        let matchBit = (matchByte >> 7) & 1
                        matchByte <<= 1
                        let b = try decodeBit(&literal, base + ((1 + matchBit) << 8) + symbol)
                        symbol = (symbol << 1) | b
                        if matchBit != b { break }
                    } while symbol < 0x100
                }
                while symbol < 0x100 { symbol = (symbol << 1) | (try decodeBit(&literal, base + symbol)) }
                out.append(UInt8(truncatingIfNeeded: symbol))
                state = state < 4 ? 0 : (state < 10 ? state - 3 : state - 6)
                continue
            }
            var len: Int
            if try decodeBit(&isRep, state) != 0 {
                if try decodeBit(&isRepG0, state) == 0 {
                    if try decodeBit(&isRep0Long, (state << 4) + posState) == 0 {
                        state = state < 7 ? 9 : 11
                        guard out.count > rep0 else { throw Failure(reason: "bad short rep") }
                        out.append(out[out.count - rep0 - 1])
                        continue
                    }
                } else {
                    let dist: Int
                    if try decodeBit(&isRepG1, state) == 0 {
                        dist = rep1
                    } else {
                        if try decodeBit(&isRepG2, state) == 0 {
                            dist = rep2
                        } else {
                            dist = rep3
                            rep3 = rep2
                        }
                        rep2 = rep1
                    }
                    rep1 = rep0
                    rep0 = dist
                }
                len = try decodeLength(&repLenProbs, posState)
                state = state < 7 ? 8 : 11
            } else {
                rep3 = rep2; rep2 = rep1; rep1 = rep0
                len = try decodeLength(&lenProbs, posState)
                state = state < 7 ? 7 : 10
                let lengthClass = min(len, 3)
                let slot = try tree(&posSlot, lengthClass * 64, 6)
                if slot < 4 {
                    rep0 = slot
                } else {
                    let footer = (slot >> 1) - 1
                    var dist = (2 | (slot & 1)) << footer
                    if slot < 14 {
                        dist += try reverse(&posSpecial, dist - slot - 1, footer)
                    } else {
                        dist += (try direct(footer - 4)) << 4
                        dist += try reverse(&align, 0, 4)
                    }
                    rep0 = dist
                }
            }
            len += 2
            guard rep0 < out.count else { throw Failure(reason: "distance \(rep0) beyond \(out.count) bytes") }
            for _ in 0..<len where out.count < size { out.append(out[out.count - rep0 - 1]) }
        }
        return out
    }
}
