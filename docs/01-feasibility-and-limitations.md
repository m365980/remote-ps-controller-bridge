# 01 — Technical Feasibility, OS Restrictions & PlayStation Input Injection Analysis

> **Project:** Remote PlayStation Controller Bridge  
> **Scope:** Engineering feasibility investigation of physical PS4 DualShock 4 & PS5 DualSense controller input capture on mobile devices (User B: iOS & Android) and real-time remote input injection into PlayStation 4 and PlayStation 5 consoles (User A).  
> **Non-Goal:** This system is strictly a **low-latency controller input & telemetry bridge**—it does **not** decode, render, or share console video/screen streams to User B.

---

## Executive Summary

A normal, unjailbroken/unrooted iOS or Android application **cannot directly impersonate an authenticated Bluetooth or USB DualShock 4 / DualSense controller to a PlayStation 4 or PlayStation 5 console** using public mobile OS APIs. Both mobile OS Bluetooth/USB sandboxes and Sony's hardware cryptographic controller authentication protocols forbid direct phone-to-console HID spoofing.

However, **capturing 100% of physical DualShock 4 and DualSense inputs on User B's smartphone via Bluetooth** (all digital buttons, analog thumbsticks, L2/R2 analog triggers, 2-point capacitive touchpad, 6-axis gyroscope/accelerometer IMU, controller model identity, and battery state) **is fully feasible** via native OS APIs (`GameController.framework` on iOS 14.5+; `InputManager` + `hid-playstation` `SensorManager` & `BatteryState` on Android 12+).

On User A's side (the PlayStation 4 / PlayStation 5 owner), real-time controller actions can be injected into both PS4 and PS5—including **native PS5 games**—without hardware modifications to the console by deploying a **pluggable PlayStation Input Bridge** on User A's local network:

1. **Primary Driver (Recommended — Zero Extra Hardware):** **Direct PS4/PS5 Remote Play Network Protocol Bridge (LAN Client / Daemon)**. By implementing Sony's Remote Play registration (`RP-Regist`), session control (`session_ctrl`), and **Takion UDP** transport protocol (as proven by open-source clients such as `chiaki-ng` and `pyremoteplay`), a lightweight daemon running on User A's LAN device/host sends encrypted `ControllerState` / `FeedbackState` & `FeedbackEvent` packets directly to the PS4 or PS5 over Gigabit Ethernet / Wi-Fi while discarding unrendered A/V UDP packets—achieving sub-2 ms local LAN injection latency with zero video decoding overhead and full native PS5 game support.
2. **Secondary Driver (Firmware-Resilient Desktop Fallback):** **PC Companion + Official Sony PS Remote Play + Kernel Virtual Gamepad** (`ViGEmBus` Virtual DualShock 4 on Windows / `uinput` DS4 HID on Linux).
3. **Tertiary Driver (Ultra-Low-Latency Physical Wire for PS4):** **USB Hardware HID Bridge** (`GIMX` / Raspberry Pi USB Gadget / ESP32-S3 + physical donor DualShock 4 for RSA-2048 challenge-response passthrough; limited on PS5 to PS4 backward-compatible titles due to the DualSense hardware security coprocessor).

---

## 1. iOS Technical Capabilities & Hard OS Restrictions

### 1.1 Native Controller Discovery & Profile Hierarchy (`GameController.framework`)

Apple's `GameController.framework` provides first-party Bluetooth Classic (BR/EDR) and USB-C/Lightning MFi/HID support for PlayStation controllers:

- **DualShock 4 (`CUH-ZCT1x` / `CUH-ZCT2x`):** Supported as `GCExtendedGamepad` since iOS 13.0; specialized profile **`GCDualShockGamepad`** introduced in **iOS 14.0**.
- **DualSense (`CFI-ZCT1W`) & DualSense Edge (`CFI-ZCP1`):** Specialized profile **`GCDualSenseGamepad`** introduced in **iOS 14.5** (DualSense Edge supported in iOS 16.4+).
- **Model & Identity Telemetry:**
  - `controller.productCategory`: Returns `"DualShock 4"` or `"DualSense"`.
  - `controller.vendorName`: Device-reported Bluetooth/USB product string (e.g., `" Wireless Controller"`, `"DualSense Wireless Controller"`).
  - Runtime type check (`controller.extendedGamepad is GCDualSenseGamepad` vs `GCDualShockGamepad`) deterministically distinguishes PS5 vs PS4 hardware.

### 1.2 Exact Button & Analog Axis Mappings (`GCDualShockGamepad` & `GCDualSenseGamepad`)

Both `GCDualShockGamepad` and `GCDualSenseGamepad` inherit from `GCExtendedGamepad`. Apple normalizes analog values as 32-bit `Float` properties and delivers event-driven callbacks via `valueChangedHandler` / `pressedChangedHandler` or atomic snapshots via `.capture()`.

