import Foundation

// Ported from niimbluelib by MultiMote (MIT License), https://github.com/MultiMote/niimbluelib
// src/packets/packet.ts (NiimbotPacket.toBytes / fromBytes) and the defragmentation in
// src/client/abstract_client.ts + src/packets/packet_parser.ts (parsePacketBundle).

/// Errors thrown by the NIIMBOT protocol layer and print session.
public enum NiimbotError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Bytes are not a well-formed `55 55 CMD LEN DATA CHK AA AA` frame.
    case malformedPacket(String)
    /// Packet payload longer than the 8-bit length field allows (255 bytes).
    case packetTooLarge(Int)
    /// A builder argument is out of range (row number, repeat count, copies, ...).
    case invalidArgument(String)
    /// A response packet had an unexpected shape.
    case unexpectedResponse(String)
    /// No expected response to `command` arrived in time.
    case timeout(command: UInt8)
    /// The printer reported an error (In_PrintError packet or nonzero PrintStatus error byte).
    case printer(NiimbotPrinterErrorCode)
    /// The printer answered `command` with In_NotSupported (0x00).
    case notSupported(command: UInt8)
    /// Status polling ran longer than `NiimbotPrintOptions.statusPollLimit`.
    case printTimeout(pagesPrinted: Int, totalPages: Int)
    /// Another request or print is already running on this session.
    case busy

    public var description: String {
        switch self {
        case .malformedPacket(let reason): return "Malformed NIIMBOT packet: \(reason)"
        case .packetTooLarge(let size): return "NIIMBOT packet data too large (\(size) > 255)"
        case .invalidArgument(let reason): return "Invalid argument: \(reason)"
        case .unexpectedResponse(let reason): return "Unexpected printer response: \(reason)"
        case .timeout(let command): return "Timeout waiting for response to 0x" + NiimbotHex.byte(command)
        case .printer(let code): return "Printer error: \(code.description)"
        case .notSupported(let command): return "Command 0x" + NiimbotHex.byte(command) + " not supported by printer"
        case .printTimeout(let printed, let total): return "Print did not finish (\(printed)/\(total) pages)"
        case .busy: return "Printer session is busy"
        }
    }
}

/// Hex formatting used by traces and error messages.
public enum NiimbotHex {
    private static let digits: [Character] = Array("0123456789abcdef")

    public static func byte(_ value: UInt8) -> String {
        let high: Character = digits[Int(value >> 4)]
        let low: Character = digits[Int(value & 0x0F)]
        return String([high, low])
    }

    /// `[0x55, 0x55, 0xC1]` -> `"55 55 c1"`.
    public static func string(_ bytes: [UInt8]) -> String {
        var out: String = ""
        out.reserveCapacity(bytes.count * 3)
        for (index, value) in bytes.enumerated() {
            if index > 0 {
                out.append(" ")
            }
            out.append(digits[Int(value >> 4)])
            out.append(digits[Int(value & 0x0F)])
        }
        return out
    }

    /// Parses `"55 55 c1"`, `"5555c1"` and mixed spacing/case. Returns nil on odd length or bad digit.
    public static func bytes(_ text: String) -> [UInt8]? {
        var out: [UInt8] = []
        var pending: UInt8? = nil
        for scalar in text.unicodeScalars {
            let code: UInt32 = scalar.value
            let nibble: UInt8
            if code >= 48 && code <= 57 { // 0-9
                nibble = UInt8(code - 48)
            } else if code >= 97 && code <= 102 { // a-f
                nibble = UInt8(code - 87)
            } else if code >= 65 && code <= 70 { // A-F
                nibble = UInt8(code - 55)
            } else if code == 32 || code == 10 || code == 9 || code == 13 || code == 58 { // space, \n, \t, \r, :
                continue
            } else {
                return nil
            }
            if let high = pending {
                out.append((high << 4) | nibble)
                pending = nil
            } else {
                pending = nibble
            }
        }
        if pending != nil {
            return nil
        }
        return out
    }
}

/// One NIIMBOT frame: `55 55 CMD LEN DATA... CHK AA AA`, CHK = XOR of CMD, LEN and every DATA byte.
///
/// Size limit: `data` must be at most 255 bytes. Every builder in `NiimbotPacketBuilder` guards
/// this and throws `NiimbotError.packetTooLarge`; `bytes()` itself is non-throwing and traps
/// (precondition) if a hand-built packet violates it. Use `validate()` before `bytes()` for
/// packets you assemble yourself.
public struct NiimbotPacket: Equatable, Sendable, CustomStringConvertible {
    public static let head: [UInt8] = [0x55, 0x55]
    public static let tail: [UInt8] = [0xAA, 0xAA]
    /// head(2) + cmd + len + checksum + tail(2)
    public static let overhead: Int = 7
    public static let maxDataLength: Int = 255

    public var command: UInt8
    public var data: [UInt8]

    public init(command: UInt8, data: [UInt8]) {
        self.command = command
        self.data = data
    }

    public var checksum: UInt8 {
        var value: UInt8 = command ^ UInt8(truncatingIfNeeded: data.count)
        for byte in data {
            value ^= byte
        }
        return value
    }

    /// Throws `packetTooLarge` if `data` does not fit the 8-bit length field.
    public func validate() throws {
        if data.count > NiimbotPacket.maxDataLength {
            throw NiimbotError.packetTooLarge(data.count)
        }
    }

