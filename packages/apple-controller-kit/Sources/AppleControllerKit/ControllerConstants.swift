import Foundation

/// Protocol constants mirroring `docs/02-system-architecture-and-mvp.md` §3.2 exactly.
public enum ControllerConstants {
    /// Magic header tag for `ControllerInputFrame` (`0x5053`, bytes `0x53, 0x50` in little-endian).
    public static let magicInput: UInt16 = 0x5053

    /// Wire protocol version.
    public static let protocolVersion: UInt8 = 0x01

    /// Fixed plaintext byte size of a `ControllerInputFrame`.
    public static let inputFrameByteCount: Int = 52

    /// PlayStation touchpad horizontal resolution max coordinate (`0...1919`, 1920 px wide).
    public static let touchpadMaxX: Int = 1919

    /// DualShock 4 touchpad vertical resolution max coordinate (`0...941`, 942 px tall).
    public static let touchpadMaxYDS4: Int = 941

    /// DualSense / DualSense Edge touchpad vertical resolution max coordinate (`0...1079`, 1080 px tall).
    public static let touchpadMaxYDualSense: Int = 1079

    /// Maximum positive normalized stick value.
    public static let stickMax: Int16 = 32767

    /// Minimum allowed normalized stick value (`-32768` is forbidden and clamped to `-32767`).
    public static let stickMin: Int16 = -32767

    /// Full-scale gyroscope angular velocity in degrees/second (`±2000 deg/s` -> `±32767`).
    public static let gyroFullScaleDegPerSec: Double = 2000.0

    /// Full-scale linear acceleration in G-units (`±8.0 G` -> `±32767`).
    public static let accelFullScaleG: Double = 8.0

    /// Neutral rest acceleration Y component (`+1.0 G` = `round(32767 / 8)` = `+4096`).
    public static let accelRestOneG: Int16 = 4096

    /// Conversion factor from radians/second to degrees/second.
    public static let radiansToDegrees: Double = 180.0 / Double.pi

    /// Analog trigger threshold (`0.0...1.0`) for setting `BTN_L2_DIGITAL` / `BTN_R2_DIGITAL`.
    public static let triggerDigitalThreshold: Float = 0.5

    /// Battery percent sentinel representing an unknown/unavailable battery reading (`127`).
    public static let batteryUnknown: UInt8 = 0x7F

    /// Bit 7 of `batteryStatus` indicating charging or wired power.
    public static let batteryChargingMask: UInt8 = 0x80

    /// Bits 6..0 mask for battery percentage (`0...100` or `0x7F`).
    public static let batteryPercentMask: UInt8 = 0x7F

    /// Bits 22..0 mask for all defined PlayStation controller buttons.
    public static let activeButtonMask: UInt32 = 0x007F_FFFF

    /// Bits 31..23 reserved mask — must always be zero on the wire.
    public static let reservedButtonMask: UInt32 = 0xFF80_0000

    /// Bit 7 mask for touchpad contact active status inside `touch0StatusId` / `touch1StatusId`.
    public static let touchActiveMask: UInt8 = 0x80

    /// Bits 6..0 mask for 7-bit touch tracking ID.
    public static let touchTrackingIdMask: UInt8 = 0x7F
}

/// Wire message type for 52-byte controller input packets (§3.1).
public enum ControllerMessageType: UInt8, Sendable, Equatable, Hashable, Codable {
    /// Real-time physical DualShock 4 / DualSense input snapshot (`0x01`).
    case inputFrame = 0x01

    /// Periodic idle keepalive frame preventing the 120 ms bridge watchdog trip (`0x02`).
    case inputKeepalive = 0x02
}