| Physical PlayStation Input | `GameController.framework` Property | Type & Range | Behavioral Notes on iOS |
| :--- | :--- | :--- | :--- |
| **Cross ($\times$)** | `buttonA` | `GCControllerButtonInput` (`0.0` or `1.0`, `isPressed`) | Bottom face button |
| **Circle ($\bigcirc$)** | `buttonB` | `GCControllerButtonInput` (`0.0` or `1.0`, `isPressed`) | Right face button |
| **Square ($\square$)** | `buttonX` | `GCControllerButtonInput` (`0.0` or `1.0`, `isPressed`) | Left face button |
| **Triangle ($\triangle$)** | `buttonY` | `GCControllerButtonInput` (`0.0` or `1.0`, `isPressed`) | Top face button |
| **D-Pad (Up/Down/Left/Right)** | `dpad` (`up`, `down`, `left`, `right`, `xAxis`, `yAxis`) | `GCControllerDirectionPad` (`[-1.0, 1.0]`) | Supports 8-way diagonals |
| **L1 / R1 Bumpers** | `leftShoulder` / `rightShoulder` | `GCControllerButtonInput` (`0.0` or `1.0`, `isPressed`) | Digital shoulder buttons |
| **L2 / R2 Analog Triggers** | `leftTrigger` / `rightTrigger` | `GCControllerButtonInput` (`[0.0, 1.0]`, `isPressed`) | `GCDualSenseAdaptiveTrigger` subclass on DualSense |
| **Left Stick (LX / LY)** | `leftThumbstick.xAxis` / `.yAxis` | `GCControllerAxisInput` (`[-1.0, 1.0]`) | **Note Y polarity:** iOS `+1.0` = **Up**; PlayStation HID `0x00` = **Up**, `0xFF` = **Down** (must invert Y!) |
| **Right Stick (RX / RY)** | `rightThumbstick.xAxis` / `.yAxis` | `GCControllerAxisInput` (`[-1.0, 1.0]`) | **Note Y polarity:** iOS `+1.0` = **Up**; must invert Y for PlayStation wire/HID coordinates |
| **L3 / R3 Stick Clicks** | `leftThumbstickButton` / `rightThumbstickButton` | `GCControllerButtonInput?` (`isPressed`) | Non-nil on both DS4 and DualSense |
| **Options Button** | `buttonMenu` | `GCControllerButtonInput` (`isPressed`) | **Critical naming quirk:** Apple maps physical **Options** to `buttonMenu` |
| **Share (DS4) / Create (DS5)** | `buttonOptions` | `GCControllerButtonInput?` (`isPressed`) | **Critical naming quirk:** Apple maps physical **Share/Create** to `buttonOptions`; double/long press may trigger iOS screen recording unless disabled in iOS Game Controller settings |
| **PS Button (Home)** | `buttonHome` | `GCControllerButtonInput?` (`isPressed`) | Set `preferredSystemGestureState = .disabled` on `buttonHome`, `buttonMenu`, and `buttonOptions` so iOS does not swallow presses for App Library / Game Overlay |
| **Touchpad Physical Click** | `touchpadButton` | `GCControllerButtonInput` (`isPressed`) | Dedicated property on `GCDualShockGamepad` & `GCDualSenseGamepad` |
| **Mic Mute Button (DS5)** | *(Not on `GCDualSenseGamepad`)* | Hardware-local / unexposed | Handled internally by DualSense firmware over iOS Bluetooth; our UI must also provide an optional soft-button for Mute/PS if needed |

### 1.3 Two-Finger Capacitive Touchpad (`touchpadPrimary` & `touchpadSecondary`)

Both `GCDualShockGamepad` and `GCDualSenseGamepad` expose genuine two-finger multi-touch surface tracking:

- **`touchpadPrimary: GCControllerDirectionPad`** — First active finger contact.
- **`touchpadSecondary: GCControllerDirectionPad`** — Second active finger contact.
- **Coordinate Space & Normalization:**
  - `xAxis.value` $\in [-1.0, +1.0]$ (Left = $-1.0$, Center = $0.0$, Right = $+1.0$).
  - `yAxis.value` $\in [-1.0, +1.0]$ (Bottom = $-1.0$, Center = $0.0$, Top = $+1.0$).
  - **Active Touch Detection & Origin Caveat:** When no finger is touching the pad, `GameController` resets `(xAxis.value, yAxis.value)` to `(0.0, 0.0)`. A contact is active while `(xAxis.value != 0.0 || yAxis.value != 0.0)` (with touch-ID tracking incremented on each transition from inactive $\rightarrow$ active).
  - **Mapping to PlayStation Native 12-Bit Touchpad Space:**
    - DualShock 4 native resolution: **$1920 \times 942$** (`X: 0..1919`, `Y: 0..941`, top-left origin).
    - DualSense native resolution: **$1920 \times 1080$** (`X: 0..1919`, `Y: 0..1079`, top-left origin).
    - Conversion formula (inverting Apple's $+Y$ upward axis to PlayStation's $+Y$ downward axis):
      $$X_{\text{ps}} = \text{clamp}\left(\text{round}\left(\frac{x_{\text{ios}} + 1.0}{2.0} \times 1919\right), 0, 1919\right)$$
      $$Y_{\text{ps}} = \text{clamp}\left(\text{round}\left(\frac{1.0 - y_{\text{ios}}}{2.0} \times (H_{\text{ps}} - 1)\right), 0, H_{\text{ps}} - 1\right)$$

### 1.4 6-Axis Motion Sensors (`GCMotion`), Battery (`GCDeviceBattery`), Haptics & Adaptive Triggers

1. **`GCMotion` (`controller.motion`):**
   - Guaranteed non-nil on authentic DualShock 4 and DualSense controllers.
   - **Mandatory Manual Sensor Activation:** On DualShock 4 and DualSense, `motion.sensorsRequireManualActivation` returns **`true`**. By default, iOS leaves the controller's IMU powered down to conserve battery. The capture engine **must explicitly set `motion.sensorsActive = true`** when a gaming session or controller test starts, and set `motion.sensorsActive = false` when idle/disconnected.
   - **Available Sensor Channels:**
     - `motion.rotationRate` (`GCRotationRate`): 3-axis gyroscope angular velocity $(x, y, z)$ in **radians/second**.
     - `motion.acceleration` (`GCAcceleration`): Raw total linear acceleration $(x, y, z)$ in **$G$-units** ($1\,G \approx 9.80665\,\text{m/s}^2$), available on iOS 14.0+. (Note: `hasAttitudeAndRotationRate` / `hasAttitude` is `false` on DS4/DualSense because the controller does not fuse magnetometer attitude on-chip; raw `rotationRate` and `acceleration` / `gravity` + `userAcceleration` are used directly.)
   - **Coordinate Axes:** $+X$ points right, $+Y$ points up (out of the USB port), $+Z$ points out of the touchpad toward the player.
2. **Battery Telemetry (`controller.battery: GCDeviceBattery?`, iOS 14.0+):**
   - `batteryLevel`: `Float` in $[0.0, 1.0]$.
   - `batteryState`: `.discharging`, `.charging`, `.full`, or `.unknown`.
3. **Rumble / Haptics & DualSense Adaptive Triggers (Reverse Feedback Capability):**
   - `controller.haptics` (`GCDeviceHaptics`, iOS 14.0+) creates `CHHapticEngine` instances targeting `.leftHandle`, `.rightHandle`, or `.all` for low/high-frequency rumble feedback received back from User A's console.
   - `GCDualSenseGamepad.leftTrigger` / `rightTrigger` (`GCDualSenseAdaptiveTrigger`, iOS 14.5+) supports `.setModeFeedbackWithStartPosition(_:resistiveStrength:)`, `.setModeWeaponWithStartPosition(_:endPosition:resistiveStrength:)`, `.setModeVibrationWithStartPosition(_:amplitude:frequency:)`, and `.setModeOff()`.
   - Lightbar color can be set via `controller.light?.color = GCColor(red:green:blue:)` (iOS 14.0+) to indicate active bridge connection status.