    /// Wire bytes. The Connect command (0xC1) gets an extra leading 0x03 byte, as the reference does.
    public func bytes() -> [UInt8] {
        precondition(data.count <= NiimbotPacket.maxDataLength, "NIIMBOT packet data exceeds 255 bytes")
        var out: [UInt8] = []
        out.reserveCapacity(data.count + NiimbotPacket.overhead + 1)
        if command == NiimbotCommand.connect {
            out.append(0x03)
        }
        out.append(contentsOf: NiimbotPacket.head)
        out.append(command)
        out.append(UInt8(data.count))
        out.append(contentsOf: data)
        out.append(checksum)
        out.append(contentsOf: NiimbotPacket.tail)
        return out
    }

    /// Decodes exactly one frame (no trailing bytes). A leading 0x03 before a Connect frame is accepted.
    public static func decode(_ bytes: [UInt8]) throws -> NiimbotPacket {
        var frame: [UInt8] = bytes
        if frame.count >= 3 && frame[0] == 0x03 && frame[1] == 0x55 && frame[2] == 0x55 {
            frame.removeFirst()
        }
        if frame.count < NiimbotPacket.overhead {
            throw NiimbotError.malformedPacket("too short (\(frame.count) bytes)")
        }
        if frame[0] != 0x55 || frame[1] != 0x55 {
            throw NiimbotError.malformedPacket("invalid head")
        }
        let command: UInt8 = frame[2]
        let length: Int = Int(frame[3])
        if frame.count != NiimbotPacket.overhead + length {
            throw NiimbotError.malformedPacket("size \(frame.count) does not match length byte \(length)")
        }
        let data: [UInt8] = Array(frame[4..<(4 + length)])
        let checksumByte: UInt8 = frame[4 + length]
        if frame[5 + length] != 0xAA || frame[6 + length] != 0xAA {
            throw NiimbotError.malformedPacket("invalid tail")
        }
        let packet: NiimbotPacket = NiimbotPacket(command: command, data: data)
        if packet.checksum != checksumByte {
            throw NiimbotError.malformedPacket("bad checksum")
        }
        return packet
    }

    public var description: String {
        if data.count > NiimbotPacket.maxDataLength {
            return "invalid packet 0x" + NiimbotHex.byte(command) + " (\(data.count) data bytes)"
        }
        return NiimbotHex.string(bytes())
    }
}

/// Reassembles frames from BLE notification chunks.
///
/// A chunk may hold part of a frame or several frames. Bytes before a `55 55` head are dropped,
/// and a candidate frame whose tail or checksum is wrong is discarded one byte at a time so the
/// assembler resynchronises on the next `55 55`. Incomplete frames are kept until more bytes arrive,
/// unless a complete valid frame already follows them in the buffer (then the incomplete head is
/// treated as garbage). Call `reset()` to discard a partial frame, e.g. after a response timeout.
public struct NiimbotPacketAssembler: Sendable {
    private var buffer: [UInt8] = []
    /// Total number of bytes discarded as garbage since creation.
    public private(set) var droppedByteCount: Int = 0

    public init() {}

    /// Bytes waiting for the rest of a frame.
    public var pendingByteCount: Int {
        return buffer.count
    }

    public mutating func reset() {
        droppedByteCount += buffer.count
        buffer.removeAll()
    }

    public mutating func feed(_ chunk: [UInt8]) -> [NiimbotPacket] {
        buffer.append(contentsOf: chunk)
        var packets: [NiimbotPacket] = []
        var start: Int = 0

        while true {
            // Resync: advance to the next 55 55.
            while start < buffer.count {
                if buffer[start] == 0x55 {
                    if start + 1 >= buffer.count {
                        break // a lone trailing 0x55 may be the first half of a head
                    }
                    if buffer[start + 1] == 0x55 {
                        break
                    }
                }
                start += 1
                droppedByteCount += 1
            }

            let available: Int = buffer.count - start
            if available < 4 {
                break
            }
            let length: Int = Int(buffer[start + 3])
            let total: Int = NiimbotPacket.overhead + length
            if available < total {
                // A corrupted length byte must not stall the stream: if a complete, valid frame
                // starts later in the buffer, treat this candidate head as garbage.
                if let next = nextValidFrameStart(after: start) {
                    droppedByteCount += next - start
                    start = next
                    continue
                }
                break
            }

            let frame: [UInt8] = Array(buffer[start..<(start + total)])
            if let packet = try? NiimbotPacket.decode(frame) {
                packets.append(packet)
                start += total
            } else {
                start += 1
                droppedByteCount += 1
            }
        }

        if start > 0 {
            buffer.removeFirst(start)
        }
        return packets
    }

    private func nextValidFrameStart(after start: Int) -> Int? {
        var position: Int = start + 1
        while position + NiimbotPacket.overhead <= buffer.count {
            if buffer[position] == 0x55 && buffer[position + 1] == 0x55 {
                let length: Int = Int(buffer[position + 3])
                let total: Int = NiimbotPacket.overhead + length
                if position + total <= buffer.count {
                    let frame: [UInt8] = Array(buffer[position..<(position + total)])
                    if (try? NiimbotPacket.decode(frame)) != nil {
                        return position
                    }
                }
            }
            position += 1
        }
        return nil
    }
}
