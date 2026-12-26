import Foundation
import GameController

/// 2D normalized float axis pair (`[-1.0, 1.0]`, Apple `+Y = Up`).
public struct AxisPoint: Sendable, Equatable, Hashable, Codable {
    public let x: Float
    public let y: Float

    public static let zero = AxisPoint(x: 0, y: 0)

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }

    /// Apple's `GameController` reports `(0, 0)` when a touchpad finger is lifted.
    public var isTouchActive: Bool {
        x != 0 || y != 0
    }
}

/// 3D double vector for raw `GCMotion` readings.
public struct Vector3Double: Sendable, Equatable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let z: Double

    public static let zero = Vector3Double(x: 0, y: 0, z: 0)

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Cross-platform mirror of `GCDeviceBattery.State`.
public enum RawBatteryState: Sendable, Equatable, Hashable, Codable {
    case unknown
    case discharging
    case charging
    case full
}

/// Immutable snapshot of `GCDeviceBattery`.
public struct RawBatteryInput: Sendable, Equatable, Hashable, Codable {
    /// Normalized charge level (`0.0...1.0`), or negative when unknown.
    public let level: Float
    public let state: RawBatteryState

    public init(level: Float, state: RawBatteryState) {
        self.level = level
        self.state = state
    }
}

/// Immutable snapshot of `GCMotion` raw sensor channels.
public struct RawMotionInput: Sendable, Equatable, Hashable, Codable {
    /// Angular velocity in **radians/second** (`rotationRate`).
    public let rotationRateRadPerSec: Vector3Double
    /// Total linear acceleration including gravity in **G-units** (`acceleration`).
    public let accelerationG: Vector3Double

    public init(rotationRateRadPerSec: Vector3Double, accelerationG: Vector3Double) {
        self.rotationRateRadPerSec = rotationRateRadPerSec
        self.accelerationG = accelerationG
    }
}

/// Detected Apple `GCExtendedGamepad` subclass family.
public enum ControllerProfileKind: Sendable, Equatable, Hashable, Codable {
    case dualShock4
    case dualSense
    case extendedGeneric
}

/// Descriptive metadata for a connected physical controller.
public struct ControllerDeviceInfo: Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let name: String
    public let productCategory: String
    public let controllerType: ControllerType
    public let battery: BatteryStatus
    public let isAttachedToDevice: Bool
    public let supportsHaptics: Bool
    public let supportsMotion: Bool
    public let supportsAdaptiveTriggers: Bool

    public init(
        id: String,
        name: String,
        productCategory: String,
        controllerType: ControllerType,
        battery: BatteryStatus,
        isAttachedToDevice: Bool,
        supportsHaptics: Bool,
        supportsMotion: Bool,
        supportsAdaptiveTriggers: Bool
    ) {
        self.id = id
        self.name = name
        self.productCategory = productCategory
        self.controllerType = controllerType
        self.battery = battery
        self.isAttachedToDevice = isAttachedToDevice
        self.supportsHaptics = supportsHaptics
        self.supportsMotion = supportsMotion
        self.supportsAdaptiveTriggers = supportsAdaptiveTriggers
    }
}

/// Protocol abstracting raw Apple `GameController` inputs for deterministic unit testing
/// without requiring physical Bluetooth hardware.
public protocol GamepadInputSource: Sendable {
    var deviceId: String { get }
    var productCategory: String { get }
    var vendorName: String? { get }
    var profileKind: ControllerProfileKind { get }

    var dpadUp: Bool { get }
    var dpadDown: Bool { get }
    var dpadLeft: Bool { get }
    var dpadRight: Bool { get }

    /// Bottom face button (`Cross` on PlayStation).
    var buttonA: Bool { get }
    /// Right face button (`Circle` on PlayStation).
    var buttonB: Bool { get }
    /// Left face button (`Square` on PlayStation).
    var buttonX: Bool { get }
    /// Top face button (`Triangle` on PlayStation).
    var buttonY: Bool { get }

    var leftShoulder: Bool { get }
    var rightShoulder: Bool { get }
    var leftTrigger: Float { get }
    var rightTrigger: Float { get }
    var leftTriggerPressed: Bool { get }
    var rightTriggerPressed: Bool { get }

