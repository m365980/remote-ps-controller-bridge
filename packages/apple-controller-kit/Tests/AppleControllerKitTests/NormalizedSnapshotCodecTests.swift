import XCTest
@testable import AppleControllerKit

final class NormalizedSnapshotCodecTests: XCTestCase {
    func testProtocolConstantsMatchSpec() {
        XCTAssertEqual(ControllerConstants.magicInput, 0x5053)
        XCTAssertEqual(ControllerConstants.protocolVersion, 0x01)
        XCTAssertEqual(ControllerConstants.inputFrameByteCount, 52)
        XCTAssertEqual(ControllerConstants.touchpadMaxX, 1919)
        XCTAssertEqual(ControllerConstants.touchpadMaxYDS4, 941)
        XCTAssertEqual(ControllerConstants.touchpadMaxYDualSense, 1079)
        XCTAssertEqual(ControllerConstants.accelRestOneG, 4096)
        XCTAssertEqual(ControllerConstants.batteryUnknown, 0x7F)
        XCTAssertEqual(ControllerConstants.batteryChargingMask, 0x80)
        XCTAssertEqual(ControllerConstants.activeButtonMask, 0x007F_FFFF)
        XCTAssertEqual(ControllerConstants.reservedButtonMask, 0xFF80_0000)

        XCTAssertEqual(ControllerButtons.dpadUp.rawValue, 0x0000_0001)
        XCTAssertEqual(ControllerButtons.dpadDown.rawValue, 0x0000_0002)
        XCTAssertEqual(ControllerButtons.dpadLeft.rawValue, 0x0000_0004)
        XCTAssertEqual(ControllerButtons.dpadRight.rawValue, 0x0000_0008)
        XCTAssertEqual(ControllerButtons.cross.rawValue, 0x0000_0010)
        XCTAssertEqual(ControllerButtons.circle.rawValue, 0x0000_0020)
        XCTAssertEqual(ControllerButtons.square.rawValue, 0x0000_0040)
        XCTAssertEqual(ControllerButtons.triangle.rawValue, 0x0000_0080)
        XCTAssertEqual(ControllerButtons.l1.rawValue, 0x0000_0100)
        XCTAssertEqual(ControllerButtons.r1.rawValue, 0x0000_0200)
        XCTAssertEqual(ControllerButtons.l2Digital.rawValue, 0x0000_0400)
        XCTAssertEqual(ControllerButtons.r2Digital.rawValue, 0x0000_0800)
        XCTAssertEqual(ControllerButtons.l3.rawValue, 0x0000_1000)
        XCTAssertEqual(ControllerButtons.r3.rawValue, 0x0000_2000)
        XCTAssertEqual(ControllerButtons.options.rawValue, 0x0000_4000)
        XCTAssertEqual(ControllerButtons.shareCreate.rawValue, 0x0000_8000)
        XCTAssertEqual(ControllerButtons.psHome.rawValue, 0x0001_0000)
        XCTAssertEqual(ControllerButtons.touchpadClick.rawValue, 0x0002_0000)
        XCTAssertEqual(ControllerButtons.micMute.rawValue, 0x0004_0000)
        XCTAssertEqual(ControllerButtons.edgeFnLeft.rawValue, 0x0008_0000)
        XCTAssertEqual(ControllerButtons.edgeFnRight.rawValue, 0x0010_0000)
        XCTAssertEqual(ControllerButtons.edgePaddleLeft.rawValue, 0x0020_0000)
        XCTAssertEqual(ControllerButtons.edgePaddleRight.rawValue, 0x0040_0000)

        XCTAssertEqual(ControllerType.dualShock4V1.rawValue, 0x01)
        XCTAssertEqual(ControllerType.dualShock4V2.rawValue, 0x02)
        XCTAssertEqual(ControllerType.dualSense.rawValue, 0x03)
        XCTAssertEqual(ControllerType.dualSenseEdge.rawValue, 0x04)
        XCTAssertEqual(ControllerType.genericTest.rawValue, 0x0F)
    }