### 1.5 Hard iOS OS Restrictions (Background Limits & Why Direct Console Spoofing Is Impossible)

1. **Foreground Execution Requirement:**
   - Although `GCController.shouldMonitorBackgroundEvents = true` exists (primarily for macOS / iPadOS Stage Manager multi-window focus), **iOS suspends standard backgrounded apps within seconds** and cuts `GameController` HID event delivery once the app leaves the foreground.
   - Therefore, User B's iOS app must remain in the **foreground** during active play (using `UIApplication.shared.isIdleTimerDisabled = true` with an optional OLED low-power dimmed HUD mode so the screen does not lock).
2. **No Bluetooth Classic (BR/EDR) HID Device Profile or L2CAP PSM Access:**
   - `CoreBluetooth.framework` (`CBPeripheralManager`) is strictly **Bluetooth Low Energy (BLE / GATT)** only.
   - PlayStation 4 and PlayStation 5 wireless controllers communicate over **Bluetooth Classic (BR/EDR) HID** using L2CAP PSM `0x0011` (HID_Control) and PSM `0x0013` (HID_Interrupt), paired with custom SDP records.
   - Unjailbroken iOS provides **zero public API** to advertise Bluetooth Classic HID descriptors, bind reserved L2CAP PSMs `0x0011`/`0x0013`, or act as a Bluetooth BR/EDR HID peripheral. (`ExternalAccessory.framework` only speaks MFi `iAP2` over certified Apple coprocessor accessories.)
3. **No USB Device / Gadget Mode:**
   - iOS USB-C / Lightning ports only expose USB Host mode drivers (DriverKit on iPadOS, restricted entitlements) and Apple USB multiplexers (`usbmuxd`). An iPhone cannot present custom USB HID descriptors (`VID 0x054C`) to a PS4/PS5 USB Host port.
4. **Sony Cryptographic Authentication:**
   - Even if raw Bluetooth/USB transport existed, User B's phone lacks Sony's per-controller hardware private keys required by PS4/PS5 challenge-response handshakes (detailed in Sections 2.4 & 3.3).

---

## 2. Android Technical Capabilities & Hard OS Restrictions

### 2.1 USB/Bluetooth Hardware IDs & Kernel Driver Evolution (`hid-playstation`)

Sony controllers enumerate on Android via Bluetooth Classic HID or USB OTG under Sony Corp. Vendor ID **`0x054C`**:

| Controller Model | Vendor ID (`VID`) | Product ID (`PID`) | Android Kernel Driver (Android 12+ / Linux 5.10+) | Legacy Driver (< Android 12) |
| :--- | :--- | :--- | :--- | :--- |
| **DualShock 4 v1** (`CUH-ZCT1x`) | `0x054C` | `0x05C4` | `hid-playstation` / `hid-sony` (`Vendor_054c_Product_05c4.kl`) | `hid-sony` / generic `hid-input` |
| **DualShock 4 v2** (`CUH-ZCT2x`) | `0x054C` | `0x09CC` | `hid-playstation` / `hid-sony` (`Vendor_054c_Product_09cc.kl`) | `hid-sony` / generic `hid-input` |
| **DualSense** (`CFI-ZCT1W`) | `0x054C` | `0x0CE6` | `hid-playstation` (`Vendor_054c_Product_0ce6.kl`) | Generic `hid-input` (**broken axis/button layout on many Android 10/11 ROMs**) |
| **DualSense Edge** (`CFI-ZCP1`) | `0x054C` | `0x0DF2` | `hid-playstation` (Android 13+ / backported kernels) | Generic `hid-input` |

> **Minimum Recommended Android Version for Full Feature Parity:** **Android 12 (API Level 31)** or newer. Sony's official upstream Linux `hid-playstation` driver and AOSP `.kl` key layouts were integrated in Android 12 along with `InputDevice.getSensorManager()` and `InputDevice.getBatteryState()`. On Android 10–11 (API 29–30), standard DualShock 4 buttons/sticks work over Bluetooth, DualSense over USB can be read directly via `UsbManager` raw HID reports (`0x01`), and Bluetooth DualSense without `hid-playstation` requires fallback axis/keycode remapping tables and lacks IMU/battery APIs.

### 2.2 `InputManager`, `KeyEvent` & `MotionEvent` Mappings (AOSP `hid-playstation`)

Under Android 12+ with `Vendor_054c_Product_09cc.kl` and `Vendor_054c_Product_0ce6.kl`, Android dispatches gamepad events from `InputDevice` (`SOURCE_GAMEPAD | SOURCE_JOYSTICK`):

- **Digital Buttons (`KeyEvent`):**
  - `KEYCODE_BUTTON_A` (`96`) $\rightarrow$ **Cross ($\times$)**
  - `KEYCODE_BUTTON_B` (`97`) $\rightarrow$ **Circle ($\bigcirc$)**
  - `KEYCODE_BUTTON_X` (`99`) $\rightarrow$ **Square ($\square$)**
  - `KEYCODE_BUTTON_Y` (`100`) $\rightarrow$ **Triangle ($\triangle$)**
  - `KEYCODE_BUTTON_L1` (`102`) / `KEYCODE_BUTTON_R1` (`103`) $\rightarrow$ **L1 / R1**
  - `KEYCODE_BUTTON_L2` (`104`) / `KEYCODE_BUTTON_R2` (`105`) $\rightarrow$ **L2 / R2 Digital Threshold**
  - `KEYCODE_BUTTON_THUMBL` (`106`) / `KEYCODE_BUTTON_THUMBR` (`107`) $\rightarrow$ **L3 / R3**
  - `KEYCODE_BUTTON_START` (`108`) $\rightarrow$ **Options**
  - `KEYCODE_BUTTON_SELECT` (`109`) $\rightarrow$ **Share (DS4) / Create (DualSense)**
  - `KEYCODE_BUTTON_MODE` (`110`) $\rightarrow$ **PS Button** *(Caveat: Some OEM Android launchers intercept `KEYCODE_BUTTON_MODE` as an OS Home shortcut if not consumed in `dispatchKeyEvent` or when the app lacks focus; an on-screen "Send PS Button" quick trigger must also be available in Active Session UI).*
  - Touchpad Click $\rightarrow$ Dispatched either as `KEYCODE_BUTTON_1` / mouse primary button (`MotionEvent.BUTTON_PRIMARY`) on the companion touchpad `InputDevice` (see Section 2.3).