    var leftThumbstickButton: Bool { get }
    var rightThumbstickButton: Bool { get }
    var leftThumbstick: AxisPoint { get }
    var rightThumbstick: AxisPoint { get }

    /// Apple naming quirk: physical **Options** button maps to `buttonMenu`.
    var buttonMenu: Bool { get }
    /// Apple naming quirk: physical **Share (DS4) / Create (DS5)** maps to `buttonOptions`.
    var buttonOptions: Bool { get }
    /// Physical **PS Button**.
    var buttonHome: Bool { get }
    /// Physical **Touchpad Click**.
    var touchpadButton: Bool { get }

    var touchpadPrimary: AxisPoint { get }
    var touchpadSecondary: AxisPoint { get }

    var motion: RawMotionInput? { get }
    var battery: RawBatteryInput? { get }
}

/// Tracks 7-bit rising-edge touch IDs (`0...127`) for DualShock 4 / DualSense 2-finger touchpads.
public struct TouchTrackingState: Sendable, Equatable {
    public private(set) var primaryActive: Bool = false
    public private(set) var primaryId: UInt8 = 0
    public private(set) var secondaryActive: Bool = false
    public private(set) var secondaryId: UInt8 = 0
    private var nextId: UInt8 = 0

    public init() {}

    public mutating func updatePrimary(active: Bool) -> UInt8 {
        if active && !primaryActive {
            primaryId = allocateNextId()
        }
        primaryActive = active
        return primaryActive ? primaryId : 0
    }

    public mutating func updateSecondary(active: Bool) -> UInt8 {
        if active && !secondaryActive {
            secondaryId = allocateNextId()
        }
        secondaryActive = active
        return secondaryActive ? secondaryId : 0
    }

    public mutating func reset() {
        primaryActive = false
        primaryId = 0
        secondaryActive = false
        secondaryId = 0
    }

    private mutating func allocateNextId() -> UInt8 {
        let id = nextId
        nextId = (nextId &+ 1) & ControllerConstants.touchTrackingIdMask
        return id
    }
}

/// Pure, thread-safe mapper transforming `GamepadInputSource` readings into canonical
/// `NormalizedSnapshot` values matching the 52-byte PlayStation wire specification.
public final class GameControllerMapper: @unchecked Sendable {
    private let lock = NSLock()
    private var touchStates: [String: TouchTrackingState] = [:]

    public init() {}

    /// Maps a `GamepadInputSource` into a `NormalizedSnapshot`, maintaining per-device touch IDs.
    public func map(
        source: any GamepadInputSource,
        sequenceNumber: UInt32,
        timestampUs: UInt64,
        msgType: ControllerMessageType = .inputFrame
    ) -> NormalizedSnapshot {
        lock.lock()
        var tracking = touchStates[source.deviceId] ?? TouchTrackingState()
        let snapshot = Self.map(
            source: source,
            sequenceNumber: sequenceNumber,
            timestampUs: timestampUs,
            touchTracking: &tracking,
            msgType: msgType
        )
        touchStates[source.deviceId] = tracking
        lock.unlock()
        return snapshot
    }

    /// Clears cached touch-tracking state for a disconnected device.
    public func resetDevice(id: String) {
        lock.lock()
        touchStates.removeValue(forKey: id)
        lock.unlock()
    }

