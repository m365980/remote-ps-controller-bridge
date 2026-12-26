import Foundation

/// Single capacitive touchpad contact encoded in Sony HID 12-bit packed format.
public struct TouchPoint: Sendable, Equatable, Hashable, Codable {
    public let active: Bool
    /// 7-bit touch tracking identifier (`0x00...0x7F`).
    public let trackingId: UInt8
    /// Horizontal coordinate (`0...1919`).
    public let x: UInt16
    /// Vertical coordinate (`0...941` DS4 / `0...1079` DualSense).
    public let y: UInt16

    public static let inactive = TouchPoint(active: false, trackingId: 0, x: 0, y: 0)

    public init(active: Bool, trackingId: UInt8, x: UInt16, y: UInt16) {
        self.active = active
        self.trackingId = trackingId & ControllerConstants.touchTrackingIdMask
        self.x = x
        self.y = y
    }

    /// Packed status + ID byte (`bit 7 = active`, `bits 6..0 = trackingId`).
    public var statusIdByte: UInt8 {
        (active ? ControllerConstants.touchActiveMask : 0x00) | (trackingId & ControllerConstants.touchTrackingIdMask)
    }

    /// Encodes this touch point into 4 wire bytes: `[statusId, X_lo, (Y_lo << 4) | X_hi, Y_hi]`.
    internal func write(into bytes: inout [UInt8], at offset: Int, maxY: Int) {
        bytes[offset] = statusIdByte
        guard active else {
            bytes[offset + 1] = 0
            bytes[offset + 2] = 0
            bytes[offset + 3] = 0
            return
        }
        let clampedX = min(Int(x), ControllerConstants.touchpadMaxX)
        let clampedY = min(Int(y), maxY)
        bytes[offset + 1] = UInt8(clampedX & 0xFF)
        bytes[offset + 2] = UInt8(((clampedX >> 8) & 0x0F) | ((clampedY & 0x0F) << 4))
        bytes[offset + 3] = UInt8((clampedY >> 4) & 0xFF)
    }

    /// Decodes and validates 4 wire bytes into a `TouchPoint`.
    internal static func decode(bytes: UnsafeRawBufferPointer, at offset: Int, finger: Int) throws -> TouchPoint {
        let statusId = bytes[offset]
        let active = (statusId & ControllerConstants.touchActiveMask) != 0
        let trackingId = statusId & ControllerConstants.touchTrackingIdMask
        let b0 = bytes[offset + 1]
        let b1 = bytes[offset + 2]
        let b2 = bytes[offset + 3]
        let x = UInt16(b0) | (UInt16(b1 & 0x0F) << 8)
        let y = UInt16(b1 >> 4) | (UInt16(b2) << 4)

        if !active {
            if x != 0 || y != 0 {
                throw ControllerCodecError.inactiveTouchNonZero(finger: finger, x: Int(x), y: Int(y))
            }
            return TouchPoint(active: false, trackingId: trackingId, x: 0, y: 0)
        }

        if Int(x) > ControllerConstants.touchpadMaxX || Int(y) > ControllerConstants.touchpadMaxYDualSense {
            throw ControllerCodecError.touchOutOfRange(
                finger: finger,
                x: Int(x),
                y: Int(y),
                maxX: ControllerConstants.touchpadMaxX,
                maxY: ControllerConstants.touchpadMaxYDualSense
            )
        }

        return TouchPoint(active: true, trackingId: trackingId, x: x, y: y)
    }
}

/// 3-axis signed 16-bit vector for IMU gyroscope and accelerometer telemetry.
public struct Vector3Int16: Sendable, Equatable, Hashable, Codable {
    public let x: Int16
    public let y: Int16
    public let z: Int16

    public static let zero = Vector3Int16(x: 0, y: 0, z: 0)
    public static let neutralAccel = Vector3Int16(x: 0, y: ControllerConstants.accelRestOneG, z: 0)

    public init(x: Int16, y: Int16, z: Int16) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Controller battery charge percentage and charging indicator packed into offset `51`.
public struct BatteryStatus: Sendable, Equatable, Hashable, Codable {
    /// Percentage `0...100`, or `0x7F` (`127`) when unknown.
    public let percent: UInt8
    /// `true` when charging or connected via wired USB power.
    public let isCharging: Bool

    public static let unknown = BatteryStatus(percent: ControllerConstants.batteryUnknown, isCharging: false)

