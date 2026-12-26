import XCTest
@testable import AppleControllerKit

private struct MockGamepadInputSource: GamepadInputSource {
    var deviceId: String = "mock-1"
    var productCategory: String = "DualSense"
    var vendorName: String? = "DualSense Wireless Controller"
    var profileKind: ControllerProfileKind = .dualSense

    var dpadUp: Bool = false
    var dpadDown: Bool = false
    var dpadLeft: Bool = false
    var dpadRight: Bool = false

    var buttonA: Bool = false
    var buttonB: Bool = false
    var buttonX: Bool = false
    var buttonY: Bool = false

    var leftShoulder: Bool = false
    var rightShoulder: Bool = false
    var leftTrigger: Float = 0
    var rightTrigger: Float = 0
    var leftTriggerPressed: Bool = false
    var rightTriggerPressed: Bool = false

    var leftThumbstickButton: Bool = false
    var rightThumbstickButton: Bool = false
    var leftThumbstick: AxisPoint = .zero
    var rightThumbstick: AxisPoint = .zero

    var buttonMenu: Bool = false
    var buttonOptions: Bool = false
    var buttonHome: Bool = false
    var touchpadButton: Bool = false

    var touchpadPrimary: AxisPoint = .zero
    var touchpadSecondary: AxisPoint = .zero

    var motion: RawMotionInput? = nil
    var battery: RawBatteryInput? = nil
}

final class GameControllerMapperTests: XCTestCase {
    func testModelClassification() {
        XCTAssertEqual(
            GameControllerMapper.classifyControllerType(
                productCategory: "DualShock 4",
                vendorName: "Wireless Controller",
                profileKind: .dualShock4
            ),
            .dualShock4V2
        )
        XCTAssertEqual(
            GameControllerMapper.classifyControllerType(
                productCategory: "DualSense",
                vendorName: "DualSense Wireless Controller",
                profileKind: .dualSense
            ),
            .dualSense
        )
        XCTAssertEqual(
            GameControllerMapper.classifyControllerType(
                productCategory: "DualSense",
                vendorName: "DualSense Edge Wireless Controller",
                profileKind: .dualSense
            ),
            .dualSenseEdge
        )
        XCTAssertEqual(
            GameControllerMapper.classifyControllerType(
                productCategory: "DualSense Edge",
                vendorName: nil,
                profileKind: .extendedGeneric
            ),
            .dualSenseEdge
        )
        XCTAssertEqual(
            GameControllerMapper.classifyControllerType(
                productCategory: "MFi Controller",
                vendorName: "Generic Pad",
                profileKind: .extendedGeneric
            ),
            .genericTest
        )
    }

    func testAppleButtonMappingQuirksAndTriggers() {
        var source = MockGamepadInputSource()
        source.buttonA = true
        source.buttonB = true
        source.buttonX = true
        source.buttonY = true
        source.leftShoulder = true
        source.rightShoulder = true
        source.leftThumbstickButton = true
        source.rightThumbstickButton = true
        source.dpadUp = true
        source.dpadLeft = true
        source.buttonMenu = true      // Apple -> Options
        source.buttonOptions = true   // Apple -> Share/Create
        source.buttonHome = true      // Apple -> PS Home
        source.touchpadButton = true  // Apple -> Touchpad Click
        source.leftTrigger = 0.49     // Below digital threshold
        source.rightTrigger = 0.50    // Meets digital threshold

        let mapper = GameControllerMapper()
        let snap = mapper.map(source: source, sequenceNumber: 1, timestampUs: 100)

        let expected: ControllerButtons = [
            .dpadUp, .dpadLeft,
            .cross, .circle, .square, .triangle,
            .l1, .r1, .r2Digital,
            .l3, .r3,
            .options, .shareCreate, .psHome,
            .touchpadClick
        ]
        XCTAssertEqual(snap.buttons, expected)
        XCTAssertFalse(snap.buttons.contains(.l2Digital))
        XCTAssertEqual(snap.l2Trigger, 125)
        XCTAssertEqual(snap.r2Trigger, 128)

        // Explicitly pressed flag forces digital bit even with low analog value
        source.leftTrigger = 0.1
        source.leftTriggerPressed = true
        let snap2 = mapper.map(source: source, sequenceNumber: 2, timestampUs: 200)
        XCTAssertTrue(snap2.buttons.contains(.l2Digital))
    }