    /// Pure stateless mapping entry point using an explicit caller-owned `TouchTrackingState`.
    public static func map(
        source: any GamepadInputSource,
        sequenceNumber: UInt32,
        timestampUs: UInt64,
        touchTracking: inout TouchTrackingState,
        msgType: ControllerMessageType = .inputFrame
    ) -> NormalizedSnapshot {
        let controllerType = classifyControllerType(
            productCategory: source.productCategory,
            vendorName: source.vendorName,
            profileKind: source.profileKind
        )

        let l2 = mapTrigger(source.leftTrigger)
        let r2 = mapTrigger(source.rightTrigger)

        var buttons = ControllerButtons.none
        if source.dpadUp { buttons.insert(.dpadUp) }
        if source.dpadDown { buttons.insert(.dpadDown) }
        if source.dpadLeft { buttons.insert(.dpadLeft) }
        if source.dpadRight { buttons.insert(.dpadRight) }

        if source.buttonA { buttons.insert(.cross) }
        if source.buttonB { buttons.insert(.circle) }
        if source.buttonX { buttons.insert(.square) }
        if source.buttonY { buttons.insert(.triangle) }

        if source.leftShoulder { buttons.insert(.l1) }
        if source.rightShoulder { buttons.insert(.r1) }

        if source.leftTriggerPressed || source.leftTrigger >= ControllerConstants.triggerDigitalThreshold {
            buttons.insert(.l2Digital)
        }
        if source.rightTriggerPressed || source.rightTrigger >= ControllerConstants.triggerDigitalThreshold {
            buttons.insert(.r2Digital)
        }

        if source.leftThumbstickButton { buttons.insert(.l3) }
        if source.rightThumbstickButton { buttons.insert(.r3) }

        // Exact Apple -> PlayStation semantic mapping (§1.2 of docs/01-feasibility-and-limitations.md)
        if source.buttonMenu { buttons.insert(.options) }
        if source.buttonOptions { buttons.insert(.shareCreate) }
        if source.buttonHome { buttons.insert(.psHome) }
        if source.touchpadButton { buttons.insert(.touchpadClick) }

        let cleanedButtons = NormalizedSnapshot.cleanSOCD(buttons)

        let maxY = controllerType.touchpadMaxY
        let primaryActive = source.touchpadPrimary.isTouchActive
        let primaryId = touchTracking.updatePrimary(active: primaryActive)
        let touch0 = mapTouchpad(
            point: source.touchpadPrimary,
            maxY: maxY,
            active: primaryActive,
            trackingId: primaryId
        )

        let secondaryActive = source.touchpadSecondary.isTouchActive
        let secondaryId = touchTracking.updateSecondary(active: secondaryActive)
        let touch1 = mapTouchpad(
            point: source.touchpadSecondary,
            maxY: maxY,
            active: secondaryActive,
            trackingId: secondaryId
        )

        let gyro: Vector3Int16
        let accel: Vector3Int16
        if let motion = source.motion {
            gyro = Vector3Int16(
                x: mapGyroAxis(radPerSec: motion.rotationRateRadPerSec.x),
                y: mapGyroAxis(radPerSec: motion.rotationRateRadPerSec.y),
                z: mapGyroAxis(radPerSec: motion.rotationRateRadPerSec.z)
            )
            accel = Vector3Int16(
                x: mapAccelAxis(g: motion.accelerationG.x),
                y: mapAccelAxis(g: motion.accelerationG.y),
                z: mapAccelAxis(g: motion.accelerationG.z)
            )
        } else {
            gyro = .zero
            accel = .neutralAccel
        }

        let battery = mapBattery(source.battery)

        return NormalizedSnapshot(
            msgType: msgType,
            sequenceNumber: sequenceNumber,
            timestampUs: timestampUs,
            buttons: cleanedButtons,
            leftStickX: mapStickX(source.leftThumbstick.x),
            leftStickY: mapStickY(source.leftThumbstick.y),
            rightStickX: mapStickX(source.rightThumbstick.x),
            rightStickY: mapStickY(source.rightThumbstick.y),
            l2Trigger: l2,
            r2Trigger: r2,
            touch0: touch0,
            touch1: touch1,
            gyro: gyro,
            accel: accel,
            controllerType: controllerType,
            battery: battery
        )
    }

    // MARK: - Classification & Math Helpers

    /// Classifies PlayStation model type from Apple `productCategory`, `vendorName`, and profile subclass.
    /// Note: Apple's `GameController` does not expose raw USB PID (`05C4` vs `09CC`), so DualShock 4
    /// defaults to `.dualShock4V2`.
    public static func classifyControllerType(
        productCategory: String,
        vendorName: String?,
        profileKind: ControllerProfileKind
    ) -> ControllerType {
        let combined = "\(productCategory) \(vendorName ?? "")".lowercased()
        if combined.contains("dualsense edge") {
            return .dualSenseEdge
        }
        switch profileKind {
        case .dualSense:
            return .dualSense
        case .dualShock4:
            return .dualShock4V2
        case .extendedGeneric:
            if combined.contains("dualsense") {
                return .dualSense
            }
            if combined.contains("dualshock") {
                return .dualShock4V2
            }
            return .genericTest
        }
    }

