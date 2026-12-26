import Foundation

/// Frame envelope used by Baseus audio accessories on their vendor GATT channel.
///
/// Verified on a Bowie MC2 (macOS 27.2.1). The same service is shared by other
/// Baseus models; some of them send the bare `AA cmd payload` variant instead, so
/// callers must check the magic bytes before decoding.
///
/// ```text
/// 78 9C | LEN (u16 BE, whole frame) | 02 | KIND | N | CMD PAYLOAD (N bytes) | CRC16 (u16 BE)
/// ```
public enum BaseusWire {
    /// `KIND` for an app → device read query.
    public static let readQueryKind: UInt8 = 0x01

    public static let magic: [UInt8] = [0x78, 0x9C]
    private static let headerLength = 7
    private static let checksumLength = 2

    /// CRC16/MODBUS: reflected polynomial 0xA001, initial value 0xFFFF.
    public static func checksum(_ bytes: [UInt8]) -> UInt16 {
        bytes.reduce(UInt16.max) { crc, byte in
            var value = crc ^ UInt16(byte)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (value >> 1) ^ 0xA001 : value >> 1
            }
            return value
        }
    }

    /// Decodes one complete notification. Returns `nil` for anything that is not a
    /// well-formed frame of this family (including the `AA` plain variant).
    public static func decode(_ data: Data) -> BaseusFrame? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerLength + checksumLength + 1 else { return nil }
        guard Array(bytes.prefix(2)) == magic, bytes[4] == 0x02, bytes[5] == 0x01 else { return nil }

        let declared = Int(bytes[2]) << 8 | Int(bytes[3])
        guard declared == bytes.count else { return nil }

        let bodyLength = Int(bytes[6])
        guard headerLength + bodyLength + checksumLength == bytes.count else { return nil }

        let content = Array(bytes[..<(bytes.count - checksumLength)])
        let carried = UInt16(bytes[bytes.count - 2]) << 8 | UInt16(bytes[bytes.count - 1])
        guard checksum(content) == carried else { return nil }

        return BaseusFrame(command: bytes[7], payload: Array(bytes[8..<(bytes.count - checksumLength)]))
    }

    /// Builds an app → device read query for `command` with no payload.
    public static func readQuery(_ command: UInt8) -> Data {
        var bytes = magic + [0, 0, 0x02, readQueryKind, 1, command]
        let total = bytes.count + checksumLength
        bytes[2] = UInt8(total >> 8)
        bytes[3] = UInt8(total & 0xFF)
        let crc = checksum(bytes)
        bytes.append(UInt8(crc >> 8))
        bytes.append(UInt8(crc & 0xFF))
        return Data(bytes)
    }
}

/// A decoded vendor frame: the opcode plus its payload.
public struct BaseusFrame: Equatable, Sendable {
    public let command: UInt8
    public let payload: [UInt8]

    public init(command: UInt8, payload: [UInt8]) {
        self.command = command
        self.payload = payload
    }
}

/// Opcodes that carry battery information.
public enum BaseusCommand {
    /// Left/right bud report: `L 00 R 01`.
    public static let budBattery: UInt8 = 0x02
    /// Charging case report: `PCT CHARGING`.
    public static let caseBattery: UInt8 = 0x27
}

/// The battery fields one device has reported so far.
public struct BaseusBatteryReading: Equatable, Sendable {
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?
    public var caseCharging: Bool?
    public fileprivate(set) var budsUpdated: Date?
    public fileprivate(set) var caseUpdated: Date?

    /// Both buds arrive together. A lid event must never renew an old ear sample or vice versa.
    public static let staleAfter: TimeInterval = 30 * 60

    public func current(at now: Date) -> Self {
        func valid(_ stamp: Date?) -> Bool {
            guard let stamp else { return false }
            return (0...Self.staleAfter).contains(now.timeIntervalSince(stamp))
        }
        var result = self
        if !valid(budsUpdated) {
            result.left = nil
            result.right = nil
            result.budsUpdated = nil
        }
        if !valid(caseUpdated) {
            result.caseLevel = nil
            result.caseCharging = nil
            result.caseUpdated = nil
        }
        return result
    }

    public init(left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil,
                caseCharging: Bool? = nil) {
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
        self.caseCharging = caseCharging
    }

    /// The single percentage macOS shows for the same accessory: the higher bud.
    public var headline: Int? {
        [left, right].compactMap { $0 }.max()
    }
}

public enum BaseusBatteryParser {
    /// Applies one frame to `reading`, leaving fields the frame does not carry intact.
    /// Returns `true` when the reading changed.
    @discardableResult
    public static func apply(_ frame: BaseusFrame, to reading: inout BaseusBatteryReading,
                             at stamp: Date = Date()) -> Bool {
        switch frame.command {
        case BaseusCommand.budBattery:
            // `L 00 R 01`; the fixed bud markers are not charging flags. Rejecting other
            // layouts keeps a future opcode reuse from being read as left/right levels.
            guard frame.payload.count == 4,
                  frame.payload[1] == 0x00,
                  frame.payload[3] == 0x01,
                  let left = percent(frame.payload[0]),
                  let right = percent(frame.payload[2]) else { return false }
            reading.left = left
            reading.right = right
            reading.budsUpdated = stamp
        case BaseusCommand.caseBattery:
            guard frame.payload.count == 2, frame.payload[1] <= 1,
                  let level = percent(frame.payload[0]) else { return false }
            reading.caseLevel = level
            reading.caseCharging = frame.payload[1] != 0
            reading.caseUpdated = stamp
        default:
            return false
        }
        return true
    }

    private static func percent(_ raw: UInt8) -> Int? {
        let value = Int(raw)
        return (0...100).contains(value) ? value : nil
    }
}

/// Name matching for the vendor channel. The BLE advertisement can drop the vendor
/// prefix that `system_profiler` keeps ("Bowie MC2" vs "Baseus Bowie MC2").
public enum BaseusName {
    public static func normalized(_ raw: String) -> String {
        var words = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        // The BLE advertisement may drop the vendor prefix that system_profiler keeps.
        if words.first == "baseus" { words.removeFirst() }
        return words.joined(separator: " ")
    }

    public static func isMC2(_ raw: String) -> Bool {
        normalized(raw) == "bowie mc2"
    }

    public static func matches(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(lhs)
        return !left.isEmpty && left == normalized(rhs)
    }
}