    func testExact52ByteLayoutAndRoundtrip() throws {
        let buttons: ControllerButtons = [
            .dpadUp, .dpadRight,
            .cross, .circle, .square, .triangle,
            .l1, .r1, .l2Digital, .r2Digital,
            .l3, .r3,
            .options, .shareCreate, .psHome,
            .touchpadClick, .micMute,
            .edgeFnLeft, .edgeFnRight, .edgePaddleLeft, .edgePaddleRight
        ]

        let snapshot = NormalizedSnapshot(
            msgType: .inputFrame,
            sequenceNumber: 0x1234_5678,
            timestampUs: 0x0102_0304_0506_0708,
            buttons: buttons,
            leftStickX: -32767,
            leftStickY: 32767,
            rightStickX: 16384,
            rightStickY: -16384,
            l2Trigger: 200,
            r2Trigger: 255,
            touch0: TouchPoint(active: true, trackingId: 42, x: 1919, y: 1079),
            touch1: TouchPoint(active: true, trackingId: 127, x: 0x05BC, y: 0x03DE),
            gyro: Vector3Int16(x: -20000, y: 0, z: 32767),
            accel: Vector3Int16(x: -4096, y: 4096, z: 1234),
            controllerType: .dualSenseEdge,
            battery: BatteryStatus(percent: 85, isCharging: true)
        )

        let bytes = snapshot.encodeBytes()
        XCTAssertEqual(bytes.count, 52)

        // Header
        XCTAssertEqual(bytes[0], 0x53)
        XCTAssertEqual(bytes[1], 0x50)
        XCTAssertEqual(bytes[2], 0x01)
        XCTAssertEqual(bytes[3], 0x01)

        // Sequence LE
        XCTAssertEqual(Array(bytes[4...7]), [0x78, 0x56, 0x34, 0x12])

        // Timestamp LE
        XCTAssertEqual(Array(bytes[8...15]), [0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])

        // Triggers
        XCTAssertEqual(bytes[28], 200)
        XCTAssertEqual(bytes[29], 255)

        // Touch 0: active (0x80) | 42 = 0xAA, x = 1919 (0x77F), y = 1079 (0x437)
        // b0 = 0x7F, b1 = 0x07 | (0x07 << 4) = 0x77, b2 = 0x43
        XCTAssertEqual(bytes[30], 0xAA)
        XCTAssertEqual(bytes[31], 0x7F)
        XCTAssertEqual(bytes[32], 0x77)
        XCTAssertEqual(bytes[33], 0x43)

        // Controller type & battery (charging 85% = 0x80 | 85 = 0xD5)
        XCTAssertEqual(bytes[50], 0x04)
        XCTAssertEqual(bytes[51], 0xD5)

        let decoded = try NormalizedSnapshot.decode(bytes)
        XCTAssertEqual(decoded, snapshot)
    }

    func testNeutralFrameAndKeepalive() throws {
        let neutral = NormalizedSnapshot.neutral(
            controllerType: .dualShock4V2,
            sequenceNumber: 1,
            timestampUs: 50_000,
            battery: .unknown,
            msgType: .inputKeepalive
        )

        let bytes = neutral.encodeBytes()
        XCTAssertEqual(bytes.count, 52)
        XCTAssertEqual(bytes[3], ControllerMessageType.inputKeepalive.rawValue)
        XCTAssertEqual(bytes[50], ControllerType.dualShock4V2.rawValue)
        XCTAssertEqual(bytes[51], 0x7F)

        let decoded = try NormalizedSnapshot.decode(Data(bytes))
        XCTAssertEqual(decoded, neutral)
        XCTAssertEqual(decoded.accel, .neutralAccel)
        XCTAssertEqual(decoded.buttons, .none)
    }

    func testSOCDCleaningAndReservedBitStripping() throws {
        // Both opposite cardinal pairs + diagonal + reserved bits set
        let dirty = ControllerButtons(rawValue:
            ControllerButtons.dpadUp.rawValue
            | ControllerButtons.dpadDown.rawValue
            | ControllerButtons.dpadLeft.rawValue
            | ControllerButtons.dpadRight.rawValue
            | ControllerButtons.cross.rawValue
            | 0xFF80_0000
        )

        let cleaned = NormalizedSnapshot.cleanSOCD(dirty)
        XCTAssertEqual(cleaned, .cross)

        // Encoding also cleans SOCD & reserved bits automatically
        let snapshot = NormalizedSnapshot(sequenceNumber: 7, timestampUs: 99, buttons: dirty)
        let decoded = try NormalizedSnapshot.decode(snapshot.encode())
        XCTAssertEqual(decoded.buttons, .cross)

        // Non-conflicting diagonals survive intact
        let diagonal: ControllerButtons = [.dpadUp, .dpadRight, .circle]
        XCTAssertEqual(NormalizedSnapshot.cleanSOCD(diagonal), diagonal)
    }

