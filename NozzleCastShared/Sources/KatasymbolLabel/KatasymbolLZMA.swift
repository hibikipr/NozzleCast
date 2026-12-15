import Foundation

/// The LZMA stream a KATASYMBOL / Supvan printer expects for every print buffer.
///
/// The printer's firmware takes the plain `.lzma` ("LZMA-alone") layout: a 13-byte header (property
/// byte, 8 KB dictionary, the uncompressed size) followed by a range-coded body with no end marker.
/// The Supvan apps and the reference web driver (khromov/supvan-katasymbol-printer-web-ui, MIT) get
/// there with a modified LZMA-JS. This is a small independent encoder for the same stream layout
/// (lc 3, lp 0, pb 2, dictionary 8192): literals, matches and "repeat last distance" matches, found
/// with a hash chain. It compresses a little less than LZMA-JS's optimal parser; the printer only
/// has to decode it, and any valid stream decodes to the same bytes.
///
/// The output is deterministic, which the tests rely on (golden streams made with the reference
/// implementation of this same algorithm in JavaScript and decoded by LZMA-JS).
public enum KatasymbolLZMA {
    public static let dictionarySize: Int = 8192

    public static func compress(_ data: [UInt8]) -> [UInt8] {
        var encoder = Encoder(data: data)
        return encoder.run()
    }

    // MARK: - Probability model layout (one flat array; every slot starts at 1024)

    private enum Slot {
        static let isMatch = 0                 // 12 states x 16 pos states
        static let isRep = 192                 // 12
        static let isRepG0 = 204               // 12
        static let isRep0Long = 216            // 12 x 16
        static let posSlot = 408               // 4 length classes x 64
        static let posSpecial = 664            // 115
        static let align = 779                 // 16
        static let lenChoice = 795             // 2 choice bits, 16x8 low, 16x8 mid, 256 high: 514 slots
                static let repLen = 1309               // same shape as the length coder, 514 slots
        static let literal = 1823              // 0x300 << (lc + lp)
        static let total = 1823 + 0x300 * 8
    }

    private static let lc = 3
    private static let pb = 2

    private struct Encoder {
        let data: [UInt8]
        var out: [UInt8] = []
        var low: UInt64 = 0
        var range: UInt32 = 0xFFFF_FFFF
        var cache: UInt8 = 0
        var cacheSize: Int = 1
        var probs = [UInt16](repeating: 1024, count: Slot.total)

        init(data: [UInt8]) {
            self.data = data
        }

        // MARK: Range coder

        mutating func shiftLow() {
            if low < 0xFF00_0000 || low >= 0x1_0000_0000 {
                let carry = UInt8(truncatingIfNeeded: low >> 32)
                var temp = cache
                repeat {
                    out.append(temp &+ carry)
                    temp = 0xFF
                    cacheSize -= 1
                } while cacheSize != 0
                cache = UInt8(truncatingIfNeeded: low >> 24)
            }
            cacheSize += 1
            low = (low & 0x00FF_FFFF) << 8
        }

        mutating func normalize() {
            while range < 0x0100_0000 {
                range <<= 8
                shiftLow()
            }
        }

        mutating func bit(_ index: Int, _ value: Int) {
            let p = UInt32(probs[index])
            let bound = (range >> 11) * p
            if value == 0 {
                range = bound
                probs[index] = UInt16(p + ((2048 - p) >> 5))
            } else {
                low += UInt64(bound)
                range -= bound
                probs[index] = UInt16(p - (p >> 5))
            }
            normalize()
        }

        mutating func direct(_ value: Int, bits: Int) {
            var i = bits - 1
            while i >= 0 {
                range >>= 1
                if (value >> i) & 1 == 1 { low += UInt64(range) }
                normalize()
                i -= 1
            }
        }

        mutating func tree(_ offset: Int, bits: Int, symbol: Int) {
            var m = 1
            var i = bits - 1
            while i >= 0 {
                let b = (symbol >> i) & 1
                bit(offset + m, b)
                m = (m << 1) | b
                i -= 1
            }
        }

        mutating func reverseTree(_ offset: Int, bits: Int, symbol: Int) {
            var m = 1
            var s = symbol
            for _ in 0..<bits {
                let b = s & 1
                s >>= 1
                bit(offset + m, b)
                m = (m << 1) | b
            }
        }

        mutating func length(base: Int, _ rawLength: Int, posState: Int) {
            let len = rawLength - 2
            if len < 8 {
                bit(base, 0)
                tree(base + 2 + posState * 8, bits: 3, symbol: len)
            } else if len < 16 {
                bit(base, 1)
                bit(base + 1, 0)
                tree(base + 130 + posState * 8, bits: 3, symbol: len - 8)
            } else {
                bit(base, 1)
                bit(base + 1, 1)
                tree(base + 258, bits: 8, symbol: len - 16)
            }
        }