    /// Maps Apple stick X (`-1.0` left ... `+1.0` right) to `[-32767, +32767]`.
    public static func mapStickX(_ appleX: Float) -> Int16 {
        guard appleX.isFinite else { return 0 }
        let clamped = max(-1.0, min(1.0, Double(appleX)))
        let scaled = (clamped * Double(ControllerConstants.stickMax)).rounded()
        return Int16(max(Double(ControllerConstants.stickMin), min(Double(ControllerConstants.stickMax), scaled)))
    }

    /// Maps Apple stick Y (`+1.0` Up ... `-1.0` Down) to PlayStation HID polarity (`-32767` Up ... `+32767` Down).
    public static func mapStickY(_ appleY: Float) -> Int16 {
        guard appleY.isFinite else { return 0 }
        let clamped = max(-1.0, min(1.0, Double(appleY)))
        let inverted = -clamped
        let scaled = (inverted * Double(ControllerConstants.stickMax)).rounded()
        let result = Int16(max(Double(ControllerConstants.stickMin), min(Double(ControllerConstants.stickMax), scaled)))
        return result == 0 ? 0 : result
    }

    /// Maps Apple analog trigger (`0.0...1.0`) to `UInt8` (`0...255`).
    public static func mapTrigger(_ appleValue: Float) -> UInt8 {
        guard appleValue.isFinite else { return 0 }
        let clamped = max(0.0, min(1.0, Double(appleValue)))
        return UInt8(clamping: Int((clamped * 255.0).rounded()))
    }

    /// Maps Apple touchpad coordinates (`[-1, 1]`, `+Y = Up`) into PlayStation 12-bit top-left origin space:
    /// `x_ps = ((x_apple + 1) / 2) * maxX`
    /// `y_ps = (1 - (y_apple + 1) / 2) * maxY`
    public static func mapTouchpad(
        point: AxisPoint,
        maxY: Int,
        active: Bool,
        trackingId: UInt8
    ) -> TouchPoint {
        guard active else { return .inactive }
        let safeX = point.x.isFinite ? max(-1.0, min(1.0, Double(point.x))) : 0.0
        let safeY = point.y.isFinite ? max(-1.0, min(1.0, Double(point.y))) : 0.0
        let xNorm = (safeX + 1.0) / 2.0
        let yNorm = 1.0 - (safeY + 1.0) / 2.0
        let xPS = Int((xNorm * Double(ControllerConstants.touchpadMaxX)).rounded())
        let yPS = Int((yNorm * Double(maxY)).rounded())
        let clampedX = UInt16(max(0, min(ControllerConstants.touchpadMaxX, xPS)))
        let clampedY = UInt16(max(0, min(maxY, yPS)))
        return TouchPoint(active: true, trackingId: trackingId, x: clampedX, y: clampedY)
    }

    /// Converts gyroscope angular velocity from radians/sec to `±2000 deg/s` scaled `Int16`.
    public static func mapGyroAxis(radPerSec: Double) -> Int16 {
        guard radPerSec.isFinite else { return 0 }
        let degPerSec = radPerSec * ControllerConstants.radiansToDegrees
        let scaled = (degPerSec / ControllerConstants.gyroFullScaleDegPerSec * Double(ControllerConstants.stickMax)).rounded()
        return Int16(max(Double(ControllerConstants.stickMin), min(Double(ControllerConstants.stickMax), scaled)))
    }

    /// Converts linear acceleration from G-units to `±8.0 G` scaled `Int16`.
    public static func mapAccelAxis(g: Double) -> Int16 {
        guard g.isFinite else { return 0 }
        let scaled = (g / ControllerConstants.accelFullScaleG * Double(ControllerConstants.stickMax)).rounded()
        return Int16(max(Double(ControllerConstants.stickMin), min(Double(ControllerConstants.stickMax), scaled)))
    }

    /// Converts Apple `GCDeviceBattery` readings into PlayStation wire `BatteryStatus`.
    public static func mapBattery(_ input: RawBatteryInput?) -> BatteryStatus {
        guard let input else { return .unknown }
        let isCharging = (input.state == .charging || input.state == .full)
        if input.state == .unknown || !input.level.isFinite || input.level < 0 {
            return BatteryStatus(percent: ControllerConstants.batteryUnknown, isCharging: isCharging)
        }
        let clamped = max(0.0, min(1.0, Double(input.level)))
        let percent = UInt8(clamping: Int((clamped * 100.0).rounded()))
        return BatteryStatus(percent: percent, isCharging: isCharging)
    }
}

