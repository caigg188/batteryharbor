import Foundation

/// Apple's plaintext BLE proximity-pairing advertisement. AirPods broadcast two shapes:
/// a 29-byte "open" message (type `0x07`) while the lid is open or the buds are in use,
/// and a 25-byte "close" message (type `0x12`) at the moment the lid closes. Both carry
/// left/right/case levels and a charging bit per component, which is the only way to know
/// an AirPods' state while macOS is not connected to it.
///
/// Byte layout (indices include the `4C 00` company ID):
/// - open:  [2]=0x07, [5..6]=model (big-endian as [6][5]), [7] high-nibble bit 0x02 =
///          flip indicator, low nibble 5 = both buds in case / 1 = at least one out;
///          [14]/[15] left/right (swapped when the flip bit is clear), [16] case.
/// - close: [2]=0x12, [4] exact bud state (0x2E both in, 0x2C left out, 0x26 right out,
///          0x24 both out), [12] case, [13] left, [14] right.
/// - battery byte: 0xFF = absent; bit 7 = charging; bits 0..6 = percentage.
///
/// The layout is a protocol fact documented by the AirBattery project and the
/// ibattery-mcp design notes; this implementation is independent and tested against
/// synthesised frames.
public enum AppleAdvertisementKind: Equatable, Sendable {
    case airPodsOpen
    case airPodsClose
}

public struct AirPodsComponentState: Equatable, Sendable {
    public let percentage: Int?
    public let charging: Bool?
    public let inCase: Bool?

    public init(percentage: Int?, charging: Bool?, inCase: Bool? = nil) {
        self.percentage = percentage
        self.charging = charging
        self.inCase = inCase
    }

    public static let absent = AirPodsComponentState(percentage: nil, charging: nil)
}

public struct AirPodsAdvertisementState: Equatable, Sendable {
    public let left: AirPodsComponentState
    public let right: AirPodsComponentState
    public let caseLevel: AirPodsComponentState
    public let lidOpen: Bool
    public let modelID: UInt16?

    public init(left: AirPodsComponentState, right: AirPodsComponentState,
                caseLevel: AirPodsComponentState, lidOpen: Bool, modelID: UInt16? = nil) {
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
        self.lidOpen = lidOpen
        self.modelID = modelID
    }

    public var modelName: String? { modelID.flatMap(AirPodsModel.name(for:)) }

    /// Over-ear headphones (AirPods Max, Beats Solo / Studio Pro) report one battery, not
    /// separate buds and a case. Their open frame still uses the same byte positions, so the
    /// caller must collapse the components instead of showing "L / R".
    public var usesSingleBattery: Bool { AirPodsModel.usesSingleBattery(modelID) }
}

public enum AirPodsAdvertisement {
    public static func classify(_ data: Data) -> AppleAdvertisementKind? {
        let bytes = [UInt8](data)
        guard bytes.count > 2, bytes[0] == 0x4C, bytes[1] == 0x00 else { return nil }
        if bytes.count == 29, bytes[2] == 0x07 { return .airPodsOpen }
        if bytes.count == 25, bytes[2] == 0x12 { return .airPodsClose }
        return nil
    }

    public static func parse(_ data: Data) -> AirPodsAdvertisementState? {
        switch classify(data) {
        case .airPodsOpen: return parseOpen(data)
        case .airPodsClose: return parseClose(data)
        case nil: return nil
        }
    }

    public static func parseOpen(_ data: Data) -> AirPodsAdvertisementState? {
        let bytes = [UInt8](data)
        guard bytes.count == 29, bytes[0] == 0x4C, bytes[1] == 0x00, bytes[2] == 0x07 else { return nil }

        // AirBattery calls this the "flip" bit: when it is clear the left/right bytes are
        // swapped. Keeping the condition explicit avoids an off-by-one between the two
        // published layout descriptions.
        let flipped = (bytes[7] >> 4) & 0x02 == 0
        var left = component(bytes[flipped ? 15 : 14])
        var right = component(bytes[flipped ? 14 : 15])
        let caseLevel = component(bytes[16])

        let coarseState = bytes[7] & 0x0F
        func inCase(_ component: AirPodsComponentState) -> Bool? {
            if coarseState == 5 { return true }
            guard coarseState == 1 else { return nil }
            // A charging bud must be in the case; a non-charging one could be in or out.
            return component.charging == true ? true : nil
        }
        left = AirPodsComponentState(percentage: left.percentage, charging: left.charging,
                                     inCase: inCase(left))
        right = AirPodsComponentState(percentage: right.percentage, charging: right.charging,
                                      inCase: inCase(right))

        let modelID = UInt16(bytes[6]) << 8 | UInt16(bytes[5])
        return AirPodsAdvertisementState(left: left, right: right, caseLevel: caseLevel,
                                         lidOpen: true, modelID: modelID)
    }