    public init(percent: UInt8, isCharging: Bool) {
        if percent == ControllerConstants.batteryUnknown || percent > 100 {
            self.percent = percent == ControllerConstants.batteryUnknown ? ControllerConstants.batteryUnknown : 100
        } else {
            self.percent = percent
        }
        self.isCharging = isCharging
    }

    /// Packed wire byte: bit 7 = charging, bits 6..0 = `0...100` or `0x7F`.
    public var encodedByte: UInt8 {
        (isCharging ? ControllerConstants.batteryChargingMask : 0x00) | (percent & ControllerConstants.batteryPercentMask)
    }

    /// Decodes and validates a wire `batteryStatus` byte.
    public static func decode(byte: UInt8) throws -> BatteryStatus {
        let isCharging = (byte & ControllerConstants.batteryChargingMask) != 0
        let rawPercent = byte & ControllerConstants.batteryPercentMask
        guard rawPercent <= 100 || rawPercent == ControllerConstants.batteryUnknown else {
            throw ControllerCodecError.invalidBatteryValue(rawPercent)
        }
        return BatteryStatus(percent: rawPercent, isCharging: isCharging)
    }
}

/// Immutable, `Sendable` normalized PlayStation controller snapshot matching the 52-byte
/// little-endian `ControllerInputFrame` wire format (`docs/02-system-architecture-and-mvp.md` §3.2).
public struct NormalizedSnapshot: Sendable, Equatable, Hashable {
    public let msgType: ControllerMessageType
    public let sequenceNumber: UInt32
    public let timestampUs: UInt64
    public let buttons: ControllerButtons
    public let leftStickX: Int16
    public let leftStickY: Int16
    public let rightStickX: Int16
    public let rightStickY: Int16
    public let l2Trigger: UInt8
    public let r2Trigger: UInt8
    public let touch0: TouchPoint
    public let touch1: TouchPoint
    public let gyro: Vector3Int16
    public let accel: Vector3Int16
    public let controllerType: ControllerType
    public let battery: BatteryStatus

    public init(
        msgType: ControllerMessageType = .inputFrame,
        sequenceNumber: UInt32,
        timestampUs: UInt64,
        buttons: ControllerButtons = .none,
        leftStickX: Int16 = 0,
        leftStickY: Int16 = 0,
        rightStickX: Int16 = 0,
        rightStickY: Int16 = 0,
        l2Trigger: UInt8 = 0,
        r2Trigger: UInt8 = 0,
        touch0: TouchPoint = .inactive,
        touch1: TouchPoint = .inactive,
        gyro: Vector3Int16 = .zero,
        accel: Vector3Int16 = .neutralAccel,
        controllerType: ControllerType = .dualSense,
        battery: BatteryStatus = .unknown
    ) {
        self.msgType = msgType
        self.sequenceNumber = sequenceNumber
        self.timestampUs = timestampUs
        self.buttons = buttons
        self.leftStickX = leftStickX
        self.leftStickY = leftStickY
        self.rightStickX = rightStickX
        self.rightStickY = rightStickY
        self.l2Trigger = l2Trigger
        self.r2Trigger = r2Trigger
        self.touch0 = touch0
        self.touch1 = touch1
        self.gyro = gyro
        self.accel = accel
        self.controllerType = controllerType
        self.battery = battery
    }

    /// Returns a neutral zero-state snapshot safe for watchdog reset or disconnect cleanup.
    public static func neutral(
        controllerType: ControllerType = .dualSense,
        sequenceNumber: UInt32 = 0,
        timestampUs: UInt64 = 0,
        battery: BatteryStatus = .unknown,
        msgType: ControllerMessageType = .inputFrame
    ) -> NormalizedSnapshot {
        NormalizedSnapshot(
            msgType: msgType,
            sequenceNumber: sequenceNumber,
            timestampUs: timestampUs,
            buttons: .none,
            leftStickX: 0,
            leftStickY: 0,
            rightStickX: 0,
            rightStickY: 0,
            l2Trigger: 0,
            r2Trigger: 0,
            touch0: .inactive,
            touch1: .inactive,
            gyro: .zero,
            accel: .neutralAccel,
            controllerType: controllerType,
            battery: battery
        )
    }

