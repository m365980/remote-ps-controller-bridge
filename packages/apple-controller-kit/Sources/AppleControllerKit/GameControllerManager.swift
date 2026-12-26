import Foundation
import GameController
#if canImport(CoreHaptics)
import CoreHaptics
#endif

/// Live `GameController.framework` discovery, hot-plug observer, high-rate polling engine,
/// and `CoreHaptics` rumble controller designed to plug directly into Flutter's
/// `EventChannel` and `MethodChannel`.
@MainActor
public final class GameControllerManager {
    public typealias SnapshotHandler = @Sendable (NormalizedSnapshot, Data) -> Void
    public typealias DevicesChangedHandler = @Sendable ([ControllerDeviceInfo]) -> Void

    private let mapper: GameControllerMapper
    private let notificationCenter: NotificationCenter

    private var controllersById: [String: GCController] = [:]
    private var idByObjectId: [ObjectIdentifier: String] = [:]
    private var activeControllerId: String?
    private var sequenceNumber: UInt32 = 0
    private var nextDeviceIndex: Int = 1

    private var connectObserver: NSObjectProtocol?
    private var disconnectObserver: NSObjectProtocol?
    private var pollingTimer: DispatchSourceTimer?
    private var isMonitoring: Bool = false

    #if canImport(CoreHaptics)
    private var hapticEngines: [String: CHHapticEngine] = [:]
    #endif

    /// Called on every polled input frame with both the typed snapshot and its 52-byte wire encoding.
    public var onSnapshot: SnapshotHandler?

    /// Called whenever a controller connects, disconnects, or is selected.
    public var onDevicesChanged: DevicesChangedHandler?

    public init(
        mapper: GameControllerMapper = GameControllerMapper(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.mapper = mapper
        self.notificationCenter = notificationCenter
    }

    /// Currently active controller identifier, if any.
    public var selectedControllerId: String? {
        activeControllerId
    }

    /// Snapshot list of all currently connected `GCController` devices.
    public func listControllers() -> [ControllerDeviceInfo] {
        controllersById
            .keys
            .sorted()
            .compactMap { id in
                guard let controller = controllersById[id] else { return nil }
                return GCControllerInputAdapter.deviceInfo(for: controller, id: id)
            }
    }

    /// Starts observing `GCController` connect/disconnect notifications and polling the active device.
    /// - Parameter pollingRateHz: Desired capture rate (`60`, `120`, or `250` Hz recommended; clamped to `1...250`).
    public func startMonitoring(pollingRateHz: Int = 120) {
        guard !isMonitoring else {
            updatePollingRate(pollingRateHz)
            return
        }
        isMonitoring = true

        // Enumerate already-paired controllers before attaching observers.
        for controller in GCController.controllers() {
            registerController(controller)
        }

        connectObserver = notificationCenter.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Safe: observer executes on `.main`, matching `@MainActor` isolation.
            let box = SendableNotificationObject(notification.object)
            MainActor.assumeIsolated {
                guard let controller = box.value as? GCController else { return }
                self?.registerController(controller)
            }
        }

        disconnectObserver = notificationCenter.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Safe: observer executes on `.main`, matching `@MainActor` isolation.
            let box = SendableNotificationObject(notification.object)
            MainActor.assumeIsolated {
                guard let controller = box.value as? GCController else { return }
                self?.unregisterController(controller)
            }
        }