    func testStickYAxisInversionAndClamping() {
        var source = MockGamepadInputSource()
        source.leftThumbstick = AxisPoint(x: 1.0, y: 1.0)    // Apple Up+Right -> PS (+32767, -32767)
        source.rightThumbstick = AxisPoint(x: -1.0, y: -1.0) // Apple Down+Left -> PS (-32767, +32767)

        let mapper = GameControllerMapper()
        let snap = mapper.map(source: source, sequenceNumber: 10, timestampUs: 1000)

        XCTAssertEqual(snap.leftStickX, 32767)
        XCTAssertEqual(snap.leftStickY, -32767)
        XCTAssertEqual(snap.rightStickX, -32767)
        XCTAssertEqual(snap.rightStickY, 32767)

        // Edge clamping and NaN safety
        XCTAssertEqual(GameControllerMapper.mapStickX(2.5), 32767)
        XCTAssertEqual(GameControllerMapper.mapStickX(-2.5), -32767)
        XCTAssertEqual(GameControllerMapper.mapStickY(2.5), -32767)
        XCTAssertEqual(GameControllerMapper.mapStickY(-2.5), 32767)
        XCTAssertEqual(GameControllerMapper.mapStickX(.nan), 0)
        XCTAssertEqual(GameControllerMapper.mapStickY(.nan), 0)
        XCTAssertEqual(GameControllerMapper.mapStickY(0.0), 0)
    }

    func testDualShock4AndDualSenseTouchpadScalingAndYInversion() {
        let mapper = GameControllerMapper()

        // DualShock 4: 1920x942 (maxX=1919, maxY=941)
        var ds4 = MockGamepadInputSource()
        ds4.deviceId = "ds4-1"
        ds4.productCategory = "DualShock 4"
        ds4.vendorName = "Wireless Controller"
        ds4.profileKind = .dualShock4
        ds4.touchpadPrimary = AxisPoint(x: -1.0, y: 1.0)   // Top-left -> (0, 0)
        ds4.touchpadSecondary = AxisPoint(x: 1.0, y: -1.0) // Bottom-right -> (1919, 941)

        let ds4Snap = mapper.map(source: ds4, sequenceNumber: 1, timestampUs: 100)
        XCTAssertEqual(ds4Snap.controllerType, .dualShock4V2)
        XCTAssertTrue(ds4Snap.touch0.active)
        XCTAssertEqual(ds4Snap.touch0.x, 0)
        XCTAssertEqual(ds4Snap.touch0.y, 0)
        XCTAssertEqual(ds4Snap.touch0.trackingId, 0)
        XCTAssertTrue(ds4Snap.touch1.active)
        XCTAssertEqual(ds4Snap.touch1.x, 1919)
        XCTAssertEqual(ds4Snap.touch1.y, 941)
        XCTAssertEqual(ds4Snap.touch1.trackingId, 1)

        // Holding keeps same IDs; lifting resets active=false; touching again allocates ID 2
        let ds4Held = mapper.map(source: ds4, sequenceNumber: 2, timestampUs: 200)
        XCTAssertEqual(ds4Held.touch0.trackingId, 0)
        XCTAssertEqual(ds4Held.touch1.trackingId, 1)

        ds4.touchpadPrimary = .zero
        let ds4Lifted = mapper.map(source: ds4, sequenceNumber: 3, timestampUs: 300)
        XCTAssertFalse(ds4Lifted.touch0.active)
        XCTAssertEqual(ds4Lifted.touch0.x, 0)
        XCTAssertEqual(ds4Lifted.touch0.y, 0)
        XCTAssertTrue(ds4Lifted.touch1.active)

        ds4.touchpadPrimary = AxisPoint(x: 0.0, y: 0.5)
        let ds4ReTouch = mapper.map(source: ds4, sequenceNumber: 4, timestampUs: 400)
        XCTAssertTrue(ds4ReTouch.touch0.active)
        XCTAssertEqual(ds4ReTouch.touch0.trackingId, 2)
        XCTAssertEqual(ds4ReTouch.touch0.x, 960)
        XCTAssertEqual(ds4ReTouch.touch0.y, 235) // round((1 - 0.75) * 941) = round(235.25) = 235

        // DualSense: 1920x1080 (maxX=1919, maxY=1079)
        var ds5 = MockGamepadInputSource()
        ds5.deviceId = "ds5-1"
        ds5.touchpadPrimary = AxisPoint(x: 1.0, y: 1.0)    // Top-right -> (1919, 0)
        ds5.touchpadSecondary = AxisPoint(x: -1.0, y: -1.0) // Bottom-left -> (0, 1079)
        let ds5Snap = mapper.map(source: ds5, sequenceNumber: 1, timestampUs: 100)
        XCTAssertEqual(ds5Snap.touch0.x, 1919)
        XCTAssertEqual(ds5Snap.touch0.y, 0)
        XCTAssertEqual(ds5Snap.touch1.x, 0)
        XCTAssertEqual(ds5Snap.touch1.y, 1079)
    }