/// 23-bit digital button bitmask for `ControllerInputFrame` offset `16..19` (§3.2).
public struct ControllerButtons: OptionSet, Sendable, Equatable, Hashable, Codable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let dpadUp          = ControllerButtons(rawValue: 0x0000_0001) // Bit 0
    public static let dpadDown        = ControllerButtons(rawValue: 0x0000_0002) // Bit 1
    public static let dpadLeft        = ControllerButtons(rawValue: 0x0000_0004) // Bit 2
    public static let dpadRight       = ControllerButtons(rawValue: 0x0000_0008) // Bit 3
    public static let cross           = ControllerButtons(rawValue: 0x0000_0010) // Bit 4
    public static let circle          = ControllerButtons(rawValue: 0x0000_0020) // Bit 5
    public static let square          = ControllerButtons(rawValue: 0x0000_0040) // Bit 6
    public static let triangle        = ControllerButtons(rawValue: 0x0000_0080) // Bit 7
    public static let l1              = ControllerButtons(rawValue: 0x0000_0100) // Bit 8
    public static let r1              = ControllerButtons(rawValue: 0x0000_0200) // Bit 9
    public static let l2Digital       = ControllerButtons(rawValue: 0x0000_0400) // Bit 10
    public static let r2Digital       = ControllerButtons(rawValue: 0x0000_0800) // Bit 11
    public static let l3              = ControllerButtons(rawValue: 0x0000_1000) // Bit 12
    public static let r3              = ControllerButtons(rawValue: 0x0000_2000) // Bit 13
    public static let options         = ControllerButtons(rawValue: 0x0000_4000) // Bit 14
    public static let shareCreate     = ControllerButtons(rawValue: 0x0000_8000) // Bit 15
    public static let psHome          = ControllerButtons(rawValue: 0x0001_0000) // Bit 16
    public static let touchpadClick   = ControllerButtons(rawValue: 0x0002_0000) // Bit 17
    public static let micMute         = ControllerButtons(rawValue: 0x0004_0000) // Bit 18
    public static let edgeFnLeft      = ControllerButtons(rawValue: 0x0008_0000) // Bit 19
    public static let edgeFnRight     = ControllerButtons(rawValue: 0x0010_0000) // Bit 20
    public static let edgePaddleLeft  = ControllerButtons(rawValue: 0x0020_0000) // Bit 21
    public static let edgePaddleRight = ControllerButtons(rawValue: 0x0040_0000) // Bit 22

    public static let none = ControllerButtons([])
}

/// PlayStation controller hardware type enum for offset `50` (§3.2).
public enum ControllerType: UInt8, Sendable, Equatable, Hashable, CaseIterable, Codable {
    /// DualShock 4 v1 (`054c:05c4`).
    case dualShock4V1 = 0x01

    /// DualShock 4 v2 (`054c:09cc`).
    case dualShock4V2 = 0x02

    /// DualSense (`054c:0ce6`).
    case dualSense = 0x03

    /// DualSense Edge (`054c:0df2`).
    case dualSenseEdge = 0x04

    /// Generic / test gamepad (`0x0F`).
    case genericTest = 0x0F

    /// Native maximum Y coordinate for this controller's capacitive touchpad.
    public var touchpadMaxY: Int {
        switch self {
        case .dualShock4V1, .dualShock4V2:
            return ControllerConstants.touchpadMaxYDS4
        case .dualSense, .dualSenseEdge, .genericTest:
            return ControllerConstants.touchpadMaxYDualSense
        }
    }

    /// Human-readable model name suitable for UI telemetry.
    public var displayName: String {
        switch self {
        case .dualShock4V1:
            return "DualShock 4 (v1)"
        case .dualShock4V2:
            return "DualShock 4 (v2)"
        case .dualSense:
            return "DualSense"
        case .dualSenseEdge:
            return "DualSense Edge"
        case .genericTest:
            return "Generic Gamepad"
        }
    }
}

/// Validation errors thrown when decoding or verifying a 52-byte `ControllerInputFrame`.
public enum ControllerCodecError: Error, Sendable, Equatable, CustomStringConvertible {
    case invalidLength(expected: Int, actual: Int)
    case invalidMagic(UInt16)
    case unsupportedVersion(UInt8)
    case invalidMessageType(UInt8)
    case reservedButtonsSet(UInt32)
    case stickOutOfRange(axis: String, value: Int16)
    case touchOutOfRange(finger: Int, x: Int, y: Int, maxX: Int, maxY: Int)
    case inactiveTouchNonZero(finger: Int, x: Int, y: Int)
    case invalidControllerType(UInt8)
    case invalidBatteryValue(UInt8)

    public var description: String {
        switch self {
        case let .invalidLength(expected, actual):
            return "Invalid frame length: expected \(expected) bytes, got \(actual)"
        case let .invalidMagic(magic):
            return String(format: "Invalid magic: 0x%04X (expected 0x5053)", magic)
        case let .unsupportedVersion(version):
            return String(format: "Unsupported protocol version: 0x%02X", version)
        case let .invalidMessageType(msgType):
            return String(format: "Invalid input message type: 0x%02X", msgType)
        case let .reservedButtonsSet(bits):
            return String(format: "Reserved button bits set: 0x%08X", bits)
        case let .stickOutOfRange(axis, value):
            return "Stick axis \(axis) out of allowed range [-32767, 32767]: \(value)"
        case let .touchOutOfRange(finger, x, y, maxX, maxY):
            return "Touch \(finger) coordinate (\(x), \(y)) exceeds max (\(maxX), \(maxY))"
        case let .inactiveTouchNonZero(finger, x, y):
            return "Inactive touch \(finger) must have zero coordinates, got (\(x), \(y))"
        case let .invalidControllerType(raw):
            return String(format: "Unknown controllerType: 0x%02X", raw)
        case let .invalidBatteryValue(raw):
            return "Invalid battery percent value: \(raw) (expected 0...100 or 127)"
        }
    }
}