- **Analog Axes (`MotionEvent` via `ACTION_MOVE` on `SOURCE_JOYSTICK`):**
  - Left Stick: `AXIS_X` ($[-1.0, +1.0]$, $+X$ right), `AXIS_Y` ($[-1.0, +1.0]$, **$+Y$ down** — matches PlayStation HID native Y polarity!).
  - Right Stick: `AXIS_Z` ($[-1.0, +1.0]$, $+Z$ right), `AXIS_RZ` ($[-1.0, +1.0]$, **$+RZ$ down**).
  - Analog Triggers: `AXIS_LTRIGGER` ($[0.0, 1.0]$) and `AXIS_RTRIGGER` ($[0.0, 1.0]$) (some older OEM `.kl` layouts also mirror triggers on `AXIS_BRAKE`/`AXIS_GAS` or `AXIS_RX`/`AXIS_RY`; querying `InputDevice.MotionRange` at device attach time enables automatic fallback detection).
  - D-Pad Hat: `AXIS_HAT_X` ($\{-1.0, 0.0, +1.0\}$) and `AXIS_HAT_Y` ($\{-1.0, 0.0, +1.0\}$), alongside `KEYCODE_DPAD_*` events.

### 2.3 Android 12+ Motion Sensors, Battery Telemetry & Touchpad Kernel Caveats

1. **6-Axis IMU via `InputDevice.getSensorManager()` (API 31+):**
   - `hid-playstation` splits the physical controller into composite kernel `evdev` nodes (gamepad node, motion sensor node, touchpad node) that Android groups under the same physical hardware descriptor (`InputDevice.getDescriptor()`).
   - Calling `inputDevice.getSensorManager()` returns a dedicated `SensorManager` bound strictly to the controller's onboard IMU (not the phone's internal IMU!):
     - `Sensor.TYPE_GYROSCOPE`: 3-axis angular velocity in **rad/s** (`SENSOR_DELAY_FASTEST` / `SENSOR_DELAY_GAME`; requires `HIGH_SAMPLING_RATE_SENSORS` permission in `AndroidManifest.xml` for $>200\,\text{Hz}$ polling on Android 12+).
     - `Sensor.TYPE_ACCELEROMETER`: 3-axis linear acceleration (including gravity) in **$\text{m/s}^2$**.
2. **Battery Level via `InputDevice.getBatteryState()` (API 31+):**
   - `BatteryState state = inputDevice.getBatteryState();`
   - `state.isPresent()` returns `true` when `hid-playstation` exposes `power_supply` sysfs over Bluetooth/USB; `state.getCapacity()` returns `float` $\in [0.0, 1.0]$ and `state.getStatus()` returns `BatteryManager.BATTERY_STATUS_*`.
   - *SELinux USB Note:* On some Android 12 devices, SELinux blocks `system_server` from reading USB-attached controller sysfs battery nodes while allowing Bluetooth HID battery reporting. Over USB OTG, direct `UsbManager` HID input report parsing provides 100% access if needed.
3. **Touchpad Multi-Touch Caveats on Android:**
   - The Linux `hid-playstation` driver registers the DualShock 4 / DualSense touchpad as a **distinct `evdev` multi-touch touchpad device** (`INPUT_PROP_BUTTONPAD`), which Android's `EventHub` exposes as a sibling `InputDevice` sharing the same `getDescriptor()` / `VendorId` / `ProductId` with `SOURCE_TOUCHPAD` and/or `SOURCE_MOUSE`.
   - **Critical Caveat:** By default, Android's `InputReader` translates an external `SOURCE_TOUCHPAD` into an on-screen mouse cursor (`SOURCE_MOUSE` relative pointer + gestures) rather than delivering raw `0..1919` $\times$ `0..1079` 2-finger coordinates to `onGenericMotionEvent`!
   - **Mitigation Strategy on Android:**
     1. Enumerate all `InputDevice` IDs matching `vendorId == 0x054C` and inspect `getSources()` for `SOURCE_TOUCHPAD` / `SOURCE_MOUSE`, capturing `MotionEvent` coordinates (`getX(pointerIndex)`, `getY(pointerIndex)`, `getPointerCount()`, `getButtonState() & BUTTON_PRIMARY`) normalized by `InputDevice.getMotionRange(AXIS_X/Y, SOURCE_TOUCHPAD)`, plus requesting pointer capture (`View.requestPointerCapture()`, API 26+) during Active Session mode so cursor movement stays locked inside the app.
     2. When connected via **USB OTG** (`UsbManager`), optionally claim the raw USB HID interface directly to read unfiltered 64-byte HID Input Report `0x01` (giving bit-exact 12-bit 2-finger touchpad coordinates, 6-axis IMU, and battery on **all** Android versions API 26+).

### 2.4 Why Android `BluetoothHidDevice` Cannot Directly Spoof a Controller to PS4 or PS5

Android 9 (API 28) introduced `android.bluetooth.BluetoothHidDevice`, which allows an Android phone to register a Bluetooth Classic BR/EDR HID SDP record and act as a Bluetooth keyboard, mouse, or generic gamepad to PCs/tablets. **Why can't User A's Android phone simply use `BluetoothHidDevice` to pair directly with User A's PS4 or PS5?**

1. **Proprietary USB Out-of-Band Link-Key Provisioning (`0x12` / `0x13` Feature Reports):**
   - Neither PS4 nor PS5 pairs with official DualShock 4 / DualSense controllers reliably as unauthenticated generic Bluetooth gamepads for full gameplay. Official pairing occurs over **USB** first: the console reads the controller's Bluetooth BD_ADDR via HID Feature Report `0x12` (DS4) / `0x09` (DualSense) and writes the console's BD_ADDR + a secret 16-byte Bluetooth **Link Key** via Feature Report `0x13` / `0x0A`. Android's `BluetoothHidDevice` API provides **no way to inject custom Bluetooth Classic link keys** into the ` Fluoride` / `Gabeldorsche` Bluetooth stack without root access.
