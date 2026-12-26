package com.psbridge.ps_bridge_app

import android.content.Context
import android.content.Intent
import android.hardware.BatteryState
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.input.InputManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * Real Android controller plugin supporting:
 * - Sony VID 0x054C PIDs: 0x05C4 (DS4 v1), 0x09CC (DS4 v2), 0x0CE6 (DualSense), 0x0DF2 (DualSense Edge)
 * - InputManager hot-plug connect/disconnect detection
 * - KeyEvent / MotionEvent buttons, sticks, L2/R2 analog triggers, D-pad hat
 * - Composite SOURCE_TOUCHPAD 2-point tracking (1920x1080 DualSense / 1920x942 DS4)
 * - Android 12+ (API 31+) InputDevice.getSensorManager() (Gyro/Accel) & BatteryState
 */
class PsControllerPlugin(
    private val context: Context,
    messenger: BinaryMessenger
) : EventChannel.StreamHandler, MethodChannel.MethodCallHandler, InputManager.InputDeviceListener, SensorEventListener {

    companion object {
        const val EVENT_CHANNEL = "com.psbridge/controller/events"
        const val METHOD_CHANNEL = "com.psbridge/controller/methods"

        const val SONY_VID = 0x054C
        const val PID_DS4_V1 = 0x05C4
        const val PID_DS4_V2 = 0x09CC
        const val PID_DUALSENSE = 0x0CE6
        const val PID_DUALSENSE_EDGE = 0x0DF2

        private const val BTN_DPAD_UP = 0x00000001
        private const val BTN_DPAD_DOWN = 0x00000002
        private const val BTN_DPAD_LEFT = 0x00000004
        private const val BTN_DPAD_RIGHT = 0x00000008
        private const val BTN_CROSS = 0x00000010
        private const val BTN_CIRCLE = 0x00000020
        private const val BTN_SQUARE = 0x00000040
        private const val BTN_TRIANGLE = 0x00000080
        private const val BTN_L1 = 0x00000100
        private const val BTN_R1 = 0x00000200
        private const val BTN_L2_DIGITAL = 0x00000400
        private const val BTN_R2_DIGITAL = 0x00000800
        private const val BTN_L3 = 0x00001000
        private const val BTN_R3 = 0x00002000
        private const val BTN_OPTIONS = 0x00004000
        private const val BTN_SHARE_CREATE = 0x00008000
        private const val BTN_PS_HOME = 0x00010000
        private const val BTN_TOUCHPAD_CLICK = 0x00020000
    }

    private val inputManager = context.getSystemService(Context.INPUT_SERVICE) as InputManager
    private var eventSink: EventChannel.EventSink? = null
    private var selectedDeviceId: Int? = null
    private var activeSensorManager: SensorManager? = null

    private var seq: Int = 0
    private var buttons: Int = 0
    private var lx: Short = 0
    private var ly: Short = 0
    private var rx: Short = 0
    private var ry: Short = 0
    private var l2: Int = 0
    private var r2: Int = 0
    private var t0Active = false
    private var t0Id = 0
    private var t0X = 0
    private var t0Y = 0
    private var t1Active = false
    private var t1Id = 0
    private var t1X = 0
    private var t1Y = 0
    private var gx: Short = 0
    private var gy: Short = 0
    private var gz: Short = 0
    private var ax: Short = 0
    private var ay: Short = 4096
    private var az: Short = 0

    init {
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(this)
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(this)
        inputManager.registerInputDeviceListener(this, null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        emitControllerList()
        attachSensorsIfAvailable()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        detachSensors()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "listControllers" -> result.success(listGameControllers().map(::describeDevice))
            "selectController" -> {
                val id = call.argument<String>("deviceId")?.toIntOrNull()
                if (id != null) {
                    selectedDeviceId = id
                    attachSensorsIfAvailable()
                }
                result.success(null)
            }
            "triggerRumble" -> result.success(false)
            "openBluetoothSettings" -> {
                val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onInputDeviceAdded(deviceId: Int) {
        emitControllerList()
        if (selectedDeviceId == null) {
            selectedDeviceId = deviceId
            attachSensorsIfAvailable()
        }
    }

    override fun onInputDeviceRemoved(deviceId: Int) {
        if (selectedDeviceId == deviceId) {
            selectedDeviceId = null
            detachSensors()
        }
        eventSink?.success(mapOf("type" to "disconnected", "deviceId" to deviceId.toString()))
        emitControllerList()
    }

    override fun onInputDeviceChanged(deviceId: Int) = emitControllerList()

    fun handleKeyEvent(event: KeyEvent): Boolean {
        val device = event.device ?: return false
        if (!isPlayStationOrGamepad(device)) return false
        val mask = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> BTN_DPAD_UP
            KeyEvent.KEYCODE_DPAD_DOWN -> BTN_DPAD_DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> BTN_DPAD_LEFT
            KeyEvent.KEYCODE_DPAD_RIGHT -> BTN_DPAD_RIGHT
            KeyEvent.KEYCODE_BUTTON_A -> BTN_CROSS
            KeyEvent.KEYCODE_BUTTON_B -> BTN_CIRCLE
            KeyEvent.KEYCODE_BUTTON_X -> BTN_SQUARE
            KeyEvent.KEYCODE_BUTTON_Y -> BTN_TRIANGLE
            KeyEvent.KEYCODE_BUTTON_L1 -> BTN_L1
            KeyEvent.KEYCODE_BUTTON_R1 -> BTN_R1
            KeyEvent.KEYCODE_BUTTON_L2 -> BTN_L2_DIGITAL
            KeyEvent.KEYCODE_BUTTON_R2 -> BTN_R2_DIGITAL
            KeyEvent.KEYCODE_BUTTON_THUMBL -> BTN_L3
            KeyEvent.KEYCODE_BUTTON_THUMBR -> BTN_R3
            KeyEvent.KEYCODE_BUTTON_START -> BTN_OPTIONS
            KeyEvent.KEYCODE_BUTTON_SELECT -> BTN_SHARE_CREATE
            KeyEvent.KEYCODE_BUTTON_MODE -> BTN_PS_HOME
            else -> 0
        }
        if (mask == 0) return false
        buttons = if (event.action == KeyEvent.ACTION_DOWN) buttons or mask else buttons and mask.inv()
        emitFrame(device)
        return true
    }

    fun handleMotionEvent(event: MotionEvent): Boolean {
        val device = event.device ?: return false
        if (!isPlayStationOrGamepad(device)) return false

        if ((event.source and InputDevice.SOURCE_TOUCHPAD) == InputDevice.SOURCE_TOUCHPAD) {
            val maxY = if (classifyWireType(device) in 1..2) 941f else 1079f
            val xRange = device.getMotionRange(MotionEvent.AXIS_X, InputDevice.SOURCE_TOUCHPAD)
            val yRange = device.getMotionRange(MotionEvent.AXIS_Y, InputDevice.SOURCE_TOUCHPAD)
            val w = (xRange?.max ?: 1919f).coerceAtLeast(1f)
            val h = (yRange?.max ?: maxY).coerceAtLeast(1f)
            t0Active = false
            t1Active = false
            if (event.actionMasked != MotionEvent.ACTION_UP && event.actionMasked != MotionEvent.ACTION_CANCEL) {
                for (i in 0 until event.pointerCount.coerceAtMost(2)) {
                    val nx = ((event.getX(i) / w) * 1919f).roundToInt().coerceIn(0, 1919)
                    val ny = ((event.getY(i) / h) * maxY).roundToInt().coerceIn(0, maxY.toInt())
                    if (i == 0) {
                        t0Active = true
                        t0Id = event.getPointerId(i) and 0x7F
                        t0X = nx
                        t0Y = ny
                    } else {
                        t1Active = true
                        t1Id = event.getPointerId(i) and 0x7F
                        t1X = nx
                        t1Y = ny
                    }
                }
            }
            emitFrame(device)
            return true
        }

        lx = scaleAxis(event.getAxisValue(MotionEvent.AXIS_X))
        ly = scaleAxis(event.getAxisValue(MotionEvent.AXIS_Y))
        rx = scaleAxis(event.getAxisValue(MotionEvent.AXIS_Z))
        ry = scaleAxis(event.getAxisValue(MotionEvent.AXIS_RZ))
        l2 = (event.getAxisValue(MotionEvent.AXIS_LTRIGGER).coerceIn(0f, 1f) * 255f).roundToInt()
        r2 = (event.getAxisValue(MotionEvent.AXIS_RTRIGGER).coerceIn(0f, 1f) * 255f).roundToInt()

        val hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X)
        val hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y)
        buttons = buttons and (BTN_DPAD_UP or BTN_DPAD_DOWN or BTN_DPAD_LEFT or BTN_DPAD_RIGHT).inv()
        if (hatX < -0.5f) buttons = buttons or BTN_DPAD_LEFT
        if (hatX > 0.5f) buttons = buttons or BTN_DPAD_RIGHT
        if (hatY < -0.5f) buttons = buttons or BTN_DPAD_UP
        if (hatY > 0.5f) buttons = buttons or BTN_DPAD_DOWN

        if (l2 >= 64) buttons = buttons or BTN_L2_DIGITAL else buttons = buttons and BTN_L2_DIGITAL.inv()
        if (r2 >= 64) buttons = buttons or BTN_R2_DIGITAL else buttons = buttons and BTN_R2_DIGITAL.inv()

        emitFrame(device)
        return true
    }

    override fun onSensorChanged(event: SensorEvent?) {
        event ?: return
        when (event.sensor.type) {
            Sensor.TYPE_GYROSCOPE -> {
                gx = scaleMotion((event.values[0] * (180f / Math.PI.toFloat())) / 2000f)
                gy = scaleMotion((event.values[1] * (180f / Math.PI.toFloat())) / 2000f)
                gz = scaleMotion((event.values[2] * (180f / Math.PI.toFloat())) / 2000f)
            }
            Sensor.TYPE_ACCELEROMETER -> {
                ax = scaleMotion((event.values[0] / 9.80665f) / 8f)
                ay = scaleMotion((event.values[1] / 9.80665f) / 8f)
                az = scaleMotion((event.values[2] / 9.80665f) / 8f)
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    private fun attachSensorsIfAvailable() {
        detachSensors()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val dev = selectedDeviceId?.let { InputDevice.getDevice(it) } ?: listGameControllers().firstOrNull() ?: return
        val sm = dev.sensorManager
        val gyro = sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
        val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        if (gyro != null) sm.registerListener(this, gyro, SensorManager.SENSOR_DELAY_GAME)
        if (accel != null) sm.registerListener(this, accel, SensorManager.SENSOR_DELAY_GAME)
        activeSensorManager = sm
    }

    private fun detachSensors() {
        activeSensorManager?.unregisterListener(this)
        activeSensorManager = null
    }

    private fun listGameControllers(): List<InputDevice> = buildList {
        for (id in InputDevice.getDeviceIds()) {
            val device = InputDevice.getDevice(id) ?: continue
            if (isPlayStationOrGamepad(device)) add(device)
        }
    }

    private fun isPlayStationOrGamepad(device: InputDevice): Boolean {
        val sources = device.sources
        val isGamepad = (sources and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD ||
            (sources and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
        return device.vendorId == SONY_VID || isGamepad
    }

    private fun classifyWireType(device: InputDevice): Int {
        if (device.vendorId == SONY_VID) {
            return when (device.productId) {
                PID_DS4_V1 -> 0x01
                PID_DS4_V2 -> 0x02
                PID_DUALSENSE -> 0x03
                PID_DUALSENSE_EDGE -> 0x04
                else -> 0x0F
            }
        }
        return 0x0F
    }

    private fun readBattery(device: InputDevice): Pair<Int, Boolean> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val state: BatteryState = device.batteryState
            if (state.isPresent) {
                val pct = (state.capacity * 100f).roundToInt().coerceIn(0, 100)
                val charging = state.status == BatteryState.STATUS_CHARGING || state.status == BatteryState.STATUS_FULL
                return pct to charging
            }
        }
        return 0x7F to false
    }

    private fun describeDevice(device: InputDevice): Map<String, Any> {
        val (batteryLevel, charging) = readBattery(device)
        return mapOf(
            "deviceId" to device.id.toString(),
            "name" to device.name,
            "controllerType" to classifyWireType(device),
            "vendorId" to device.vendorId,
            "productId" to device.productId,
            "connectionType" to "bluetooth",
            "batteryLevel" to batteryLevel,
            "isCharging" to charging,
            "supportsMotion" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S),
            "supportsTouchpad" to ((device.sources and InputDevice.SOURCE_TOUCHPAD) == InputDevice.SOURCE_TOUCHPAD),
            "supportsRumble" to false,
        )
    }

    private fun emitControllerList() {
        eventSink?.success(
            mapOf(
                "type" to "controllers",
                "devices" to listGameControllers().map(::describeDevice),
            )
        )
    }

    private fun emitFrame(device: InputDevice) {
        val sink = eventSink ?: return
        seq += 1
        val nowUs = SystemClock.elapsedRealtimeNanos() / 1000L
        val (batteryLevel, charging) = readBattery(device)
        val batteryByte = ((if (charging) 0x80 else 0x00) or (batteryLevel and 0x7F)).toByte()

        val buf = ByteBuffer.allocate(52).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(0x5053.toShort())
        buf.put(0x01)
        buf.put(0x01)
        buf.putInt(seq)
        buf.putLong(nowUs)
        buf.putInt(buttons and 0x007FFFFF)
        buf.putShort(lx)
        buf.putShort(ly)
        buf.putShort(rx)
        buf.putShort(ry)
        buf.put(l2.toByte())
        buf.put(r2.toByte())
        buf.put(((if (t0Active) 0x80 else 0x00) or t0Id).toByte())
        putTouch(buf, if (t0Active) t0X else 0, if (t0Active) t0Y else 0)
        buf.put(((if (t1Active) 0x80 else 0x00) or t1Id).toByte())
        putTouch(buf, if (t1Active) t1X else 0, if (t1Active) t1Y else 0)
        buf.putShort(gx)
        buf.putShort(gy)
        buf.putShort(gz)
        buf.putShort(ax)
        buf.putShort(ay)
        buf.putShort(az)
        buf.put(classifyWireType(device).toByte())
        buf.put(batteryByte)

        sink.success(buf.array())
    }

    private fun putTouch(buf: ByteBuffer, x: Int, y: Int) {
        buf.put((x and 0xFF).toByte())
        buf.put((((x shr 8) and 0x0F) or ((y and 0x0F) shl 4)).toByte())
        buf.put(((y shr 4) and 0xFF).toByte())
    }

    private fun scaleAxis(value: Float): Short =
        (value.coerceIn(-1f, 1f) * 32767f).roundToInt().toShort()

    private fun scaleMotion(value: Float): Short =
        (value.coerceIn(-1f, 1f) * 32767f).roundToInt().toShort()

    fun dispose() {
        inputManager.unregisterInputDeviceListener(this)
        detachSensors()
    }
}