        startPollingTimer(rateHz: pollingRateHz)
        notifyDevicesChanged()
    }

    /// Stops polling, removes notification observers, disables manual IMU sensors, and tears down haptics.
    public func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false

        pollingTimer?.cancel()
        pollingTimer = nil

        if let connectObserver {
            notificationCenter.removeObserver(connectObserver)
            self.connectObserver = nil
        }
        if let disconnectObserver {
            notificationCenter.removeObserver(disconnectObserver)
            self.disconnectObserver = nil
        }

        for controller in controllersById.values {
            GCControllerInputAdapter.deactivateMotion(for: controller)
        }

        #if canImport(CoreHaptics)
        for engine in hapticEngines.values {
            engine.stop(completionHandler: nil)
        }
        hapticEngines.removeAll()
        #endif
    }

    /// Updates the active polling rate without tearing down observers.
    public func updatePollingRate(_ pollingRateHz: Int) {
        guard isMonitoring else { return }
        startPollingTimer(rateHz: pollingRateHz)
    }

    /// Selects the active controller by ID for streaming and rumble output.
    @discardableResult
    public func selectActiveController(id: String) -> Bool {
        guard let controller = controllersById[id] else { return false }
        if let previousId = activeControllerId,
           previousId != id,
           let previous = controllersById[previousId] {
            GCControllerInputAdapter.deactivateMotion(for: previous)
        }
        activeControllerId = id
        GCControllerInputAdapter.activateMotionIfNeeded(for: controller)
        GCControllerInputAdapter.disableSystemGestures(for: controller)
        notifyDevicesChanged()
        return true
    }

    /// Captures and emits one frame from the active controller immediately.
    @discardableResult
    public func pollOnce() -> NormalizedSnapshot? {
        guard let activeId = activeControllerId,
              let controller = controllersById[activeId],
              let adapter = GCControllerInputAdapter(controller: controller, deviceId: activeId) else {
            return nil
        }

        sequenceNumber &+= 1
        if sequenceNumber == 0 { sequenceNumber = 1 }
        let timestampUs = DispatchTime.now().uptimeNanoseconds / 1_000
        let snapshot = mapper.map(
            source: adapter,
            sequenceNumber: sequenceNumber,
            timestampUs: timestampUs,
            msgType: .inputFrame
        )
        let encoded = snapshot.encode()
        onSnapshot?(snapshot, encoded)
        return snapshot
    }

    /// Triggers controller rumble using `CoreHaptics` (`CHHapticEngine`).
    /// - Parameters:
    ///   - lowFreqMotor: Left/heavy rumble motor intensity (`0...255`).
    ///   - highFreqMotor: Right/light rumble motor intensity (`0...255`).
    ///   - durationMs: Rumble duration in milliseconds (`10...5000`).
    /// - Returns: `true` if the haptic pattern was successfully scheduled on hardware.
    @discardableResult
    public func triggerRumble(
        lowFreqMotor: UInt8,
        highFreqMotor: UInt8,
        durationMs: Int
    ) async -> Bool {
        #if canImport(CoreHaptics)
        guard let activeId = activeControllerId,
              let controller = controllersById[activeId],
              let haptics = controller.haptics else {
            return false
        }

        let clampedDuration = max(0.01, min(5.0, Double(durationMs) / 1000.0))
        let lowNorm = Float(lowFreqMotor) / 255.0
        let highNorm = Float(highFreqMotor) / 255.0
        let intensity = max(lowNorm, highNorm)
        guard intensity > 0 else { return true }
        let sharpness = min(1.0, max(0.0, highNorm))

        do {
            let engine: CHHapticEngine
            if let existing = hapticEngines[activeId] {
                engine = existing
            } else {
                guard let created = haptics.createEngine(withLocality: .default) else {
                    return false
                }
                created.isAutoShutdownEnabled = true
                hapticEngines[activeId] = created
                engine = created
            }

            try await engine.start()

            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ],
                relativeTime: 0,
                duration: clampedDuration
            )
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    // MARK: - Private Lifecycle

    private func registerController(_ controller: GCController) {
        let objId = ObjectIdentifier(controller)
        guard idByObjectId[objId] == nil else { return }

        let id = "gc-\(nextDeviceIndex)"
        nextDeviceIndex += 1
        idByObjectId[objId] = id
        controllersById[id] = controller

        GCControllerInputAdapter.disableSystemGestures(for: controller)
        if activeControllerId == nil {
            activeControllerId = id
            GCControllerInputAdapter.activateMotionIfNeeded(for: controller)
        }

        notifyDevicesChanged()
    }

    private func unregisterController(_ controller: GCController) {
        let objId = ObjectIdentifier(controller)
        guard let id = idByObjectId.removeValue(forKey: objId) else { return }

        GCControllerInputAdapter.deactivateMotion(for: controller)
        controllersById.removeValue(forKey: id)
        mapper.resetDevice(id: id)

        #if canImport(CoreHaptics)
        if let engine = hapticEngines.removeValue(forKey: id) {
            engine.stop(completionHandler: nil)
        }
        #endif

        if activeControllerId == id {
            activeControllerId = controllersById.keys.sorted().first
            if let nextId = activeControllerId, let nextController = controllersById[nextId] {
                GCControllerInputAdapter.activateMotionIfNeeded(for: nextController)
            } else {
                // Emit a neutral zero-state frame on last controller disconnect.
                sequenceNumber &+= 1
                if sequenceNumber == 0 { sequenceNumber = 1 }
                let neutral = NormalizedSnapshot.neutral(
                    sequenceNumber: sequenceNumber,
                    timestampUs: DispatchTime.now().uptimeNanoseconds / 1_000
                )
                onSnapshot?(neutral, neutral.encode())
            }
        }

        notifyDevicesChanged()
    }

    private func startPollingTimer(rateHz: Int) {
        pollingTimer?.cancel()
        let clampedHz = max(1, min(250, rateHz))
        let intervalNs = UInt64(1_000_000_000 / clampedHz)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .nanoseconds(Int(intervalNs)), leeway: .microseconds(500))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                _ = self?.pollOnce()
            }
        }
        timer.resume()
        pollingTimer = timer
    }

    private func notifyDevicesChanged() {
        onDevicesChanged?(listControllers())
    }
}

private struct SendableNotificationObject: @unchecked Sendable {
    let value: Any?
    init(_ value: Any?) { self.value = value }
}