    func testStickClampingAndInactiveTouchZeroing() throws {
        let snapshot = NormalizedSnapshot(
            sequenceNumber: 2,
            timestampUs: 200,
            leftStickX: Int16.min,
            leftStickY: Int16.min,
            rightStickX: Int16.min,
            rightStickY: Int16.min,
            touch0: TouchPoint(active: false, trackingId: 9, x: 500, y: 400),
            touch1: TouchPoint(active: true, trackingId: 3, x: 2500, y: 2000),
            controllerType: .dualShock4V2
        )

        let decoded = try NormalizedSnapshot.decode(snapshot.encode())
        XCTAssertEqual(decoded.leftStickX, -32767)
        XCTAssertEqual(decoded.leftStickY, -32767)
        XCTAssertEqual(decoded.rightStickX, -32767)
        XCTAssertEqual(decoded.rightStickY, -32767)
        XCTAssertEqual(decoded.touch0.active, false)
        XCTAssertEqual(decoded.touch0.x, 0)
        XCTAssertEqual(decoded.touch0.y, 0)
        XCTAssertEqual(decoded.touch0.trackingId, 9)
        XCTAssertEqual(decoded.touch1.x, 1919)
        XCTAssertEqual(decoded.touch1.y, 941)
    }

    func testDecoderRejectsMalformedFrames() {
        let valid = NormalizedSnapshot.neutral(sequenceNumber: 1, timestampUs: 1000).encodeBytes()

        // Length checks
        XCTAssertThrowsError(try NormalizedSnapshot.decode([UInt8](valid.dropLast()))) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidLength(expected: 52, actual: 51))
        }
        XCTAssertThrowsError(try NormalizedSnapshot.decode(valid + [0x00])) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidLength(expected: 52, actual: 53))
        }

        // Magic check
        var badMagic = valid
        badMagic[0] = 0x00
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badMagic)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidMagic(0x5000))
        }

        // Version check
        var badVersion = valid
        badVersion[2] = 0x02
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badVersion)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .unsupportedVersion(0x02))
        }

        // Message type check
        var badType = valid
        badType[3] = 0x10
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badType)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidMessageType(0x10))
        }

        // Reserved buttons check
        var badButtons = valid
        badButtons[19] = 0x80
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badButtons)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .reservedButtonsSet(0x8000_0000))
        }

        // Stick -32768 check on all 4 axes
        for (offset, axisName) in [(20, "leftStickX"), (22, "leftStickY"), (24, "rightStickX"), (26, "rightStickY")] {
            var badStick = valid
            badStick[offset] = 0x00
            badStick[offset + 1] = 0x80
            XCTAssertThrowsError(try NormalizedSnapshot.decode(badStick)) { err in
                XCTAssertEqual(err as? ControllerCodecError, .stickOutOfRange(axis: axisName, value: Int16.min))
            }
        }

        // Inactive touch non-zero coordinate
        var badInactiveTouch = valid
        badInactiveTouch[31] = 0x01
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badInactiveTouch)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .inactiveTouchNonZero(finger: 0, x: 1, y: 0))
        }

        // Active touch out-of-range X (>1919) and Y (>1079)
        var badTouchX = valid
        badTouchX[30] = 0x80
        badTouchX[31] = 0x80 // 0x780 = 1920
        badTouchX[32] = 0x07
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badTouchX)) { err in
            XCTAssertEqual(
                err as? ControllerCodecError,
                .touchOutOfRange(finger: 0, x: 1920, y: 0, maxX: 1919, maxY: 1079)
            )
        }

        var badTouchY = valid
        badTouchY[34] = 0x81
        badTouchY[35] = 0x00
        badTouchY[36] = 0x80 // Y lo nibble = 8
        badTouchY[37] = 0x43 // Y = 0x438 = 1080
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badTouchY)) { err in
            XCTAssertEqual(
                err as? ControllerCodecError,
                .touchOutOfRange(finger: 1, x: 0, y: 1080, maxX: 1919, maxY: 1079)
            )
        }

        // Unknown controller type
        var badControllerType = valid
        badControllerType[50] = 0x05
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badControllerType)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidControllerType(0x05))
        }

        // Invalid battery byte (101)
        var badBattery = valid
        badBattery[51] = 101
        XCTAssertThrowsError(try NormalizedSnapshot.decode(badBattery)) { err in
            XCTAssertEqual(err as? ControllerCodecError, .invalidBatteryValue(101))
        }
    }

    func testCanonicalHexVectorsIfPresent() throws {
        // Check packages/shared-protocol/test/vectors.json relative to this package if generated.
        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile
            .deletingLastPathComponent() // AppleControllerKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // apple-controller-kit
            .deletingLastPathComponent() // packages
            .deletingLastPathComponent() // repo root
        let vectorsURL = repoRoot.appendingPathComponent("packages/shared-protocol/test/vectors.json")
        guard FileManager.default.fileExists(atPath: vectorsURL.path) else {
            throw XCTSkip("shared-protocol/test/vectors.json not present yet")
        }

        let rawData = try Data(contentsOf: vectorsURL)
        guard let json = try JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let inputFrames = json["inputFrames"] as? [[String: Any]] else {
            XCTFail("Unexpected vectors.json schema")
            return
        }

        XCTAssertEqual(inputFrames.count, 4)
        for entry in inputFrames {
            guard let name = entry["name"] as? String,
                  let hex = entry["hex"] as? String,
                  let input = entry["input"] as? [String: Any] else {
                XCTFail("Malformed vector entry in vectors.json")
                continue
            }

            let rawBytes = hexToBytes(hex)
            XCTAssertEqual(rawBytes.count, 52, "Vector \(name) must be 52 bytes")

            // Decode hex -> verify every single field matches JSON input
            let decoded = try NormalizedSnapshot.decode(rawBytes)
            let expectedMsgType = ControllerMessageType(rawValue: UInt8(input["msgType"] as! Int))!
            let expectedType = ControllerType(rawValue: UInt8(input["controllerType"] as! Int))!
            let expectedTouch0 = input["touch0"] as! [String: Any]
            let expectedTouch1 = input["touch1"] as! [String: Any]
            let expectedGyro = input["gyro"] as! [String: Any]
            let expectedAccel = input["accel"] as! [String: Any]

            let expected = NormalizedSnapshot(
                msgType: expectedMsgType,
                sequenceNumber: UInt32(input["sequenceNumber"] as! Int),
                timestampUs: UInt64(input["timestampUs"] as! String)!,
                buttons: ControllerButtons(rawValue: UInt32(input["buttons"] as! Int)),
                leftStickX: Int16(input["leftStickX"] as! Int),
                leftStickY: Int16(input["leftStickY"] as! Int),
                rightStickX: Int16(input["rightStickX"] as! Int),
                rightStickY: Int16(input["rightStickY"] as! Int),
                l2Trigger: UInt8(input["l2Trigger"] as! Int),
                r2Trigger: UInt8(input["r2Trigger"] as! Int),
                touch0: TouchPoint(
                    active: expectedTouch0["active"] as! Bool,
                    trackingId: UInt8(expectedTouch0["id"] as! Int),
                    x: UInt16(expectedTouch0["x"] as! Int),
                    y: UInt16(expectedTouch0["y"] as! Int)
                ),
                touch1: TouchPoint(
                    active: expectedTouch1["active"] as! Bool,
                    trackingId: UInt8(expectedTouch1["id"] as! Int),
                    x: UInt16(expectedTouch1["x"] as! Int),
                    y: UInt16(expectedTouch1["y"] as! Int)
                ),
                gyro: Vector3Int16(
                    x: Int16(expectedGyro["x"] as! Int),
                    y: Int16(expectedGyro["y"] as! Int),
                    z: Int16(expectedGyro["z"] as! Int)
                ),
                accel: Vector3Int16(
                    x: Int16(expectedAccel["x"] as! Int),
                    y: Int16(expectedAccel["y"] as! Int),
                    z: Int16(expectedAccel["z"] as! Int)
                ),
                controllerType: expectedType,
                battery: BatteryStatus(
                    percent: UInt8(input["batteryLevel"] as! Int),
                    isCharging: input["charging"] as! Bool
                )
            )

            XCTAssertEqual(decoded, expected, "Decoded field mismatch for vector \(name)")
            XCTAssertEqual(expected.hexString(), hex.lowercased(), "Encoded hex mismatch for vector \(name)")
        }
    }

    private func hexToBytes(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let nextIndex = hex.index(index, offsetBy: 2)
            let byteStr = hex[index..<nextIndex]
            if let byte = UInt8(byteStr, radix: 16) {
                bytes.append(byte)
            }
            index = nextIndex
        }
        return bytes
    }
}
