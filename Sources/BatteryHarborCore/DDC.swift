import Foundation
import CoreGraphics
import IOKit
import AppKit

// MARK: - DDC/CI wire format (MCCS). No guessed readings, no implicit maximum of 100.

public enum DDC {
    public static func request(code: UInt8, value: UInt16?) -> Data {
        var packet: [UInt8] = [0x51, value == nil ? 0x82 : 0x84, value == nil ? 0x01 : 0x03, code]
        if let value { packet += [UInt8(value >> 8), UInt8(value & 0xff)] }
        packet.append(0)
        var checksum: UInt8 = 0x6e
        for byte in packet.dropLast() { checksum ^= byte }
        packet[packet.count - 1] = checksum
        return Data(packet)
    }

    public struct Reply: Equatable, Sendable {
        public var current: Int
        public var maximum: Int
        public var percent: Double { maximum > 0 ? 100.0 * Double(current) / Double(maximum) : 0 }
    }

    /// Compare raw units from the same control/scale. An unchanged adjacent reading
    /// is not confirmation, even if it is only one raw unit from the target.
    static func confirms(_ after: Reply?, target: UInt16, before: Reply) -> Bool {
        guard let after, after.maximum == before.maximum else { return false }
        return after.current == Int(target)
    }

    public static func parseReply(_ data: Data?, code: UInt8) -> Reply? {
        guard let data, data.count == 11 else { return nil }
        let bytes = [UInt8](data)
        var checksum: UInt8 = 0x50
        for byte in bytes { checksum ^= byte }
        guard checksum == 0, bytes[0] == 0x6e, bytes[1] == 0x88, bytes[2] == 0x02,
              bytes[3] == 0, bytes[4] == code, bytes[5] == 0 else { return nil }
        let maximum = Int(bytes[6]) << 8 | Int(bytes[7])
        let current = Int(bytes[8]) << 8 | Int(bytes[9])
        guard maximum > 0, current <= maximum else { return nil }
        return Reply(current: current, maximum: maximum)
    }

    public struct Identity: Equatable, Sendable {
        public var vendor: Int?
        public var product: Int?
        public var serial: Int?
        public var name: String?
        public var textSerial: String?
    }

    public static func edidIdentity(_ data: Data?) -> Identity? {
        guard let data, data.count >= 128 else { return nil }
        let bytes = [UInt8](data)
        guard Array(bytes.prefix(8)) == [0, 255, 255, 255, 255, 255, 255, 0] else { return nil }
        guard bytes.prefix(128).reduce(0, { $0 + Int($1) }) & 0xff == 0 else { return nil }
        var identity = Identity(
            vendor: Int(bytes[8]) << 8 | Int(bytes[9]),
            product: Int(bytes[10]) | Int(bytes[11]) << 8,
            serial: Int(bytes[12]) | Int(bytes[13]) << 8 | Int(bytes[14]) << 16 | Int(bytes[15]) << 24,
            name: nil, textSerial: nil)
        for offset in stride(from: 54, through: 108, by: 18) where bytes[offset] == 0 && bytes[offset + 1] == 0 && bytes[offset + 2] == 0 {
            guard bytes[offset + 3] == 0xfc || bytes[offset + 3] == 0xff else { continue }
            let raw = String(bytes: bytes[(offset + 5)..<(offset + 5 + 13)], encoding: .ascii) ?? ""
            let cleaned = raw.components(separatedBy: CharacterSet.controlCharacters).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !cleaned.isEmpty else { continue }
            if bytes[offset + 3] == 0xfc { identity.name = cleaned } else { identity.textSerial = cleaned }
        }
        return identity
    }

    public static func nameKey(_ name: String?) -> String {
        (name ?? "").lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    public static func identitiesMatch(_ screen: [String: Any], _ port: [String: Any]) -> Bool {
        func int(_ dict: [String: Any], _ key: String) -> Int? { (dict[key] as? NSNumber)?.intValue }
        if let a = int(screen, "vendor"), let b = int(port, "vendor"), a != b { return false }
        if let a = int(screen, "product"), let b = int(port, "product"), a != b { return false }
        if let a = int(screen, "serial"), let b = int(port, "serial"), a != 0, b != 0, a != b { return false }
        let textA = screen["textSerial"] as? String ?? ""
        let textB = port["textSerial"] as? String ?? ""
        if !textA.isEmpty, !textB.isEmpty, textA != textB { return false }
        let locationA = screen["location"] as? String ?? ""
        let locationB = port["location"] as? String ?? ""
        if !locationA.isEmpty, !locationB.isEmpty { return locationA == locationB }
        if int(screen, "serial") != nil, int(screen, "serial") == int(port, "serial"), int(screen, "serial") != 0 { return true }
        if !textA.isEmpty, textA == textB { return true }
        let x = nameKey(screen["name"] as? String), y = nameKey(port["name"] as? String)
        if !x.isEmpty, x == y { return true }
        if let a = int(screen, "vendor"), a != 0, a == int(port, "vendor"),
           int(screen, "product") == int(port, "product") { return true }
        return false
    }
}