    /// Applies Simultaneous Opposite Cardinal Directions (SOCD) neutral cleaning to D-pad bits
    /// and clears reserved bits `23..31`.
    public static func cleanSOCD(_ buttons: ControllerButtons) -> ControllerButtons {
        var cleaned = buttons.rawValue & ControllerConstants.activeButtonMask
        let upDownMask = ControllerButtons.dpadUp.rawValue | ControllerButtons.dpadDown.rawValue
        if (cleaned & upDownMask) == upDownMask {
            cleaned &= ~upDownMask
        }
        let leftRightMask = ControllerButtons.dpadLeft.rawValue | ControllerButtons.dpadRight.rawValue
        if (cleaned & leftRightMask) == leftRightMask {
            cleaned &= ~leftRightMask
        }
        return ControllerButtons(rawValue: cleaned)
    }

    /// Clamps `-32768` (`Int16.min`) to `-32767` per §3.2 stick encoding rule.
    public static func clampStick(_ value: Int16) -> Int16 {
        value == Int16.min ? ControllerConstants.stickMin : value
    }

    /// Encodes this snapshot into an exact 52-byte little-endian byte array.
    public func encodeBytes() -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: ControllerConstants.inputFrameByteCount)
        encode(into: &buffer)
        return buffer
    }

    /// Encodes this snapshot into an exact 52-byte little-endian `Data`.
    public func encode() -> Data {
        Data(encodeBytes())
    }

    /// Encodes this snapshot into a caller-supplied buffer (must hold at least 52 bytes).
    public func encode(into buffer: inout [UInt8]) {
        precondition(buffer.count >= ControllerConstants.inputFrameByteCount, "Output buffer must be at least 52 bytes")

        let cleanedButtons = Self.cleanSOCD(buttons)
        let lx = Self.clampStick(leftStickX)
        let ly = Self.clampStick(leftStickY)
        let rx = Self.clampStick(rightStickX)
        let ry = Self.clampStick(rightStickY)
        let maxTouchY = controllerType.touchpadMaxY

        writeUInt16LE(ControllerConstants.magicInput, into: &buffer, at: 0)
        buffer[2] = ControllerConstants.protocolVersion
        buffer[3] = msgType.rawValue
        writeUInt32LE(sequenceNumber, into: &buffer, at: 4)
        writeUInt64LE(timestampUs, into: &buffer, at: 8)
        writeUInt32LE(cleanedButtons.rawValue, into: &buffer, at: 16)
        writeInt16LE(lx, into: &buffer, at: 20)
        writeInt16LE(ly, into: &buffer, at: 22)
        writeInt16LE(rx, into: &buffer, at: 24)
        writeInt16LE(ry, into: &buffer, at: 26)
        buffer[28] = l2Trigger
        buffer[29] = r2Trigger
        touch0.write(into: &buffer, at: 30, maxY: maxTouchY)
        touch1.write(into: &buffer, at: 34, maxY: maxTouchY)
        writeInt16LE(gyro.x, into: &buffer, at: 38)
        writeInt16LE(gyro.y, into: &buffer, at: 40)
        writeInt16LE(gyro.z, into: &buffer, at: 42)
        writeInt16LE(accel.x, into: &buffer, at: 44)
        writeInt16LE(accel.y, into: &buffer, at: 46)
        writeInt16LE(accel.z, into: &buffer, at: 48)
        buffer[50] = controllerType.rawValue
        buffer[51] = battery.encodedByte
    }

    /// Lowercase hexadecimal representation of the encoded 52-byte frame.
    public func hexString() -> String {
        encodeBytes().map { String(format: "%02x", $0) }.joined()
    }

    /// Decodes and strictly validates a 52-byte little-endian `ControllerInputFrame` from `Data`.
    public static func decode(_ data: Data) throws -> NormalizedSnapshot {
        try data.withUnsafeBytes { rawBuffer in
            try decode(bytes: rawBuffer)
        }
    }

    /// Decodes and strictly validates a 52-byte little-endian `ControllerInputFrame` from `[UInt8]`.
    public static func decode(_ bytes: [UInt8]) throws -> NormalizedSnapshot {
        try bytes.withUnsafeBytes { rawBuffer in
            try decode(bytes: rawBuffer)
        }
    }

    /// Decodes and strictly validates a 52-byte little-endian `ControllerInputFrame` from raw bytes.
    public static func decode(bytes: UnsafeRawBufferPointer) throws -> NormalizedSnapshot {
        guard bytes.count == ControllerConstants.inputFrameByteCount else {
            throw ControllerCodecError.invalidLength(
                expected: ControllerConstants.inputFrameByteCount,
                actual: bytes.count
            )
        }

        let magic = readUInt16LE(from: bytes, at: 0)
        guard magic == ControllerConstants.magicInput else {
            throw ControllerCodecError.invalidMagic(magic)
        }

        let version = bytes[2]
        guard version == ControllerConstants.protocolVersion else {
            throw ControllerCodecError.unsupportedVersion(version)
        }

        let rawMsgType = bytes[3]
        guard let msgType = ControllerMessageType(rawValue: rawMsgType) else {
            throw ControllerCodecError.invalidMessageType(rawMsgType)
        }

        let sequenceNumber = readUInt32LE(from: bytes, at: 4)
        let timestampUs = readUInt64LE(from: bytes, at: 8)
        let rawButtons = readUInt32LE(from: bytes, at: 16)
        let reservedBits = rawButtons & ControllerConstants.reservedButtonMask
        guard reservedBits == 0 else {
            throw ControllerCodecError.reservedButtonsSet(reservedBits)
        }

        let lx = readInt16LE(from: bytes, at: 20)
        let ly = readInt16LE(from: bytes, at: 22)
        let rx = readInt16LE(from: bytes, at: 24)
        let ry = readInt16LE(from: bytes, at: 26)
        try validateStick("leftStickX", lx)
        try validateStick("leftStickY", ly)
        try validateStick("rightStickX", rx)
        try validateStick("rightStickY", ry)

        let l2 = bytes[28]
        let r2 = bytes[29]
        let touch0 = try TouchPoint.decode(bytes: bytes, at: 30, finger: 0)
        let touch1 = try TouchPoint.decode(bytes: bytes, at: 34, finger: 1)

        let gyro = Vector3Int16(
            x: readInt16LE(from: bytes, at: 38),
            y: readInt16LE(from: bytes, at: 40),
            z: readInt16LE(from: bytes, at: 42)
        )
        let accel = Vector3Int16(
            x: readInt16LE(from: bytes, at: 44),
            y: readInt16LE(from: bytes, at: 46),
            z: readInt16LE(from: bytes, at: 48)
        )

        let rawType = bytes[50]
        guard let controllerType = ControllerType(rawValue: rawType) else {
            throw ControllerCodecError.invalidControllerType(rawType)
        }

        let battery = try BatteryStatus.decode(byte: bytes[51])

        return NormalizedSnapshot(
            msgType: msgType,
            sequenceNumber: sequenceNumber,
            timestampUs: timestampUs,
            buttons: ControllerButtons(rawValue: rawButtons),
            leftStickX: lx,
            leftStickY: ly,
            rightStickX: rx,
            rightStickY: ry,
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

    private static func validateStick(_ axis: String, _ value: Int16) throws {
        if value == Int16.min {
            throw ControllerCodecError.stickOutOfRange(axis: axis, value: value)
        }
    }
}

// MARK: - Little-Endian Binary Helpers (Alignment-Safe)

@inline(__always)
private func writeUInt16LE(_ value: UInt16, into buffer: inout [UInt8], at offset: Int) {
    let le = value.littleEndian
    buffer[offset] = UInt8(le & 0xFF)
    buffer[offset + 1] = UInt8((le >> 8) & 0xFF)
}

@inline(__always)
private func writeInt16LE(_ value: Int16, into buffer: inout [UInt8], at offset: Int) {
    writeUInt16LE(UInt16(bitPattern: value), into: &buffer, at: offset)
}

@inline(__always)
private func writeUInt32LE(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
    buffer[offset] = UInt8(value & 0xFF)
    buffer[offset + 1] = UInt8((value >> 8) & 0xFF)
    buffer[offset + 2] = UInt8((value >> 16) & 0xFF)
    buffer[offset + 3] = UInt8((value >> 24) & 0xFF)
}

@inline(__always)
private func writeUInt64LE(_ value: UInt64, into buffer: inout [UInt8], at offset: Int) {
    for i in 0..<8 {
        buffer[offset + i] = UInt8((value >> (i * 8)) & 0xFF)
    }
}

@inline(__always)
private func readUInt16LE(from bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt16 {
    UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

@inline(__always)
private func readInt16LE(from bytes: UnsafeRawBufferPointer, at offset: Int) -> Int16 {
    Int16(bitPattern: readUInt16LE(from: bytes, at: offset))
}

@inline(__always)
private func readUInt32LE(from bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt32 {
    UInt32(bytes[offset])
        | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16)
        | (UInt32(bytes[offset + 3]) << 24)
}

@inline(__always)
private func readUInt64LE(from bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
    var result: UInt64 = 0
    for i in 0..<8 {
        result |= UInt64(bytes[offset + i]) << (i * 8)
    }
    return result
}