    func testMotionSensorConversionAndDefaultNeutral() {
        var source = MockGamepadInputSource()
        let fullScaleRad = 2000.0 * Double.pi / 180.0
        source.motion = RawMotionInput(
            rotationRateRadPerSec: Vector3Double(x: fullScaleRad, y: -fullScaleRad / 2.0, z: 0.0),
            accelerationG: Vector3Double(x: -8.0, y: 1.0, z: 8.0)
        )

        let mapper = GameControllerMapper()
        let snap = mapper.map(source: source, sequenceNumber: 1, timestampUs: 100)

        XCTAssertEqual(snap.gyro.x, 32767)
        XCTAssertEqual(snap.gyro.y, -16383, accuracy: 1) // -1000/2000 * 32767 = -16383.5 (FP rounding)
        XCTAssertEqual(snap.gyro.z, 0)
        XCTAssertEqual(snap.accel.x, -32767)
        XCTAssertEqual(snap.accel.y, 4096)
        XCTAssertEqual(snap.accel.z, 32767)

        // Clamping beyond full-scale & NaN handling
        XCTAssertEqual(GameControllerMapper.mapGyroAxis(radPerSec: 999.0), 32767)
        XCTAssertEqual(GameControllerMapper.mapGyroAxis(radPerSec: -999.0), -32767)
        XCTAssertEqual(GameControllerMapper.mapGyroAxis(radPerSec: .nan), 0)
        XCTAssertEqual(GameControllerMapper.mapAccelAxis(g: 25.0), 32767)
        XCTAssertEqual(GameControllerMapper.mapAccelAxis(g: -25.0), -32767)
        XCTAssertEqual(GameControllerMapper.mapAccelAxis(g: .infinity), 0)

        // Missing motion yields neutral zero gyro and +1G Y accel
        source.motion = nil
        let neutralSnap = mapper.map(source: source, sequenceNumber: 2, timestampUs: 200)
        XCTAssertEqual(neutralSnap.gyro, .zero)
        XCTAssertEqual(neutralSnap.accel, .neutralAccel)
    }

    func testBatteryMapping() {
        XCTAssertEqual(GameControllerMapper.mapBattery(nil).encodedByte, 0x7F)
        XCTAssertEqual(
            GameControllerMapper.mapBattery(RawBatteryInput(level: -1.0, state: .unknown)).encodedByte,
            0x7F
        )
        XCTAssertEqual(
            GameControllerMapper.mapBattery(RawBatteryInput(level: 0.73, state: .discharging)).encodedByte,
            73
        )
        XCTAssertEqual(
            GameControllerMapper.mapBattery(RawBatteryInput(level: 0.50, state: .charging)).encodedByte,
            0x80 | 50
        )
        XCTAssertEqual(
            GameControllerMapper.mapBattery(RawBatteryInput(level: 1.0, state: .full)).encodedByte,
            0x80 | 100
        )
        XCTAssertEqual(
            GameControllerMapper.mapBattery(RawBatteryInput(level: -1.0, state: .charging)).encodedByte,
            0x80 | 0x7F
        )
    }

    func testTouchTrackingIdWraparound() {
        var tracker = TouchTrackingState()
        var lastId: UInt8 = 0
        for i in 0..<130 {
            let id = tracker.updatePrimary(active: true)
            XCTAssertEqual(id, UInt8(i % 128))
            lastId = id
            _ = tracker.updatePrimary(active: false)
        }
        XCTAssertEqual(lastId, 1)
    }

    @MainActor
    func testGameControllerManagerLifecycleWithoutHardware() async {
        let manager = GameControllerManager()
        manager.startMonitoring(pollingRateHz: 120)
        manager.updatePollingRate(60)
        XCTAssertFalse(manager.selectActiveController(id: "nonexistent"))
        XCTAssertNil(manager.pollOnce())
        let rumbled = await manager.triggerRumble(lowFreqMotor: 128, highFreqMotor: 128, durationMs: 100)
        XCTAssertFalse(rumbled)
        _ = manager.listControllers()
        manager.stopMonitoring()
    }
}