2. **PS4 Periodic RSA-2048 Cryptographic Challenge-Response (~8-Minute Lockout):**
   - Even if a Bluetooth HID device enters inquiry pairing mode (`Share + PS`) and connects to a PS4 using a DualShock 4 HID Report Descriptor, the PS4 immediately initiates a cryptographic authentication loop using HID Feature Reports:
     - **`0xF0` (`SET_REPORT`)**: Console sends a 256-byte random challenge/nonce split across paged chunks.
     - **`0xF2` (`GET_REPORT`)**: Console polls signature computation status (`0x00` = ready, `0x10` = busy).
     - **`0xF1` (`GET_REPORT`)**: Console reads back a **1040-byte payload** containing an **RSA-2048 signature** over the nonce plus the controller's Sony-signed device certificate chain (generated inside the DualShock 4's onboard security chip / `jedi` key block).
   - Without Sony's private RSA-2048 signing key (which cannot be legally redistributed in an app and cannot be extracted without hardware dumps of a physical donor controller), any spoofed HID connection is **terminated by the PS4 after ~8 minutes** (or fails initial Bluetooth handshake after ~8 seconds if `0xF0/0xF1/0xF2` and Extended Report `0x11` CRC-32 `0x04C11DB7` trailers are malformed).
3. **PS5 DualSense Continuous Session Cryptography (Hard Block on Native PS5 Games):**
   - On PS5, Sony upgraded controller security with a dedicated hardware cryptographic coprocessor inside every DualSense. Beyond initial asymmetric challenge-response authentication, **native PS5 games reject inputs from any USB or Bluetooth HID peripheral that fails DualSense session authentication** (including official DualShock 4 controllers!). Thus, `BluetoothHidDevice` spoofing to a PS5 for PS5 games is cryptographically impossible.
4. **No Unrooted Android USB Gadget (`ConfigFS`) Access:**
   - Emulating a wired USB DualShock 4/DualSense from an Android phone's USB-C port requires writing custom descriptors to `/config/usb_gadget/` in Linux `ConfigFS`, which requires `root` privileges and still hits the exact same RSA-2048 / DualSense cryptographic wall above.

---

## 3. PlayStation 4 & PlayStation 5 Input Injection Evaluation (All 4 Approaches)

Because direct smartphone-to-console Bluetooth/USB HID spoofing is blocked by OS sandboxes and Sony hardware cryptography, we evaluate all four architectural mechanisms for delivering User B's controller inputs to User A's PlayStation 4 or PlayStation 5.

---

### Approach 1: Direct PS4/PS5 Remote Play Network Protocol Bridge (LAN Client / Daemon)

#### How It Works
Both PlayStation 4 and PlayStation 5 contain a built-in, always-available **Remote Play Server** inside the console OS (` Orbis OS` / `Prospero OS`). Critically, **Sony's Remote Play protocol authenticates the user at the network session layer via PSN Account ID + one-time 8-digit pairing PIN**, completely bypassing physical USB/Bluetooth hardware chip authentication—and **supports 100% of native PS5 games, PS4 games, system menus, 2-point touchpad, and 6-axis motion sensors!**

Open-source implementations (`chiaki` / `chiaki-ng` in C, `pyremoteplay` in Python) have fully documented and validated the protocol across modern PS4 (FW 7.0–12.x+) and PS5 (FW 1.0–10.x+) firmwares.

Because our project **does not share or render video**, a lightweight **Headless Remote Play Input Bridge** running on User A's LAN (either embedded as a local service on User A's host device/PC/Mac/Raspberry Pi or mobile companion on the same Wi-Fi/LAN subnet as the PS4/PS5) negotiates the minimum possible A/V bitrate/resolution (`360p` / `30fps`), **discards incoming UDP video/audio packets immediately in socket user-space without running an H.264/HEVC decoder**, and dedicates its real-time loop exclusively to transmitting encrypted **Takion controller input packets** as soon as frames arrive from User B!

#### Exact Protocol Phases, Ports & Cryptography

```mermaid
sequenceDiagram
    autonumber
    participant UserB as User B (Remote Player<br/>Phone + BT DS4/DualSense)
    participant P2P as WebRTC UDP DataChannel<br/>(or Binary WS Relay)
    participant Bridge as User A LAN Input Bridge<br/>(Headless Remote Play Driver)
    participant PS as User A PS4 / PS5 Console<br/>(Same LAN)

    Note over Bridge,PS: One-Time Pairing (RP-Regist)
    Bridge->>PS: TCP 9295 POST /sce/rp/regist (AES-128-CBC w/ 8-digit PIN + 64-bit PSN AccountId)
    PS-->>Bridge: 200 OK (Encrypted rpKey [16B] + registKey / Console MAC)

    Note over Bridge,PS: Per-Session Startup
    Bridge->>PS: UDP 987 (PS4) / UDP 9302 (PS5) DDP WAKEUP / SRCH Discovery
    Bridge->>PS: TCP 9295 GET /sce/rp/session/ctrl (RP-Auth HMAC + ECDH secp256r1 Key Exchange)
    PS-->>Bridge: Session ID + Negotiated Session Keys (AES-128-CTR / GMAC)
    Bridge->>PS: UDP 9297 Senkusha Handshake (Takion v9/v10 PS4 or v12 PS5 RTT + MTU Probe)
    Bridge->>PS: UDP 9296 Takion Stream Connect (Protobuf Control + Min Video Profile 360p/30)

    Note over UserB,PS: Real-Time Low-Latency Gameplay Loop (120–250 Hz)
    loop On Controller Input / 4–8 ms Tick
        UserB->>P2P: E2EE Binary ControllerInputFrame (~44–56 bytes)
        P2P->>Bridge: Decrypt & Validate Sequence / Watchdog
        Bridge->>PS: UDP 9296 Takion FEEDBACK_STATE / FEEDBACK_EVENT (AES-CTR + GMAC)
        PS-->>Bridge: UDP 9296 Video/Audio (Dropped Zero-Decode) + Haptic/Rumble Events
    end
```

1. **Console Discovery & Wakeup (`DDP` over UDP):**
   - **PS4 Port:** `UDP 987` (`DDP` version `00020020`).
   - **PS5 Port:** `UDP 9302` (`DDP` version `00030010`).
   - Supports broadcast/unicast `SRCH * HTTP/1.1` (returns console IP, host name, system version, and `200 Ok` awake vs `620 Server Standby` rest mode) and `WAKEUP * HTTP/1.1` (wakes console from Rest Mode using stored `registKey` credential).
