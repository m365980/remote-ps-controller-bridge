import AppKit
import CoreHaptics
import FlutterMacOS
import Foundation
import GameController

/// Real macOS GameController.framework plugin streaming 52-byte little-endian
/// ControllerInputFrame snapshots over `FlutterEventChannel("com.psbridge/controller/events")`.
final class PsGameControllerPlugin: NSObject, FlutterStreamHandler {
  static let eventChannelName = "com.psbridge/controller/events"
  static let methodChannelName = "com.psbridge/controller/methods"

  private var eventSink: FlutterEventSink?
  private var selectedDeviceId: String?
  private var sequenceNumber: UInt32 = 0
  private var hapticEngine: CHHapticEngine?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = PsGameControllerPlugin()
    let eventChannel = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: registrar.messenger
    )
    eventChannel.setStreamHandler(instance)

    let methodChannel = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: registrar.messenger
    )
    methodChannel.setMethodCallHandler(instance.handle)
    instance.startObserving()
  }

  private func startObserving() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleConnect),
      name: .GCControllerDidConnect,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleDisconnect),
      name: .GCControllerDidDisconnect,
      object: nil
    )
    for controller in GCController.controllers() {
      attach(controller)
    }
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    emitControllerList()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "listControllers":
      result(GCController.controllers().map(describeController))
    case "selectController":
      if let args = call.arguments as? [String: Any],
         let deviceId = args["deviceId"] as? String {
        selectedDeviceId = deviceId
      }
      result(nil)
    case "triggerRumble":
      guard let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      let low = (args["lowFreqMotor"] as? NSNumber)?.floatValue ?? 0
      let high = (args["highFreqMotor"] as? NSNumber)?.floatValue ?? 0
      let durationMs = (args["durationMs"] as? NSNumber)?.doubleValue ?? 200
      result(playRumble(intensity: max(low, high) / 255.0, durationSec: durationMs / 1000.0))
    case "openBluetoothSettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
        NSWorkspace.shared.open(url)
        result(true)
      } else {
        result(false)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @objc private func handleConnect(_ note: Notification) {
    if let controller = note.object as? GCController {
      attach(controller)
    }
    emitControllerList()
  }

  @objc private func handleDisconnect(_ note: Notification) {
    if let controller = note.object as? GCController {
      let id = controllerIdentifier(controller)
      if selectedDeviceId == id { selectedDeviceId = nil }
      eventSink?(["type": "disconnected", "deviceId": id])
    }
    emitControllerList()
  }

  private func controllerIdentifier(_ controller: GCController) -> String {
    return "\(ObjectIdentifier(controller).hashValue)"
  }

  private func controllerWireType(_ controller: GCController) -> UInt8 {
    if controller.extendedGamepad is GCDualSenseGamepad { return 0x03 }
    if controller.extendedGamepad is GCDualShockGamepad { return 0x02 }
    return 0x0F
  }

  private func describeController(_ controller: GCController) -> [String: Any] {
    let wireType = controllerWireType(controller)
    let pid: Int = wireType == 0x03 ? 0x0CE6 : (wireType == 0x02 ? 0x09CC : 0x0000)
    let batteryLevel: Int
    let isCharging: Bool
    if let battery = controller.battery {
      batteryLevel = Int((battery.batteryLevel * 100.0).rounded()).clamped(to: 0...100)
      isCharging = battery.batteryState == .charging || battery.batteryState == .full
    } else {
      batteryLevel = 0x7F
      isCharging = false
    }
    return [
      "deviceId": controllerIdentifier(controller),
      "name": controller.vendorName ?? "PlayStation Controller",
      "controllerType": Int(wireType),
      "vendorId": wireType == 0x0F ? 0x0000 : 0x054C,
      "productId": pid,
      "connectionType": "bluetooth",
      "batteryLevel": batteryLevel,
      "isCharging": isCharging,
      "supportsMotion": controller.motion != nil,
      "supportsTouchpad": controller.extendedGamepad is GCDualSenseGamepad || controller.extendedGamepad is GCDualShockGamepad,
      "supportsRumble": controller.haptics != nil,
    ]
  }

  private func emitControllerList() {
    eventSink?([
      "type": "controllers",
      "devices": GCController.controllers().map(describeController),
    ])
  }

  private func attach(_ controller: GCController) {
    if selectedDeviceId == nil { selectedDeviceId = controllerIdentifier(controller) }
    if let motion = controller.motion, motion.sensorsRequireManualActivation {
      motion.sensorsActive = true
    }
    controller.extendedGamepad?.valueChangedHandler = { [weak self, weak controller] gamepad, _ in
      guard let self, let controller else { return }
      self.emitFrame(controller: controller, gamepad: gamepad)
    }
  }

  private func emitFrame(controller: GCController, gamepad: GCExtendedGamepad) {
    guard let sink = eventSink else { return }
    if let selected = selectedDeviceId, selected != controllerIdentifier(controller) { return }
    sequenceNumber &+= 1
    let nowUs = UInt64(Date().timeIntervalSince1970 * 1_000_000)

    var buttons: UInt32 = 0
    if gamepad.dpad.up.isPressed { buttons |= 0x00000001 }
    if gamepad.dpad.down.isPressed { buttons |= 0x00000002 }
    if gamepad.dpad.left.isPressed { buttons |= 0x00000004 }
    if gamepad.dpad.right.isPressed { buttons |= 0x00000008 }
    if gamepad.buttonA.isPressed { buttons |= 0x00000010 }
    if gamepad.buttonB.isPressed { buttons |= 0x00000020 }
    if gamepad.buttonX.isPressed { buttons |= 0x00000040 }
    if gamepad.buttonY.isPressed { buttons |= 0x00000080 }
    if gamepad.leftShoulder.isPressed { buttons |= 0x00000100 }
    if gamepad.rightShoulder.isPressed { buttons |= 0x00000200 }
    if gamepad.leftTrigger.value >= 0.25 { buttons |= 0x00000400 }
    if gamepad.rightTrigger.value >= 0.25 { buttons |= 0x00000800 }
    if gamepad.leftThumbstickButton?.isPressed == true { buttons |= 0x00001000 }
    if gamepad.rightThumbstickButton?.isPressed == true { buttons |= 0x00002000 }
    if gamepad.buttonMenu.isPressed { buttons |= 0x00004000 }
    if gamepad.buttonOptions?.isPressed == true { buttons |= 0x00008000 }
    if gamepad.buttonHome?.isPressed == true { buttons |= 0x00010000 }

    var bytes = Data(count: 52)
    bytes.withUnsafeMutableBytes { raw in
      let ptr = raw.baseAddress!
      ptr.storeBytes(of: UInt16(0x5053).littleEndian, toByteOffset: 0, as: UInt16.self)
      ptr.storeBytes(of: UInt8(0x01), toByteOffset: 2, as: UInt8.self)
      ptr.storeBytes(of: UInt8(0x01), toByteOffset: 3, as: UInt8.self)
      ptr.storeBytes(of: sequenceNumber.littleEndian, toByteOffset: 4, as: UInt32.self)
      ptr.storeBytes(of: nowUs.littleEndian, toByteOffset: 8, as: UInt64.self)
      ptr.storeBytes(of: buttons.littleEndian, toByteOffset: 16, as: UInt32.self)
      ptr.storeBytes(of: Int16((max(-1.0, min(1.0, gamepad.leftThumbstick.xAxis.value)) * 32767.0).rounded()).littleEndian, toByteOffset: 20, as: Int16.self)
      ptr.storeBytes(of: Int16((max(-1.0, min(1.0, -gamepad.leftThumbstick.yAxis.value)) * 32767.0).rounded()).littleEndian, toByteOffset: 22, as: Int16.self)
      ptr.storeBytes(of: Int16((max(-1.0, min(1.0, gamepad.rightThumbstick.xAxis.value)) * 32767.0).rounded()).littleEndian, toByteOffset: 24, as: Int16.self)
      ptr.storeBytes(of: Int16((max(-1.0, min(1.0, -gamepad.rightThumbstick.yAxis.value)) * 32767.0).rounded()).littleEndian, toByteOffset: 26, as: Int16.self)
      ptr.storeBytes(of: UInt8((gamepad.leftTrigger.value * 255.0).rounded()).clamped(to: 0...255), toByteOffset: 28, as: UInt8.self)
      ptr.storeBytes(of: UInt8((gamepad.rightTrigger.value * 255.0).rounded()).clamped(to: 0...255), toByteOffset: 29, as: UInt8.self)
      ptr.storeBytes(of: controllerWireType(controller), toByteOffset: 50, as: UInt8.self)

      var batteryByte: UInt8 = 0x7F
      if let battery = controller.battery {
        let lvl = UInt8(Int((battery.batteryLevel * 100.0).rounded()).clamped(to: 0...100))
        let plugged = battery.batteryState == .charging || battery.batteryState == .full
        batteryByte = (plugged ? 0x80 : 0x00) | lvl
      }
      ptr.storeBytes(of: batteryByte, toByteOffset: 51, as: UInt8.self)
      ptr.storeBytes(of: Int16(4096).littleEndian, toByteOffset: 46, as: Int16.self)
    }
    sink(FlutterStandardTypedData(bytes: bytes))
  }

  private func playRumble(intensity: Float, durationSec: Double) -> Bool {
    guard let controller = GCController.controllers().first,
          let haptics = controller.haptics,
          let engine = haptics.createEngine(withLocality: .default) else {
      return false
    }
    do {
      hapticEngine = engine
      try engine.start()
      let event = CHHapticEvent(
        eventType: .hapticContinuous,
        parameters: [
          CHHapticEventParameter(parameterID: .hapticIntensity, value: max(0.05, min(1.0, intensity))),
          CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
        ],
        relativeTime: 0,
        duration: max(0.05, min(5.0, durationSec))
      )
      let pattern = try CHHapticPattern(events: [event], parameters: [])
      let player = try engine.makePlayer(with: pattern)
      try player.start(atTime: 0)
      return true
    } catch {
      return false
    }
  }
}

private extension Comparable {
  func clamped(to limits: ClosedRange<Self>) -> Self {
    min(max(self, limits.lowerBound), limits.upperBound)
  }
}