// MARK: - Concrete Apple GameController Adapter

/// Value-type `Sendable` snapshot adapter wrapping a real `GCController` (`GCDualShockGamepad`,
/// `GCDualSenseGamepad`, `GCMotion`, `GCDeviceBattery`).
public struct GCControllerInputAdapter: GamepadInputSource, Sendable {
    public let deviceId: String
    public let productCategory: String
    public let vendorName: String?
    public let profileKind: ControllerProfileKind

    public let dpadUp: Bool
    public let dpadDown: Bool
    public let dpadLeft: Bool
    public let dpadRight: Bool

    public let buttonA: Bool
    public let buttonB: Bool
    public let buttonX: Bool
    public let buttonY: Bool

    public let leftShoulder: Bool
    public let rightShoulder: Bool
    public let leftTrigger: Float
    public let rightTrigger: Float
    public let leftTriggerPressed: Bool
    public let rightTriggerPressed: Bool

    public let leftThumbstickButton: Bool
    public let rightThumbstickButton: Bool
    public let leftThumbstick: AxisPoint
    public let rightThumbstick: AxisPoint

    public let buttonMenu: Bool
    public let buttonOptions: Bool
    public let buttonHome: Bool
    public let touchpadButton: Bool

    public let touchpadPrimary: AxisPoint
    public let touchpadSecondary: AxisPoint

    public let motion: RawMotionInput?
    public let battery: RawBatteryInput?

    /// Atomically captures the current state of a live `GCController`.
    public init?(controller: GCController, deviceId: String) {
        guard let extended = controller.extendedGamepad?.capture() else {
            return nil
        }

        self.deviceId = deviceId
        self.productCategory = controller.productCategory
        self.vendorName = controller.vendorName

        if let dualSense = extended as? GCDualSenseGamepad {
            self.profileKind = .dualSense
            self.touchpadButton = dualSense.touchpadButton.isPressed
            self.touchpadPrimary = AxisPoint(x: dualSense.touchpadPrimary.xAxis.value, y: dualSense.touchpadPrimary.yAxis.value)
            self.touchpadSecondary = AxisPoint(x: dualSense.touchpadSecondary.xAxis.value, y: dualSense.touchpadSecondary.yAxis.value)
        } else if let dualShock = extended as? GCDualShockGamepad {
            self.profileKind = .dualShock4
            self.touchpadButton = dualShock.touchpadButton.isPressed
            self.touchpadPrimary = AxisPoint(x: dualShock.touchpadPrimary.xAxis.value, y: dualShock.touchpadPrimary.yAxis.value)
            self.touchpadSecondary = AxisPoint(x: dualShock.touchpadSecondary.xAxis.value, y: dualShock.touchpadSecondary.yAxis.value)
        } else {
            self.profileKind = .extendedGeneric
            self.touchpadButton = false
            self.touchpadPrimary = .zero
            self.touchpadSecondary = .zero
        }

        self.dpadUp = extended.dpad.up.isPressed
        self.dpadDown = extended.dpad.down.isPressed
        self.dpadLeft = extended.dpad.left.isPressed
        self.dpadRight = extended.dpad.right.isPressed

        self.buttonA = extended.buttonA.isPressed
        self.buttonB = extended.buttonB.isPressed
        self.buttonX = extended.buttonX.isPressed
        self.buttonY = extended.buttonY.isPressed

        self.leftShoulder = extended.leftShoulder.isPressed
        self.rightShoulder = extended.rightShoulder.isPressed
        self.leftTrigger = extended.leftTrigger.value
        self.rightTrigger = extended.rightTrigger.value
        self.leftTriggerPressed = extended.leftTrigger.isPressed
        self.rightTriggerPressed = extended.rightTrigger.isPressed

        self.leftThumbstickButton = extended.leftThumbstickButton?.isPressed ?? false
        self.rightThumbstickButton = extended.rightThumbstickButton?.isPressed ?? false
        self.leftThumbstick = AxisPoint(x: extended.leftThumbstick.xAxis.value, y: extended.leftThumbstick.yAxis.value)
        self.rightThumbstick = AxisPoint(x: extended.rightThumbstick.xAxis.value, y: extended.rightThumbstick.yAxis.value)

        self.buttonMenu = extended.buttonMenu.isPressed
        self.buttonOptions = extended.buttonOptions?.isPressed ?? false
        self.buttonHome = extended.buttonHome?.isPressed ?? false

        if let gcMotion = controller.motion {
            self.motion = RawMotionInput(
                rotationRateRadPerSec: Vector3Double(
                    x: gcMotion.rotationRate.x,
                    y: gcMotion.rotationRate.y,
                    z: gcMotion.rotationRate.z
                ),
                accelerationG: Vector3Double(
                    x: gcMotion.acceleration.x,
                    y: gcMotion.acceleration.y,
                    z: gcMotion.acceleration.z
                )
            )
        } else {
            self.motion = nil
        }

        if let gcBattery = controller.battery {
            self.battery = RawBatteryInput(
                level: gcBattery.batteryLevel,
                state: Self.convertBatteryState(gcBattery.batteryState)
            )
        } else {
            self.battery = nil
        }
    }