        static func slot(forDistance d: Int) -> Int {
            if d < 4 { return d }
            let n = Int.bitWidth - 1 - d.leadingZeroBitCount
            return 2 * n + ((d >> (n - 1)) & 1)
        }

        // MARK: Match finder

        func matchLength(_ a: Int, _ b: Int, max limit: Int) -> Int {
            var l = 0
            while l < limit && data[a + l] == data[b + l] { l += 1 }
            return l
        }

        // MARK: Stream

        mutating func run() -> [UInt8] {
            let n = data.count
            out.append(UInt8((KatasymbolLZMA.pb * 5 + 0) * 9 + KatasymbolLZMA.lc))
            for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: KatasymbolLZMA.dictionarySize >> (8 * i))) }
            for i in 0..<8 { out.append(i < 4 ? UInt8(truncatingIfNeeded: n >> (8 * i)) : 0) }

            var state = 0
            var rep0 = 0
            var head = [Int32](repeating: -1, count: 1 << 12)
            var prev = [Int32](repeating: -1, count: max(n, 1))

            func hash(_ d: [UInt8], _ i: Int) -> Int {
                ((Int(d[i]) << 4) ^ (Int(d[i + 1]) << 2) ^ Int(d[i + 2]) ^ (Int(d[i + 1]) << 8)) & 0xFFF
            }

            var pos = 0
            while pos < n {
                let posState = pos & 3
                let maxLen = min(273, n - pos)

                var repLen = 0
                if pos > rep0 { repLen = matchLength(pos, pos - rep0 - 1, max: maxLen) }

                var bestLen = 0
                var bestDist = 0
                if maxLen >= 3 {
                    var cand = Int(head[hash(data, pos)])
                    var tries = 0
                    while cand >= 0 && tries < 64 && pos - cand <= KatasymbolLZMA.dictionarySize {
                        tries += 1
                        let l = matchLength(pos, cand, max: maxLen)
                        if l > bestLen {
                            bestLen = l
                            bestDist = pos - cand - 1
                            if l == maxLen { break }
                        }
                        cand = Int(prev[cand])
                    }
                }

                var len = 1
                if repLen >= 2 && repLen + 1 >= bestLen {
                    len = repLen
                    bit(Slot.isMatch + (state << 4) + posState, 1)
                    bit(Slot.isRep + state, 1)
                    bit(Slot.isRepG0 + state, 0)
                    bit(Slot.isRep0Long + (state << 4) + posState, 1)
                    length(base: Slot.repLen, len, posState: posState)
                    state = state < 7 ? 8 : 11
                } else if bestLen >= 3 && !(bestLen == 3 && bestDist >= 2048) {
                    len = bestLen
                    bit(Slot.isMatch + (state << 4) + posState, 1)
                    bit(Slot.isRep + state, 0)
                    length(base: Slot.lenChoice, len, posState: posState)
                    let lengthClass = min(len - 2, 3)
                    let slot = Self.slot(forDistance: bestDist)
                    tree(Slot.posSlot + lengthClass * 64, bits: 6, symbol: slot)
                    if slot >= 4 {
                        let footerBits = (slot >> 1) - 1
                        let base = (2 | (slot & 1)) << footerBits
                        let reduced = bestDist - base
                        if slot < 14 {
                            reverseTree(Slot.posSpecial + base - slot - 1, bits: footerBits, symbol: reduced)
                        } else {
                            direct(reduced >> 4, bits: footerBits - 4)
                            reverseTree(Slot.align, bits: 4, symbol: reduced & 15)
                        }
                    }
                    rep0 = bestDist
                    state = state < 7 ? 7 : 10
                } else {
                    bit(Slot.isMatch + (state << 4) + posState, 0)
                    let prevByte = pos > 0 ? Int(data[pos - 1]) : 0
                    let base = Slot.literal + 0x300 * (prevByte >> (8 - KatasymbolLZMA.lc))
                    let symbol = Int(data[pos])
                    if state < 7 {
                        tree(base, bits: 8, symbol: symbol)
                    } else {
                        let matchByte = Int(data[pos - rep0 - 1])
                        var matchMode = true
                        var context = 1
                        var i = 7
                        while i >= 0 {
                            let b = (symbol >> i) & 1
                            var index = context
                            if matchMode {
                                let mb = (matchByte >> i) & 1
                                index += (1 + mb) << 8
                                matchMode = (mb == b)
                            }
                            bit(base + index, b)
                            context = (context << 1) | b
                            i -= 1
                        }
                    }
                    state = state < 4 ? 0 : (state < 10 ? state - 3 : state - 6)
                }

                for k in 0..<len {
                    let at = pos + k
                    if at + 2 < n {
                        let h = hash(data, at)
                        prev[at] = head[h]
                        head[h] = Int32(at)
                    }
                }
                pos += len
            }
            for _ in 0..<5 { shiftLow() }
            return out
        }
    }
}