2. **One-Time Console Registration (`RP-Regist` on `TCP 9295`):**
   - User A navigates on their PS4/PS5 to *Settings $\rightarrow$ System $\rightarrow$ Remote Play $\rightarrow$ Link Device* to display a temporary **8-digit PIN** (valid for 300 seconds) and provides their **64-bit PSN Account ID** (base64-encoded 8-byte little-endian integer).
   - Bridge derives an **AES-128-CBC** key and IV from the 8-digit PIN concatenated with Sony's static registration salt constants (`RP-Regist` key schedule) and sends `POST /sce/rp/regist` over `TCP 9295` (or `UDP 9295` registration discovery).
   - Console validates the PIN + PSN Account ID and returns an AES-encrypted response containing:
     - **`registKey`** (credential string used in subsequent session headers & wakeup packets).
     - **`rpKey`** (16-byte persistent secret shared key stored encrypted on User A's device for all future passwordless connections).
3. **Session Control & ECDH Key Exchange (`session_ctrl` on `TCP 9295`):**
   - Bridge connects to `TCP 9295`, requests `/sce/rp/session/ctrl`, authenticates `registKey` using **`rpKey` AES/HMAC** challenge (`RP-Nonce`), and performs an **ECDH (`secp256r1` / P-256)** ephemeral key exchange (`ecdh_pub` + HMAC signature) to derive forward-secret session encryption keys (`handshakeKey` / `secret`) for the Takion UDP session.
4. **Senkusha Probe (`UDP 9297`) & Main Takion Transport (`UDP 9296`):**
   - **Senkusha (`UDP 9297`):** Quick temporary Takion connection using Protobuf (`TakionMessage`) to measure LAN RTT (typically $<1\,\text{ms}$) and path MTU before closing.
   - **Main Takion Stream (`UDP 9296`):** Multiplexed UDP protocol carrying Protobuf control messages, incoming A/V chunks (immediately dropped without allocation/decoding), incoming rumble/trigger/haptic notifications, and **outgoing controller input packets**:
     - **`FEEDBACK_STATE` (Periodic / High-Rate State Packet, `0x1C` = 28 bytes payload in Takion v9–v12):** Carries 16-bit/32-bit `buttons` bitmask (Cross, Circle, Square, Triangle, D-Pad, L1, R1, L2/R2, L3, R3, Options, Share/Create, PS, Touchpad click), `left_x` (`int16`), `left_y` (`int16`), `right_x` (`int16`), `right_y` (`int16`), `l2_state` (`uint8`), `r2_state` (`uint8`), and **6-axis motion/orientation fields** (`gyro_x/y/z`, `accel_x/y/z`, quaternion orientation).
     - **`FEEDBACK_EVENT` (Discrete Touchpad Event Packet):** Carries 2-finger capacitive touchpad pointer updates (`pointer_id`, `is_active`, 12-bit `x` $\in [0..1919]$, 12-bit `y` $\in [0..941/1079]$) immediately upon touch down/move/up.
     - Every Takion packet is encrypted with **AES-128-CTR** and authenticated with a truncated **AES-128-GMAC** (or HMAC) tag keyed by monotonic packet key-pos counters.

#### PS4 vs. PS5 Protocol Differences in Approach 1

| Protocol Parameter | PlayStation 4 (`FW 8.0+`) | PlayStation 5 (`Prospero`) |
| :--- | :--- | :--- |
| **Discovery & Wakeup Port** | `UDP 987` (`DDP 00020020`) | `UDP 9302` (`DDP 00030010`) |
| **Session Ctrl & Regist Port** | `TCP 9295` | `TCP 9295` |
| **Takion Stream / Senkusha** | `UDP 9296` / `UDP 9297` | `UDP 9296` / `UDP 9297` (plus extended `9303–9305` when used) |
| **Takion Protocol Version** | Version `9` / `10` (`RP-Version: 9.0` / `10.0`) | Version `12` (`RP-Version: 12.0` / PS5 target flag) |
| **Native Game Compatibility** | 100% of PS4 games & OS UI | **100% of native PS5 games**, PS4 games & OS UI |
| **Haptics / Rumble Return** | Standard dual-motor rumble intensities | Rumble + DualSense trigger/haptic data packets |

#### Limitations & Edge Cases of Approach 1
- **Single Remote Play Session Limit:** A PS4/PS5 supports **one active Remote Play connection at a time**. While User A plays locally looking at their TV/monitor connected to the PS4/PS5 via HDMI, User B's remote inputs control the signed-in Remote Play profile seamlessly! (If User A wants local **couch co-op alongside** User B, User A simply turns on a local physical controller logged into a *second* local PSN/guest profile on the console while User B drives the Remote Play profile—a well-known PlayStation co-op feature.)
- **HDCP / Media Apps:** Protected streaming media apps (Netflix, Blu-ray playback) pause or block Remote Play inputs while open; games and the PlayStation Home UI work universally.
- **Firmware Protocol Maintenance:** Major PlayStation firmware updates occasionally bump Takion `RP-Version` constants (though v9/v10 on PS4 and v12 on PS5 have remained remarkably stable across years of `chiaki-ng` releases). This motivates keeping **Approach 2** as a pluggable fallback driver.

---

### Approach 2: PC Companion + Official Sony PS Remote Play + Virtual Gamepad (`ViGEmBus` / `uinput`)

#### How It Works
User A runs a lightweight **PC Companion Bridge** alongside Sony's **official PS Remote Play desktop application** (Windows or macOS, or `chiaki-ng` on Linux):
1. User A's PC Companion receives User B's `ControllerInputFrame` stream over WebRTC UDP DataChannel (or WebSocket Relay).
2. On **Windows**, the PC Companion talks to the signed kernel-mode **`ViGEmBus` (`Nefarius Virtual Gamepad Emulation Bus`)** driver via `vigemclient` (`vigem_target_ds4_alloc()` / `vigem_target_ds4_update_ex()`), instantiating a virtual **Sony DualShock 4 (`VID 0x054C, PID 0x05C4`)** HID device in Windows.
   - Note: `DS4_REPORT_EX` in `ViGEmBus` supports **full buttons, analog sticks, L2/R2 analog triggers, 2-finger capacitive touchpad coordinates, and 6-axis gyroscope + accelerometer bytes**!
   - *(Optional background-focus enhancement on Windows: tools/hooks or keeping Official PS Remote Play focused ensure Sony's app reads HID inputs continuously while User A watches their TV via HDMI).*
3. On **Linux**, `/dev/uinput` creates a kernel-level virtual DualShock 4 / DualSense HID device (`054c:09cc` or `054c:0ce6`) consumed by `chiaki-ng`.

#### Strengths & Trade-offs
- **Strengths:** 100% immune to Remote Play cryptographic changes when paired with Sony's official Windows PS Remote Play client; supports **all native PS5 and PS4 games**.
- **Weaknesses:** Requires User A to have a **Windows PC** (or Linux PC) powered on during the session, installs a kernel driver (`ViGEmBus`, which is stable and Microsoft-signed, though retired upstream in favor of successor virtual HID drivers), and Sony's official Windows app decodes video on the PC (consuming ~3–8% GPU/CPU) and typically requires window focus unless paired with a focus shim—making **Approach 1 superior as the default headless driver**.

---

### Approach 3: USB / Hardware HID Bridge (`GIMX` / Raspberry Pi USB Gadget / ESP32-S3 + Donor Auth)

#### How It Works
A small physical hardware adapter plugs directly into the PS4 or PS5 front/rear **USB port**:
- **Hardware Topology:** Either a **GIMX (`Game Input MultipleXer`)** USB adapter (`ATmega32U4` + USB-UART wired to a PC/Raspberry Pi running `gimx --src 127.0.0.1:51914` network UDP listener), a **Raspberry Pi Zero 2 W / Pi 4** using Linux USB `ConfigFS` (`libcomposite` raw HID gadget), or an **ESP32-S3** (native USB OTG TinyUSB HID + Wi-Fi) with a USB Host port (`MAX3421E` or second MCU) connected to a **physical donor DualShock 4 controller**.
- **Cryptographic Passthrough Mechanism:**
  - The USB gadget presents an exact DualShock 4 USB HID descriptor (`054c:09cc`) and streams 64-byte USB Input Reports (`0x01`) at **250 Hz – 1000 Hz** (1–4 ms USB polling interval) synthesized from User B's network packets.
  - Whenever the PlayStation console issues USB control transfers for HID Feature Reports **`0xF0` (Challenge), `0xF1` (Signature), or `0xF2` (Status)**, the adapter transparently **proxies those control packets to the physical donor DualShock 4** plugged into its secondary port, returning the donor chip's authentic RSA-2048 signature to the console so the ~8-minute timeout never triggers.

#### Critical PS5 Native Game Limitation
- **Works flawlessly on PS4** (all games) and **on PS5 for PS4 backward-compatible games**.
- **FAILS on native PS5 games** unless using specialized commercial licensed/reverse-engineered DualSense security hardware: native PS5 software refuses DualShock 4 controllers even when cryptographically authenticated, requiring full DualSense hardware cryptographic session signing.
- Furthermore, requires User A to purchase/flash external microcontroller hardware and dedicate a wired donor controller. Best supported as an **optional `GimxUdpDriver` plugin** (GIMX already defines a clean binary UDP network input protocol!) for competitive PS4 players who want physical USB wire injection without Remote Play.

---

### Approach 4: Direct Smartphone-to-Console Bluetooth or USB Spoofing

#### Verdict: **IMPOSSIBLE on Unjailbroken iOS & Unrooted Android**
As proven in Sections 1.5 and 2.4:
- **iOS:** Blocks Bluetooth Classic HID peripheral profiles (`L2CAP PSM 0x0011/0x0013`) and USB Gadget descriptors completely at the XNU / `bluetoothd` sandbox level.
- **Android:** `BluetoothHidDevice` cannot perform PS4/PS5 USB out-of-band `0x12/0x13` link-key provisioning, cannot sign PS4's ~8-minute `0xF0/0xF1/0xF2` RSA-2048 challenge without Sony private keys, and cannot pass PS5's DualSense hardware security coprocessor checks for native PS5 games.
- **Design Rule:** We **reject** Approach 4 completely and make zero false promises that a standalone smartphone app can pair directly as a Bluetooth controller to an unmodified PS4/PS5 without a network/Remote Play or USB bridge.

---

## 4. Comprehensive Comparison Matrix & Recommended Architecture

### 4.1 Side-by-Side Evaluation of All 4 Approaches

| Evaluation Criterion | Approach 1: Direct Remote Play LAN Protocol Bridge *(Primary)* | Approach 2: PC Companion + Official Remote Play + `ViGEmBus` | Approach 3: USB Hardware Bridge (`GIMX` / Pi + Donor DS4) | Approach 4: Direct Phone-to-Console BT/USB Spoofing |
| :--- | :--- | :--- | :--- | :--- |
| **Feasibility on Stock Console & Mobile OS** | **Yes (100% Feasible)** | **Yes (100% Feasible)** | **Partial** (Requires custom hardware) | **Impossible** (Blocked by OS & Sony crypto) |
| **Native PS5 Games Support** | **Yes (Full DualSense/RP support)** | **Yes (Via Official RP app)** | **No** (PS4 games only unless custom DS5 auth chip) | **No** |
| **PS4 Games & Console UI Support** | **Yes (100%)** | **Yes (100%)** | **Yes (100%)** | **No** |
| **Extra Hardware Required by User A** | **None** (Runs on User A's existing LAN computer/device or User A's smartphone on same Wi-Fi as PS4/PS5!) | **Windows PC** on same LAN | **Microcontroller/Pi USB Adapter + Wired Donor DS4** | None (if it worked, which it cannot) |
| **Full Buttons, Sticks & L2/R2 Analog** | **Yes** | **Yes** | **Yes** | N/A |
| **2-Point Capacitive Touchpad** | **Yes** (`FEEDBACK_EVENT` 12-bit X/Y) | **Yes** (`DS4_REPORT_EX` touch points) | **Yes** (USB Report `0x01` bytes 35–42) | N/A |
| **6-Axis Gyroscope & Accelerometer** | **Yes** (`FEEDBACK_STATE` IMU fields) | **Yes** (`DS4_REPORT_EX` gyro/accel) | **Yes** (USB Report `0x01` bytes 13–24) | N/A |
| **Added Local Injection Latency (User A LAN $\rightarrow$ Console)** | **~1–3 ms** (Wired Ethernet LAN UDP) / **~3–7 ms** (5 GHz Wi-Fi) | **~4–10 ms** (`ViGEmBus` $\rightarrow$ Sony App $\rightarrow$ LAN UDP) | **~1–2 ms** (Local UDP $\rightarrow$ 250–1000 Hz USB HID) | N/A |
| **Host CPU / Battery Overhead on User A** | **Minimal (< 2% CPU)** — Zero video decoding (A/V UDP packets dropped) | **Moderate (5–12% CPU/GPU)** — Official Sony app decodes video | **Minimal (< 1% CPU)** | N/A |
| **Resilience to Console Firmware Updates** | **High** (Open-source `chiaki-ng` Takion v9–v12 spec; modular version negotiation) | **Very High** (Sony updates official client automatically) | **Very High on PS4** (USB HID spec frozen) | N/A |

### 4.2 Recommended Practical Architecture: Pluggable `IPlayStationInputDriver` Bridge

To maximize accessibility (zero extra hardware required for 95%+ of users) while preserving rock-solid firmware resilience and enthusiast hardware extensibility, the **PlayStation Input Bridge** module on User A's side must define a clean, SOLID hardware-abstraction interface (`IPlayStationInputDriver`) with **three concrete, pluggable backends**:

1. **`RemotePlayLanDriver` (Default / Primary — Zero Extra Hardware):**
   - Implements DDP discovery/wakeup (`UDP 987` PS4 / `UDP 9302` PS5), one-time PIN + PSN Account ID `RP-Regist` pairing (`TCP 9295`), `session_ctrl` ECDH handshake, and headless **Takion UDP (`UDP 9296/9297`)** `FeedbackState` + `FeedbackEvent` transmission.
   - Can run either inside a cross-platform **User A Bridge Daemon / Desktop Companion** (macOS, Windows, Linux, Raspberry Pi on Ethernet) **or directly on User A's smartphone** when connected to the same local Wi-Fi subnet as their PS4/PS5!
   - Drops incoming A/V stream packets immediately at the UDP socket layer so zero CPU/GPU or battery is wasted on video decoding.
2. **`VirtualGamepadCompanionDriver` (Desktop Fallback Driver):**
   - Feeds standardized `ControllerInputFrame` state into a virtual DualShock 4 (`ViGEmBus` on Windows / `uinput` on Linux) for consumption by Sony's official PS Remote Play desktop client should a future PS5 firmware introduce a temporary breaking change to Takion before open-source protocol constants are updated.
3. **`GimxUdpHardwareDriver` (Enthusiast Physical USB Adapter Driver):**
   - Streams `ControllerInputFrame` packets over local UDP in `GIMX` network-controller binary packet format (`127.0.0.1` or LAN IP of a Raspberry Pi / ESP32-S3 USB HID gadget), giving PS4 tournament/low-latency enthusiasts a physical USB wire path with zero Remote Play session dependency.

---

## 5. Mandatory Safety, Latency & Edge-Case Requirements Derived from Feasibility Analysis

Our protocol and OS findings impose five mandatory engineering invariants on the system architecture (`docs/02-system-architecture-and-mvp.md`):

1. **Compact Binary Wire Serialization (No JSON Input Frames):**
   - At 120–250 Hz polling (4–8 ms intervals) with 6-axis IMU + 2-point touchpad active, JSON serialization adds ~350–600 bytes/packet plus GC jitter. A packed binary `ControllerInputFrame` (~44–56 bytes) over **WebRTC unordered unreliable UDP DataChannel (`ordered: false, maxRetransmits: 0`)** (with low-overhead Binary WebSocket Relay fallback when symmetric NAT blocks STUN/hole-punching) keeps wire bandwidth under **90 kbps** and eliminates head-of-line TCP blocking.
2. **Coordinate & Unit Normalization Contract:**
   - **Thumbsticks (`LX, LY, RX, RY`):** Canonicalize iOS (`+Y` up) and Android (`+Y` down) at capture time to a single canonical convention (**`int16` $[-32768, +32767]$ where $+X$ = Right and $+Y$ = Down**, matching Sony DualShock 4 / DualSense HID & Takion native polarity!).
   - **Analog Triggers (`L2, R2`):** Canonicalize `[0.0, 1.0]` float to **`uint8` $[0, 255]$** (matching Sony HID & Takion).
   - **2-Point Touchpad:** Canonicalize to **`uint16` (12-bit effective) $X \in [0, 1919]$, $Y \in [0, 1079]$** (top-left origin; scaled $Y \times \frac{942}{1080}$ automatically when injecting into a PS4 target) plus 1-bit `active` flag and 7-bit rolling `touchId` per finger.
   - **6-Axis IMU:** Canonicalize Gyroscope to **rad/s** (or fixed-point `int16` at $0.001\,\text{rad/s}$ LSB $\rightarrow \pm 32.76\,\text{rad/s} \approx \pm 1877^\circ/\text{s}$ range) and Accelerometer to **$\text{m/s}^2$ or milli-$G$** (`int16` at $0.001\,G$ LSB $\rightarrow \pm 32.76\,G$ range, dividing Android $\text{m/s}^2$ by $9.80665$).
3. **Stuck-Button Prevention Watchdog (Dead-Man Switch):**
   - Over unreliable UDP, if User B's network drops or their phone OS suspends the app while `R2` (accelerate/shoot) or `Left Stick` is held, the PlayStation would otherwise keep executing the last received `FEEDBACK_STATE` indefinitely!
   - **Requirement:** User A's PlayStation Input Bridge **must run a hardware-independent Dead-Man Watchdog timer**: if no valid, newer-sequence input/heartbeat frame arrives from User B within **`120 ms`** (or immediately upon WebRTC/WebSocket disconnect), the bridge **must synthesize and transmit an explicit neutral/zeroed `ControllerState`** (all buttons `0`, triggers `0`, sticks centered `(0, 0)`, touchpad touches released `active = false`, gyro/accel `0`) to the PlayStation console.
4. **Explicit iOS `GCMotion.sensorsActive` Lifecycle & Foreground Keep-Awake:**
   - User B's iOS capture module must explicitly toggle `motion.sensorsActive = true` on session start, set `preferredSystemGestureState = .disabled` on `buttonHome`/`buttonMenu`/`buttonOptions`, and keep the screen awake (`isIdleTimerDisabled = true`) so iOS never suspends Bluetooth HID polling mid-match.
5. **On-Screen Auxiliary System Button Strip (`PS`, `Touchpad Click`, `Share/Create`, `Options`):**
   - Because certain Android OEM ROMs intercept `KEYCODE_BUTTON_MODE` (PS button) at the window-manager level before apps receive it, User B's **Active Gaming Session screen** must include a non-intrusive auxiliary system-button bar (`PS Home`, `Touchpad Click`, `Share/Create`, `Options`) alongside physical controller capture so 100% of console system actions are reachable on every Android OEM skin.