    /// Enables onboard IMU sensors when `sensorsRequireManualActivation` is true (DS4 / DualSense).
    public static func activateMotionIfNeeded(for controller: GCController) {
        guard let motion = controller.motion else { return }
        if motion.sensorsRequireManualActivation {
            motion.sensorsActive = true
        }
    }

    /// Powers down onboard IMU sensors when idle or disconnected to preserve battery life.
    public static func deactivateMotion(for controller: GCController) {
        guard let motion = controller.motion else { return }
        if motion.sensorsRequireManualActivation {
            motion.sensorsActive = false
        }
    }

    /// Requests that iOS/macOS deliver PS Home, Options, and Share/Create presses directly to the app.
    public static func disableSystemGestures(for controller: GCController) {
        guard let extended = controller.extendedGamepad else { return }
        extended.buttonHome?.preferredSystemGestureState = .disabled
        extended.buttonMenu.preferredSystemGestureState = .disabled
        extended.buttonOptions?.preferredSystemGestureState = .disabled
    }

    /// Builds `ControllerDeviceInfo` metadata from a live `GCController`.
    public static func deviceInfo(for controller: GCController, id: String) -> ControllerDeviceInfo {
        let profileKind: ControllerProfileKind
        let supportsAdaptiveTriggers: Bool
        if controller.extendedGamepad is GCDualSenseGamepad {
            profileKind = .dualSense
            supportsAdaptiveTriggers = true
        } else if controller.extendedGamepad is GCDualShockGamepad {
            profileKind = .dualShock4
            supportsAdaptiveTriggers = false
        } else {
            profileKind = .extendedGeneric
            supportsAdaptiveTriggers = false
        }

        let modelType = GameControllerMapper.classifyControllerType(
            productCategory: controller.productCategory,
            vendorName: controller.vendorName,
            profileKind: profileKind
        )

        let rawBattery: RawBatteryInput? = controller.battery.map {
            RawBatteryInput(level: $0.batteryLevel, state: convertBatteryState($0.batteryState))
        }

        let supportsHaptics: Bool
        #if canImport(CoreHaptics)
        supportsHaptics = controller.haptics != nil
        #else
        supportsHaptics = false
        #endif

        return ControllerDeviceInfo(
            id: id,
            name: controller.vendorName ?? modelType.displayName,
            productCategory: controller.productCategory,
            controllerType: modelType,
            battery: GameControllerMapper.mapBattery(rawBattery),
            isAttachedToDevice: controller.isAttachedToDevice,
            supportsHaptics: supportsHaptics,
            supportsMotion: controller.motion != nil,
            supportsAdaptiveTriggers: supportsAdaptiveTriggers
        )
    }

    public static func convertBatteryState(_ state: GCDeviceBattery.State) -> RawBatteryState {
        switch state {
        case .discharging:
            return .discharging
        case .charging:
            return .charging
        case .full:
            return .full
        case .unknown:
            return .unknown
        @unknown default:
            return .unknown
        }
    }
}