    public static func parseClose(_ data: Data) -> AirPodsAdvertisementState? {
        let bytes = [UInt8](data)
        guard bytes.count == 25, bytes[0] == 0x4C, bytes[1] == 0x00, bytes[2] == 0x12 else { return nil }

        let inCasePair: (left: Bool, right: Bool)?
        switch bytes[4] {
        case 0x2E: inCasePair = (true, true)    // both buds in the case
        case 0x2C: inCasePair = (false, true)   // only the left bud is out
        case 0x26: inCasePair = (true, false)   // only the right bud is out
        case 0x24: inCasePair = (false, false)  // both buds are out
        default: inCasePair = nil               // unknown value: never guess
        }

        let caseLevel = component(bytes[12])
        let left = component(bytes[13])
        let right = component(bytes[14])
        return AirPodsAdvertisementState(
            left: AirPodsComponentState(percentage: left.percentage, charging: left.charging,
                                        inCase: inCasePair?.left),
            right: AirPodsComponentState(percentage: right.percentage, charging: right.charging,
                                         inCase: inCasePair?.right),
            caseLevel: caseLevel,
            lidOpen: false,
            modelID: nil
        )
    }

    private static func component(_ byte: UInt8) -> AirPodsComponentState {
        guard byte != 0xFF else { return .absent }
        let level = Int(byte & 0x7F)
        guard level <= 100 else { return .absent }
        return AirPodsComponentState(percentage: level, charging: byte & 0x80 != 0)
    }
}

/// The advertisement's model ID is the product type, not a marketing name. This table is
/// only used for labels/help text; an unknown ID still yields a valid reading.
public enum AirPodsModel {
    /// Models that expose a single battery instead of left/right/case components.
    public static func usesSingleBattery(_ id: UInt16?) -> Bool {
        guard let id else { return false }
        switch id {
        case 0x0A20, 0x1F20, 0x0C20, 0x0620, 0x1720: return true
        default: return false
        }
    }

    public static func name(for id: UInt16) -> String? {
        switch id {
        case 0x0220: return "AirPods"
        case 0x0F20: return "AirPods (2nd generation)"
        case 0x1320: return "AirPods (3rd generation)"
        case 0x1920, 0x1B20: return "AirPods (4th generation)"
        case 0x0E20: return "AirPods Pro"
        case 0x1420, 0x2420: return "AirPods Pro (2nd generation)"
        case 0x2720: return "AirPods Pro (3rd generation)"
        case 0x0A20, 0x1F20: return "AirPods Max"
        case 0x0320: return "Powerbeats"
        case 0x0B20: return "Powerbeats Pro"
        case 0x0C20: return "Beats Solo Pro"
        case 0x1120: return "Beats Studio Buds"
        case 0x1020: return "Beats Flex"
        case 0x0520: return "BeatsX"
        case 0x0620: return "Beats Solo3"
        case 0x0920: return "Beats Studio3"
        case 0x1720: return "Beats Studio Pro"
        case 0x1220: return "Beats Fit Pro"
        case 0x1620: return "Beats Studio Buds+"
        default: return nil
        }
    }
}

/// One advertisement observation, keyed by the system's device name. AirPods randomise
/// their BLE address, so the name is the only stable cross-advertisement key.
public struct AirPodsAdvertisementReading: Equatable, Sendable {
    public let displayName: String
    public let state: AirPodsAdvertisementState
    public let lastSeen: Date

    public init(displayName: String, state: AirPodsAdvertisementState, lastSeen: Date) {
        self.displayName = displayName
        self.state = state
        self.lastSeen = lastSeen
    }
}
