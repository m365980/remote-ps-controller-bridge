# 02 — System Architecture, Binary Wire Protocol & MVP Specification

**Project:** Remote PlayStation Controller Bridge (`remote-ps-controller-bridge`)  
**Document Scope:** Pre-Coding End-to-End Engineering Architecture, Technology Stack, Binary Wire & Security Protocol, Clean SOLID Module Boundaries, Hardware/Software Matrix, and Incremental Build & Automated Verification Plan  
**Companion Document:** [`01-feasibility-and-limitations.md`](./01-feasibility-and-limitations.md)

---

## 1. End-to-End Concept & System Topology

### 1.1 System Purpose & Scope Boundary
**Remote PlayStation Controller Bridge** is a specialized, ultra-low-latency physical controller input bridge—**not** a video or screen-sharing application. It enables **User B (Remote Player)** to pair a physical Sony PlayStation 4 **DualShock 4** or PlayStation 5 **DualSense / DualSense Edge** controller to their smartphone via Bluetooth (or USB-C OTG) and transmit 100% of physical controller inputs over the internet in real time to **User A (PlayStation Owner)**, where those inputs are translated into authenticated controller actions executed by User A's PlayStation 4 or PlayStation 5 console.

Because unjailbroken iOS and unrooted Android devices cannot directly spoof a cryptographically authenticated Bluetooth Classic HID or USB DualShock 4 / DualSense controller to a PS4/PS5 console (see [`01-feasibility-and-limitations.md`](./01-feasibility-and-limitations.md)), User A runs a lightweight **PlayStation Input Bridge** daemon on the same local area network (LAN) as the target PS4/PS5 (on macOS, Windows, Linux, or a Raspberry Pi/mini-PC), controlled and monitored from User A's mobile app.

### 1.2 End-to-End Topology Diagram

```mermaid
flowchart LR
    subgraph UserB_Edge["User B — Remote Player Edge"]
        DS["Physical DualShock 4 / DualSense\n(BT Classic / BLE / USB-C)"]
        B_Native["Native OS Capture Layer\niOS Swift GameController\nAndroid Kotlin InputManager + SensorManager"]
        B_App["Flutter Mobile App (User B)\nBinary Serializer + X25519 E2EE\nTelemetry + 10-Screen UI"]
        DS -->|"120-250 Hz HID"| B_Native
        B_Native -->|"Zero-Copy EventChannel\nRaw Snapshot"| B_App
    end

    subgraph Cloud_Control["Signaling, Auth & Relay Backend (Node.js + TS)"]
        AuthAPI["REST API + JWT Auth\nProfiles, Friends, Session Codes"]
        SigWS["WebRTC Signaling (SDP / Trickle ICE)\n+ STUN / TURN Credential Vending"]
        RelayWS["Zero-Knowledge Binary WS Relay\n(TCP_NODELAY, 80-Byte Opaque E2EE Frames)"]
    end

    subgraph UserA_LAN["User A — PlayStation Owner LAN"]
        A_App["Flutter Mobile App (User A)\nSession Host, PIN Pairing, HUD & Diagnostics"]
        Bridge["PlayStation Input Bridge (Node.js + TS)\nX25519 E2EE Decrypt + Anti-Replay\n120 ms Stuck-Button Watchdog"]
        D_RP["Driver 1 (Primary): Direct PS4/PS5\nRemote Play LAN Protocol (Takion UDP)\nZero Extra Hardware — Drops A/V"]
        D_VG["Driver 2 (Secondary): Virtual DS4\n(ViGEmBus Win / uinput Linux)\n+ Official Sony PS Remote Play"]
        D_GX["Driver 3 (Tertiary): GIMX UDP v7.1\n(0x01 Big-Endian Axis Reports)\n+ USB Adapter & Donor DS4"]
        Console["Target PlayStation 4 or PlayStation 5\n(Gigabit Ethernet Recommended)"]

        A_App <-->|"LAN Control / Telemetry WS"| Bridge
        Bridge --> D_RP
        Bridge --> D_VG
        Bridge --> D_GX
        D_RP -->|"TCP 9295 + Takion UDP 9296/9297"| Console
        D_VG -->|"Official RP Tunnel"| Console
        D_GX -->|"Physical USB HID"| Console
    end

    B_App <-->|"HTTPS / WSS"| AuthAPI
    A_App <-->|"HTTPS / WSS"| AuthAPI
    B_App <-->|"WSS Signaling"| SigWS
    Bridge <-->|"WSS Signaling"| SigWS

    B_App ==>|"PRIMARY: P2P WebRTC UDP DataChannel\n(ordered: false, maxRetransmits: 0)\n80-Byte E2EE Input Frames"| Bridge
    B_App -.->|"FALLBACK: Binary WebSocket Relay\n(Symmetric NAT / UDP Blocked)"| RelayWS
    RelayWS -.->|"80-Byte E2EE Input Frames"| Bridge
```

### 1.3 Complete Session Lifecycle & Data Flow

```mermaid
sequenceDiagram
    autonumber
    actor UB as User B (Remote Player)
    participant AppB as User B Mobile App
    participant Srv as Backend (Auth / Signaling / Relay)
    participant AppA as User A Mobile App
    participant Brg as User A PS Input Bridge (LAN)
    participant PS as PS4 / PS5 Console

    Note over AppA,PS: One-Time Console Registration (RP-Regist on TCP 9295)
    AppA->>Brg: Discover LAN PS4/PS5 (UDP SRCH 987 / 9302) & Submit 8-Digit PIN + PSN ID
    Brg->>PS: POST /sce/rp/regist (PIN-derived AES-128-CBC)
    PS-->>Brg: Persist encrypted rpKey + registKey

    Note over UB,PS: Session Creation & Invitation
    AppA->>Srv: POST /api/v1/sessions (Create Private Session)
    Srv-->>AppA: 6-Char Session Code (Crockford Base32) + Host Session Token
    AppA->>Brg: Bind Session Token & Wake/Connect PS4/PS5 Takion Session
    Brg->>PS: UDP WAKEUP + TCP 9295 /sce/rp/session/ctrl + Takion UDP Handshake
    AppA->>Srv: Send Friend Invite Notification to User B (or share 6-Char Code)
    Srv-->>AppB: Push / Live WS Invite Banner

    Note over AppB,Brg: Join, NAT Traversal & Ephemeral E2EE Key Exchange
    UB->>AppB: Connect Bluetooth DualSense/DS4 & Accept Invite / Enter 6-Char Code
    AppB->>Srv: POST /api/v1/sessions/join -> Authorized Peer Ticket
    AppB->>Srv: WebRTC SDP Offer + Trickle ICE Candidates (STUN / TURN)
    Srv->>Brg: Forward SDP Offer + ICE Candidates
    Brg->>Srv: WebRTC SDP Answer + Trickle ICE Candidates
    Srv->>AppB: Forward SDP Answer + ICE Candidates
    AppB<-->Brg: DTLS/SCTP DataChannel Open (ordered:false, maxRetransmits:0)
    AppB->>Brg: KEY_EXCHANGE_INIT (Ephemeral X25519 PubKey_B + Transcript Nonce)
    Brg->>AppB: KEY_EXCHANGE_ACK (Ephemeral X25519 PubKey_A + Transcript MAC)
    Note over AppB,Brg: HKDF-SHA256 derives directional AEAD keys (key_B_to_A, key_A_to_B) + 6-digit SAS

    Note over UB,PS: Real-Time Hot Input Loop (60 / 120 / 250 Hz)
    loop Every Input Change or 8 ms Keepalive
        UB->>AppB: Physical Button / Stick / Trigger / Touchpad / Gyro Input
        AppB->>Brg: 80-Byte EncryptedEnvelope(52-Byte ControllerInputFrame)
        Brg->>Brg: AEAD Verify -> 64-Bit Anti-Replay -> Bounds Check -> Reset 120ms Watchdog
        Brg->>PS: Takion UDP FeedbackState / FeedbackEvent (A/V Packets Dropped)
    end

    Note over AppB,PS: Dead-Man Safety on Packet Drop (>120 ms)
    AppB-xBrg: Network Drop / Disconnect (>120 ms Silence)
    Brg->>PS: Watchdog Fires 3x Neutral Safe Frames (All Buttons/Axes/Triggers = 0)
```

### 1.4 NAT Traversal Strategy & End-to-End Latency Budget
1. **Primary Transport — P2P WebRTC Unreliable UDP DataChannel:**
   - Configured strictly as **unreliable, unordered datagram mode** (`ordered: false, maxRetransmits: 0`) over UDP/DTLS/SCTP (`SCTP_PARTIAL_RELIABILITY_REXMIT = 0`).
   - Eliminates TCP head-of-line (HoL) blocking: if sequence `#1042` drops on the WAN, sequence `#1043` (`8 ms` later) is delivered immediately to the bridge instead of stalling behind retransmission timers.
   - Uses public/self-hosted **STUN** (`stun:stun.l.google.com:19302` + configurable STUN pool) for Server-Reflexive (`srflx`) UDP hole punching across Full-Cone, Restricted-Cone, and Port-Restricted NATs (~82–88% of residential/mobile paths).
2. **Secondary Transport — Zero-Knowledge Binary WebSocket / TURN Relay Fallback:**
   - When one or both peers sit behind strict **Symmetric NAT** (common on carrier-grade 4G/5G CGNAT) or enterprise UDP-blocking firewalls, ICE candidate checking detects failure within `2,500 ms` (or parallel hot-standby readiness) and routes the exact same **80-byte E2EE `EncryptedEnvelope`** frames over the backend's `TCP_NODELAY` Binary WebSocket Relay (`perMessageDeflate: false`) or configured `coturn` UDP/TLS relay.
   - Because encryption is end-to-end between User B's client and User A's PlayStation Input Bridge, the relay server switches opaque binary buffers by `sessionId` in `< 0.1 ms` without inspecting or decrypting controller state.

| Pipeline Stage | Typical P2P Latency | Relay Fallback Latency | Design Optimization |
| :--- | :---: | :---: | :--- |
| Physical DS4/DualSense -> Smartphone BT HID | `2.0 – 4.5 ms` | `2.0 – 4.5 ms` | Native OS interrupt callbacks (USB-C OTG reduces to `0.5 – 1.0 ms`) |
| Native EventChannel -> Binary Pack + AEAD Encrypt | `0.15 – 0.40 ms` | `0.15 – 0.40 ms` | Pre-allocated 80-byte `Uint8List`/`Buffer`, zero JSON/UTF-8 allocation |
| WAN Transit (User B <-> User A Bridge) | `10.0 – 32.0 ms` | `22.0 – 55.0 ms` | Unordered WebRTC UDP (`maxRetransmits: 0`); `TCP_NODELAY` on WS fallback |
| Bridge AEAD Decrypt + Validation + Takion Pack | `0.15 – 0.35 ms` | `0.15 – 0.35 ms` | Native `node:crypto` C++/OpenSSL boring-fast AEAD + fixed `DataView` |
| LAN Bridge -> PS4/PS5 Ethernet Injection | `0.50 – 1.50 ms` | `0.50 – 1.50 ms` | Direct LAN UDP unicast (`9296`/`9297`); zero video decoding overhead |
| **Total End-to-End Physical-to-Console Latency** | **`12.8 – 38.8 ms`** | **`24.8 – 61.8 ms`** | **Sub-3-frame latency at 60 fps (`< 50 ms` target achieved on P2P)** |

---

## 2. Evidence-Based Technology Stack Selection

### 2.1 Verified Local Build & Verification Toolchain Inventory
All technology choices are grounded in both hardware/OS protocol feasibility **and** empirical verification against the actual SDKs installed on the development host (`macos_arm64`):

| Toolchain / SDK | Local Status & Exact Version | Path / Notes | Architectural Impact |
| :--- | :--- | :--- | :--- |
| **Flutter & Dart** | **Installed** — `Flutter 3.47.8` (stable), `Dart 3.13.7` | `/Users/mac/development/flutter/bin` | Enables genuine cross-platform Flutter mobile/desktop client (`flutter analyze`, `flutter test`). |
| **Node.js & npm** | **Installed** — `node v26.13.0`, `npm 11.20.0` | `/usr/local/bin/node`, `/usr/local/bin/npm` | Use **npm workspaces** (`pnpm`/`yarn` absent). Node 26 natively includes `node:sqlite`, `node:crypto` (`x25519`, `chacha20-poly1305`, `aes-256-gcm`), `node:dgram`, and `node:test`. |
| **Swift & Xcode** | **Installed** — `Apple Swift 6.4.2`, `Xcode 27.2 (27B52)` | `/usr/bin/swift`, `/usr/bin/xcodebuild` | Compiles and tests real `GameController.framework` (`GCDualShockGamepad`, `GCDualSenseGamepad`, `GCMotion`, `GCDeviceBattery`) natively via SwiftPM. |
| **CocoaPods (`pod`)** | **Not Installed** | Absent from `PATH` | **Critical constraint:** Mobile app MUST enable Flutter Swift Package Manager (`flutter config --enable-swift-package-manager`) and implement iOS/macOS controller `MethodChannel`/`EventChannel` directly in `Runner` + SwiftPM without legacy CocoaPods-only plugins. |
| **Java & Android SDK** | **Installed** — `OpenJDK 25.0.3`, `adb 1.0.41`, Android SDK `36`/`37.0` | `/usr/bin/java`, `~/Library/Android/sdk` | Compiles Android Kotlin native `InputManager` + `SensorManager` + `BatteryState` channels via `./gradlew`. |
| **SQLite & Docker** | **Installed** — `sqlite3 3.54.0`, `Docker 29.9.3` | `/usr/bin/sqlite3`, Docker.app | Instant zero-daemon local DB persistence via Node 26 `node:sqlite` (`WAL` mode) + optional containerized PostgreSQL parity. |
| **Rust / Go / psql** | **Not Installed** | Absent | Avoid Rust/Go build dependencies; implement backend and PS Input Bridge in high-performance TypeScript on Node.js 26. |

### 2.2 Selected Stack by Subsystem

#### A. Cross-Platform Mobile Application (`apps/mobile_app`)
- **UI & Client Core:** **Flutter 3.47.8 (`Dart 3.13.7`)** with **Riverpod** (compile-safe Dependency Injection & reactive state management) and custom low-overhead `CustomPainter` renderers for the 60/120 fps Controller Testing Visualizer and Network Performance charts.
- **Native iOS / iPadOS / macOS Controller Layer (`Swift 6.4.2` + `GameController.framework`):**
  - Implemented directly inside the iOS/macOS host target (`PsGameControllerPlugin.swift`) and extracted into a standalone SwiftPM package (`packages/apple-controller-kit`) so `swift test` verifies native mapping logic directly in CI/local runs without CocoaPods.
  - Uses `GCController.controllers()`, `NSNotification.Name.GCControllerDidConnect` / `DidDisconnect`, `GCDualShockGamepad`, `GCDualSenseGamepad` (explicitly mapping Apple's `buttonMenu` -> `BTN_OPTIONS`, `buttonOptions` -> `BTN_SHARE_CREATE`, `buttonHome` -> `BTN_PS_HOME`, and inverting Apple's `+Y = Up` thumbstick/touchpad axis polarity to PlayStation HID `-Y = Up` / top-left origin `1920x942` DS4 & `1920x1080` DualSense), `GCMotion` (`sensorsRequireManualActivation` checked -> `sensorsActive = true` for `rotationRate` + `acceleration`), and `GCDeviceBattery`.
  - Streams pre-packed binary `FlutterStandardTypedData(bytes:)` snapshots across `FlutterEventChannel("com.psbridge/controller/events")` to eliminate map-boxing garbage collection on every input tick.
- **Native Android Controller Layer (`Kotlin` + Android SDK API 31+ / backwards-compatible API 29 fallback):**
  - Implemented directly in `android/app/src/main/kotlin/.../PsControllerPlugin.kt` using `InputManager.InputDeviceListener`, `KeyEvent`, `MotionEvent` (`AXIS_X`, `AXIS_Y`, `AXIS_Z`, `AXIS_RZ`, `AXIS_LTRIGGER`, `AXIS_RTRIGGER`, `AXIS_HAT_X`, `AXIS_HAT_Y`), composite child `SOURCE_TOUCHPAD` pointer tracking for 2-finger coordinates, Android 12+ `InputDevice.getSensorManager()` (`Sensor.TYPE_GYROSCOPE`, `Sensor.TYPE_ACCELEROMETER`), and `InputDevice.getBatteryState()`.
  - Detects Sony Vendor ID `0x054C` and Product IDs `0x05C4` (DS4 v1), `0x09CC` (DS4 v2), `0x0CE6` (DualSense), and `0x0DF2` (DualSense Edge).
- **Client Cryptography & Real-Time Transport:**
  - `ByteData` / `Uint8List` zero-allocation binary wire codec (100% byte-compatible with `@ps-bridge/shared-protocol`).
  - `cryptography` (pure Dart X25519 + ChaCha20-Poly1305 + AES-256-GCM + HKDF-SHA256 — compiles everywhere with zero CocoaPods/CMake FFI friction).
  - Pluggable `IRealtimeTransport`: WebRTC UDP DataChannel (`ordered: false, maxRetransmits: 0`, SwiftPM-compatible) + Direct Encrypted UDP Datagram transport (LAN/desktop/CLI testing) + Binary WebSocket Relay transport (`web_socket_channel` / `dart:io` `WebSocket` with ` CompressionOptions.compressionOff` and `TCP_NODELAY`).

#### B. Signaling, Relay, Auth & Session Backend (`packages/backend-server`)
- **Runtime & Language:** **Node.js v26.13.0 + TypeScript 5.x** (strict mode, ESM, npm workspaces).
- **HTTP & WebSocket Engine:** Native `node:http` / Fastify-style clean router + `ws` (`perMessageDeflate: false`, `socket.setNoDelay(true)` on upgrade).
- **Authentication & Security:** `node:crypto` `scrypt` password hashing (N=16384, r=8, p=1, 32-byte random salt), stateless `JWT` access tokens (`HMAC-SHA256` / `Ed25519`, 15-minute TTL) + revocable rotating refresh tokens (SHA-256 hashed in DB, 7-day TTL).
- **Persistence Layer:** Clean Repository Pattern (`IUserRepository`, `IFriendRepository`, `ISessionRepository`) backed by **Node 26 built-in `node:sqlite` (`DatabaseSync`, WAL mode)** out-of-the-box for zero-dependency local execution, plus an interchangeable `PostgresRepository` implementation for multi-instance horizontal scaling.

#### C. PlayStation Input Bridge (`packages/ps-bridge`)
- **Runtime & Language:** **Node.js v26.13.0 + TypeScript 5.x** sharing `@ps-bridge/shared-protocol`.
- **Networking & Crypto:** `node:dgram` (low-latency UDP sockets for Sony Remote Play discovery, wakeup, Takion feedback stream, and GIMX v7.1 output), `node:http` / `node:net` (TCP `9295` `RP-Regist` and session control), `node:crypto` (AES-128-CBC/CTR/GCM for Sony Remote Play + X25519/ChaCha20-Poly1305 for User B E2EE), and `node-datachannel` / WebRTC + `ws` client for peer transport.
- **Pluggable Output Drivers (`IPlayStationOutputDriver`):**
  1. `RemotePlayLanDriver` (Direct PS4/PS5 LAN Remote Play protocol — zero extra hardware, drops incoming A/V UDP packets immediately).
  2. `VirtualGamepadDriver` (Local IPC/UDP feeder for Windows `ViGEmBus` Virtual DS4 / Linux `uinput` DS4 + official Sony PS Remote Play app).
  3. `GimxUdpDriver` (GIMX Network API v7.1 UDP sender to USB hardware adapter + donor DS4).
  4. `MockConsoleLoopbackDriver` (Full telemetry-recording virtual PS4/PS5 target for deterministic automated integration/E2E tests).

---

## 3. Binary Wire Protocol & Security Specification

> [!IMPORTANT]
> **Zero JSON on the Input Hot Path:** JSON serialization is strictly prohibited for controller input frames and ping/pong telemetry. Every input state update is packed into a fixed **52-byte little-endian `ControllerInputFrame`** wrapped inside an **80-byte authenticated `EncryptedEnvelope`**. At `120 Hz`, full 19-button + 4-axis + 2-trigger + 2-finger touchpad + 6-axis IMU + battery E2EE streaming consumes just **`9.6 KB/s` (`76.8 kbps`)**—an **8.1x reduction** compared to JSON (~650 bytes/frame) with zero GC pressure.

### 3.1 Message Types (`msgType` Registry)

| `msgType` (Hex) | Name | Plaintext Size | Encrypted Wire Size | Direction | Purpose |
| :---: | :--- | :---: | :---: | :---: | :--- |
| `0x01` | `INPUT_FRAME` | `52 B` | `80 B` | `User B -> Bridge` | Real-time physical DualShock 4 / DualSense input snapshot |
| `0x02` | `INPUT_KEEPALIVE` | `52 B` | `80 B` | `User B -> Bridge` | Periodic heartbeat (`every 50 ms` when idle) preventing 120 ms watchdog trip |
| `0x10` | `PING` | `24 B` | `52 B` | `Bidirectional` | Monotonic microsecond timestamp probe for RTT, jitter & clock offset |
| `0x11` | `PONG` | `24 B` | `52 B` | `Bidirectional` | Immediate echo of `PING` carrying receiver processing delta |
| `0x20` | `KEY_EXCHANGE_INIT` | `72 B` (cleartext handshake) | `72 B` | `User B -> Bridge` | Ephemeral X25519 public key + session binding nonce + cipher capabilities |
| `0x21` | `KEY_EXCHANGE_ACK` | `104 B` (cleartext handshake) | `104 B` | `Bridge -> User B` | Ephemeral X25519 public key + selected cipher + HKDF transcript HMAC |
| `0x30` | `RUMBLE_FEEDBACK` | `12 B` | `40 B` | `Bridge -> User B` | Optional low/high frequency motor rumble intensity (`uint8` left/right) |
| `0x3F` | `SESSION_CLOSE` | `8 B` | `36 B` | `Bidirectional` | Graceful teardown (immediately triggers neutral zero-state on Bridge) |

### 3.2 Exact Byte-Level Layout: `ControllerInputFrame` (52 Bytes Plaintext, Little-Endian)

All multi-byte integers in `ControllerInputFrame` use **Little-Endian** byte order (matching native ARM64 iOS/Android/Apple Silicon and x86_64 memory layout for single-instruction `DataView`/`ByteData` reads and writes), except for the inner 24-bit Sony HID-compatible 2-point touchpad coordinates detailed below. Every 32-bit and 64-bit field sits on a natural 4-byte or 8-byte boundary.

```text
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|         magic (0x5053)        | version(0x01) | msgType(0x01) |  Bytes 0..3
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        sequenceNumber                         |  Bytes 4..7   (uint32 LE)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                                                               |
+                         timestampUs                           +  Bytes 8..15  (uint64 LE)
|                                                               |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                           buttons                             |  Bytes 16..19 (uint32 LE)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|          leftStickX           |          leftStickY           |  Bytes 20..23 (int16 LE x2)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|         rightStickX           |         rightStickY           |  Bytes 24..27 (int16 LE x2)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|   l2Trigger   |   r2Trigger   | touch0StatId  |  touch0X_lo   |  Bytes 28..31
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|t0Y_lo |t0X_hi |  touch0Y_hi   | touch1StatId  |  touch1X_lo   |  Bytes 32..35
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|t1Y_lo |t1X_hi |  touch1Y_hi   |             gyroX             |  Bytes 36..39
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|             gyroY             |             gyroZ             |  Bytes 40..43 (int16 LE x2)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|            accelX             |            accelY             |  Bytes 44..47 (int16 LE x2)
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|            accelZ             |controllerType | batteryStatus |  Bytes 48..51
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

#### Field-by-Field Specification Table

| Offset | Size | Type | Field Name | Domain / Encoding / Validation Rule |
| :---: | :---: | :---: | :--- | :--- |
| `0..1` | `2 B` | `uint16 LE` | `magic` | Must equal `0x5053` (`'S'`, `'P'` in LE / `"PS"` tag). Reject otherwise. |
| `2` | `1 B` | `uint8` | `version` | Protocol version `0x01`. Reject unsupported versions. |
| `3` | `1 B` | `uint8` | `msgType` | `0x01` (`INPUT_FRAME`) or `0x02` (`INPUT_KEEPALIVE`). |
| `4..7` | `4 B` | `uint32 LE` | `sequenceNumber` | Monotonically increasing counter per session starting at `1`. |
| `8..15` | `8 B` | `uint64 LE` | `timestampUs` | Sender monotonic clock in microseconds (`elapsedRealtimeNanos / 1000` or `mach_continuous_time`). |
| `16..19` | `4 B` | `uint32 LE` | `buttons` | 23 active digital button bits + 9 reserved zero bits (`(buttons & 0xFF800000) === 0`). |
| `20..21` | `2 B` | `int16 LE` | `leftStickX` (`LX`) | `[-32767, +32767]`; `-32767` = full left, `0` = center, `+32767` = full right (`-32768` clamped). |
| `22..23` | `2 B` | `int16 LE` | `leftStickY` (`LY`) | `[-32767, +32767]`; `-32767` = full up, `0` = center, `+32767` = full down (PlayStation HID axis polarity). |
| `24..25` | `2 B` | `int16 LE` | `rightStickX` (`RX`) | `[-32767, +32767]`; `-32767` = full left, `0` = center, `+32767` = full right. |
| `26..27` | `2 B` | `int16 LE` | `rightStickY` (`RY`) | `[-32767, +32767]`; `-32767` = full up, `0` = center, `+32767` = full down. |
| `28` | `1 B` | `uint8` | `l2Trigger` | `[0..255]`; `0` = fully released, `255` = fully depressed. |
| `29` | `1 B` | `uint8` | `r2Trigger` | `[0..255]`; `0` = fully released, `255` = fully depressed. |
| `30` | `1 B` | `uint8` | `touch0StatusId` | Bit 7 (`0x80`): `1` = Finger 0 active, `0` = inactive. Bits `6..0` (`0x00..0x7F`): 7-bit touch tracking ID. |
| `31..33` | `3 B` | `uint24` | `touch0XY` | Packed 12-bit `X` (`0..1919`) & 12-bit `Y` (`0..1079` DualSense / `0..941` DS4):<br>`b[31] = X & 0xFF`; `b[32] = ((X >> 8) & 0x0F) | ((Y & 0x0F) << 4)`; `b[33] = (Y >> 4) & 0xFF`. When inactive, `X = 0, Y = 0`. |
| `34` | `1 B` | `uint8` | `touch1StatusId` | Bit 7 (`0x80`): `1` = Finger 1 active, `0` = inactive. Bits `6..0`: 7-bit touch tracking ID. |
| `35..37` | `3 B` | `uint24` | `touch1XY` | Packed 12-bit `X` (`0..1919`) & 12-bit `Y` (`0..1079` / `0..941`), identical bit layout to `touch0XY`. |
| `38..39` | `2 B` | `int16 LE` | `gyroX` | Pitch angular velocity, full-scale `±2000.0 deg/s` (`LSB = 2000 / 32767 deg/s ≈ 0.0010653 rad/s`). |
| `40..41` | `2 B` | `int16 LE` | `gyroY` | Yaw angular velocity, full-scale `±2000.0 deg/s`. |
| `42..43` | `2 B` | `int16 LE` | `gyroZ` | Roll angular velocity, full-scale `±2000.0 deg/s`. |
| `44..45` | `2 B` | `int16 LE` | `accelX` | X linear acceleration (including gravity), full-scale `±8.0 G` (`LSB = 8.0 / 32767 G ≈ 0.002395 m/s²`). |
| `46..47` | `2 B` | `int16 LE` | `accelY` | Y linear acceleration, full-scale `±8.0 G` (`+1.0 G = +4096` at flat rest). |
| `48..49` | `2 B` | `int16 LE` | `accelZ` | Z linear acceleration, full-scale `±8.0 G`. |
| `50` | `1 B` | `uint8` | `controllerType` | `0x01` = DS4 v1 (`054c:05c4`), `0x02` = DS4 v2 (`054c:09cc`), `0x03` = DualSense (`054c:0ce6`), `0x04` = DualSense Edge (`054c:0df2`), `0x0F` = Generic Test Gamepad. |
| `51` | `1 B` | `uint8` | `batteryStatus` | Bit 7 (`0x80`): `1` = charging/wired, `0` = discharging. Bits `6..0`: `0..100` battery %, or `0x7F` (`127`) if unknown. |

#### `buttons` 32-Bit Bitmask Definition (Offset `16..19`)

| Bit | Hex Mask | Constant Name | PS4 DualShock 4 | PS5 DualSense / Edge |
| :-: | :--- | :--- | :--- | :--- |
| `0` | `0x00000001` | `BTN_DPAD_UP` | D-Pad Up | D-Pad Up |
| `1` | `0x00000002` | `BTN_DPAD_DOWN` | D-Pad Down | D-Pad Down |
| `2` | `0x00000004` | `BTN_DPAD_LEFT` | D-Pad Left | D-Pad Left |
| `3` | `0x00000008` | `BTN_DPAD_RIGHT` | D-Pad Right | D-Pad Right |
| `4` | `0x00000010` | `BTN_CROSS` | Cross ($\times$) | Cross ($\times$) |
| `5` | `0x00000020` | `BTN_CIRCLE` | Circle ($\bigcirc$) | Circle ($\bigcirc$) |
| `6` | `0x00000040` | `BTN_SQUARE` | Square ($\square$) | Square ($\square$) |
| `7` | `0x00000080` | `BTN_TRIANGLE` | Triangle ($\triangle$) | Triangle ($\triangle$) |
| `8` | `0x00000100` | `BTN_L1` | L1 Shoulder | L1 Shoulder |
| `9` | `0x00000200` | `BTN_R1` | R1 Shoulder | R1 Shoulder |
| `10` | `0x00000400` | `BTN_L2_DIGITAL` | L2 Digital (`l2 >= threshold`) | L2 Digital (`l2 >= threshold`) |
| `11` | `0x00000800` | `BTN_R2_DIGITAL` | R2 Digital (`r2 >= threshold`) | R2 Digital (`r2 >= threshold`) |
| `12` | `0x00001000` | `BTN_L3` | Left Stick Click (L3) | Left Stick Click (L3) |
| `13` | `0x00002000` | `BTN_R3` | Right Stick Click (R3) | Right Stick Click (R3) |
| `14` | `0x00004000` | `BTN_OPTIONS` | Options | Options |
| `15` | `0x00008000` | `BTN_SHARE_CREATE` | Share | Create |
| `16` | `0x00010000` | `BTN_PS_HOME` | PS Button | PS Button |
| `17` | `0x00020000` | `BTN_TOUCHPAD_CLICK` | Touchpad Physical Click | Touchpad Physical Click |
| `18` | `0x00040000` | `BTN_MIC_MUTE` | *(0 / Unused)* | Mic Mute Button |
| `19` | `0x00080000` | `BTN_EDGE_FN_L` | *(0 / Unused)* | DualSense Edge Left `Fn` |
| `20` | `0x00100000` | `BTN_EDGE_FN_R` | *(0 / Unused)* | DualSense Edge Right `Fn` |
| `21` | `0x00200000` | `BTN_EDGE_PADDLE_L` | *(0 / Unused)* | DualSense Edge Left Back Paddle |
| `22` | `0x00400000` | `BTN_EDGE_PADDLE_R` | *(0 / Unused)* | DualSense Edge Right Back Paddle |
| `23..31` | `0xFF800000` | `RESERVED_ZERO` | **Must be `0`** (enforced) | **Must be `0`** (enforced) |

*(Invalid D-Pad opposite bit combinations `UP+DOWN` or `LEFT+RIGHT` are SOCD-cleaned to neutral `0` at the serializer boundary.)*

### 3.3 End-to-End Encryption (E2EE) Envelope, Key Exchange & Anti-Replay

Even though WebRTC DataChannels use DTLS and WebSocket Relay uses TLS (`wss://`), the bridge enforces **application-layer End-to-End Authenticated Encryption (E2EE)** so the cloud Relay Server is cryptographically zero-knowledge and cannot read, forge, or replay controller inputs.

#### 1. Ephemeral Key Exchange (`X25519` + `HKDF-SHA256`)
- On every session connection, User B (`Initiator`) and User A's PlayStation Input Bridge (`Responder`) generate fresh ephemeral **X25519** keypairs (`sk_B, pk_B` and `sk_A, pk_A`) and 16-byte random nonces (`nonce_B`, `nonce_A`).
- Both peers compute `sharedSecret = X25519(sk, peer_pk)` (rejecting all-zero low-order points) and derive directional keys via **HKDF-SHA256**:
  - `salt = SHA256("PSBridge-E2EE-v1" || sessionId || nonce_B || nonce_A)`
  - `key_B_to_A` (32 bytes) = `HKDF-Expand(PRK, "B->A-key" || keyEpoch, 32)`
  - `key_A_to_B` (32 bytes) = `HKDF-Expand(PRK, "A->B-key" || keyEpoch, 32)`
  - `sasCode` (6 digits) = `HKDF-Expand(PRK, "SAS-verify", 4) mod 1000000` (displayed on User A and User B session screens for optional visual MITM verification).
- **Cipher Suites:**
  - `0x01`: **`ChaCha20-Poly1305`** (RFC 8439, 256-bit key, 96-bit nonce, 128-bit Poly1305 tag — primary default, constant-time software speed on mobile ARM & Node `node:crypto`).
  - `0x02`: **`AES-256-GCM`** (256-bit key, 96-bit nonce, 128-bit tag — negotiated fallback where hardware AES-CE / WebCrypto acceleration is preferred).

#### 2. `EncryptedEnvelope` Wire Layout (`12 B Header AAD + N B Ciphertext + 16 B Tag`)
For a 52-byte `ControllerInputFrame`, the complete wire datagram is **80 bytes**:

| Offset | Size | Type | Field | Role |
| :---: | :---: | :---: | :--- | :--- |
| `0..1` | `2 B` | `uint16 LE` | `envelopeMagic` | `0x4550` (`"PE"` — Protected Envelope), authenticated in AEAD `AAD`. |
| `2` | `1 B` | `uint8` | `version` | `0x01`, authenticated in AEAD `AAD`. |
| `3` | `1 B` | `uint8` | `cipherSuite` | `0x01` (`ChaCha20-Poly1305`) or `0x02` (`AES-256-GCM`), in `AAD`. |
| `4..5` | `2 B` | `uint16 LE` | `keyEpoch` | Key rotation generation (`0..65535`), rotates before `packetCounter` reaches `2^24`, in `AAD`. |
| `6..7` | `2 B` | `uint16 LE` | `payloadLength` | Plaintext/Ciphertext byte length (`52` for input frame, `24` for ping/pong), in `AAD`. |
| `8..11` | `4 B` | `uint32 LE` | `packetCounter` | Strictly monotonic per-direction AEAD nonce counter (`1 .. 2^32-1`), in `AAD`. |
| `12 .. 12+N-1` | `N B` | `bytes` | `ciphertext` | Encrypted binary frame (`52 B` for `ControllerInputFrame`). |
| `12+N .. 27+N` | `16 B` | `bytes` | `authTag` | 128-bit Poly1305 / GCM authentication tag over `AAD (0..11)` + `ciphertext`. |

- **Deterministic 96-Bit AEAD Nonce Construction (Zero Nonce-Reuse Guarantee):**
  `nonce[0..3]` = directional ASCII prefix (`0x42324100` for `B->A`, `0x41324200` for `A->B`), `nonce[4..5]` = `keyEpoch (uint16 LE)`, `nonce[6..7]` = `0x0000`, `nonce[8..11]` = `packetCounter (uint32 LE)`.

#### 3. Strict Packet Validation, Anti-Replay Window & Rate Limiting
Every incoming datagram passes a 5-gate pipeline **in strict order** before touching any PlayStation driver:
1. **Size & Header Gate (Pre-Crypto):** Reject immediately if `byteLength < 36` or `byteLength > 140`, `envelopeMagic !== 0x4550`, `version !== 0x01`, `byteLength !== 28 + payloadLength`, or token-bucket rate limit (`300 pkt/s` sustained, `32` packet burst per session) is exceeded.
2. **64-Packet Sliding Bitmap Anti-Replay Gate (RFC 6479 Pre-Check):**
   - Maintains `maxAuthenticatedCounter` and a 64-bit `replayBitmap`.
   - If `packetCounter === 0` or `packetCounter + 64 <= maxAuthenticatedCounter`, drop as expired replay (`ERR_REPLAY_EXPIRED`).
   - If `packetCounter <= maxAuthenticatedCounter` and the corresponding bit in `replayBitmap` is `1`, drop as duplicate replay (`ERR_REPLAY_DUPLICATE`) **before** invoking AEAD decryption.
3. **AEAD Cryptographic Verification Gate:** Verify 128-bit Poly1305/GCM tag against `AAD (bytes 0..11)`. Only after cryptographic authentication succeeds is `maxAuthenticatedCounter` / `replayBitmap` mutated (preventing unauthenticated DoS window advancement!).
4. **Inner Schema & Bounds Validation Gate:**
   - Verify inner `magic === 0x5053`, `version === 0x01`, known `msgType`.
   - For `INPUT_FRAME`/`INPUT_KEEPALIVE` (`52 B`): enforce `(buttons & 0xFF800000) === 0`, stick axes `!== -32768`, `touch0`/`touch1` when active have `X <= 1919` and `Y <= 1079` (when inactive `X === 0 && Y === 0`), valid `controllerType` enum (`0x01..0x04` or `0x0F`), and `(batteryStatus & 0x7F) <= 100 || (batteryStatus & 0x7F) === 0x7F`.
5. **Monotonic State Ordering Gate (Out-of-Order UDP Protection):**
   - If an authenticated packet arrives slightly out of order (`sequenceNumber <= lastAppliedInputSequence`), it is **recorded in telemetry** (so loss % stays accurate) but **never applied** to the PlayStation controller output, ensuring an older delayed UDP packet can never revert a newer button press or release.

### 3.4 Telemetry (`PING`/`PONG`), Auto-Reconnection & Stuck-Button Prevention Watchdog

#### 1. Binary `PING` (`0x10`) & `PONG` (`0x11`) Telemetry (`24 Bytes` Plaintext / `52 Bytes` Encrypted)
- Sent every `250 ms` over the active input transport (`magic: 2B, version: 1B, msgType: 1B, pingSeq: uint32 LE, originSendUs: uint64 LE, peerProcessDeltaUs: uint64 LE`).
- **Metrics Computed Continuously:**
  - **Instantaneous RTT (`pingMs`):** `((nowUs - originSendUs) - peerProcessDeltaUs) / 1000.0`
  - **EWMA Average Latency (`avgLatencyMs`):** $L_t = 0.125 \cdot \text{RTT}_t + 0.875 \cdot L_{t-1}$
  - **RFC 3550 Jitter (`jitterMs`):** $J_t = J_{t-1} + \frac{|D_{t-1,t}| - J_{t-1}}{16}$ where $D$ is transit time difference between consecutive frames.
  - **Rolling Packet Loss % (`packetLossPct`):** Computed over a 256-sequence sliding bitmap of received `sequenceNumber` values: $\frac{\text{expectedWindowCount} - \text{receivedUniqueCount}}{\text{expectedWindowCount}} \times 100$.

#### 2. Stuck-Button Prevention Watchdog (120 ms Dead-Man Switch)
> [!CAUTION]
> In remote physical gameplay, a sudden Wi-Fi drop or cellular handover while User B is holding `R2` (accelerate/fire) or tilting `LX` (walk toward a cliff) would leave the PlayStation console holding the last received state indefinitely unless actively neutralized.

The **PlayStation Input Bridge** runs an independent high-priority `WatchdogSupervisor` (`10 ms` tick interval using `perf_hooks.performance.now()`):
1. Whenever User B is idle (no physical delta), User B's app transmits a `52-byte` `INPUT_KEEPALIVE` (`0x02`) frame every `50 ms` (`20 Hz` idle floor), guaranteeing inter-packet arrival `< 55 ms` under healthy conditions.
2. If `(nowMonotonicMs - lastValidInputTimestampMs) > 120.0 ms`, **or** upon `SESSION_CLOSE`, transport socket close, or User A tapping **Pause Input / Emergency Release**:
   - The watchdog transitions the bridge state to `WATCHDOG_NEUTRAL_TRIPPED`, increments `watchdogTripCount`, and immediately dispatches **3 consecutive `NEUTRAL_CONTROLLER_STATE` pulses** (`8 ms` apart for UDP redundancy) to the active `IPlayStationOutputDriver`:
     - `buttons = 0x00000000`
     - `LX = 0, LY = 0, RX = 0, RY = 0`
     - `L2 = 0, R2 = 0`
     - `touch0 = { active: false, x: 0, y: 0 }`, `touch1 = { active: false, x: 0, y: 0 }`
     - `gyro = { x: 0, y: 0, z: 0 }`, `accel = { x: 0, y: +4096 (+1G), z: 0 }`
   - Input injection stays locked in neutral until a fresh authenticated `INPUT_FRAME` with `sequenceNumber > lastAppliedInputSequence` arrives.

#### 3. Automatic Transport Failover & Reconnection State Machine

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> SIGNALING_AUTH : Join / Host Session
    SIGNALING_AUTH --> ICE_AND_E2EE_HANDSHAKE : WS Authenticated
    ICE_AND_E2EE_HANDSHAKE --> P2P_WEBRTC_ACTIVE : DataChannel Open + X25519 ACK (<2.5s)
    ICE_AND_E2EE_HANDSHAKE --> RELAY_WS_ACTIVE : ICE Timeout / Symmetric NAT -> Instant WS Binary Relay

    P2P_WEBRTC_ACTIVE --> RELAY_WS_ACTIVE : P2P Loss > 15% for 2s or ICE Disconnected (Hot Failover <250ms)
    RELAY_WS_ACTIVE --> P2P_WEBRTC_ACTIVE : Background ICE Restart Succeeds

    P2P_WEBRTC_ACTIVE --> RECONNECTING_BACKOFF : Both Transports Lost (Bridge Fires 120ms Neutral Watchdog)
    RELAY_WS_ACTIVE --> RECONNECTING_BACKOFF : WS Disconnected (Bridge Fires 120ms Neutral Watchdog)

    RECONNECTING_BACKOFF --> SIGNALING_AUTH : Backoff 100ms->250ms->500ms->1s->2s->5s (60s Session Lease)
    RECONNECTING_BACKOFF --> TERMINATED : Lease Expired (60s) or Explicit User Disconnect
    P2P_WEBRTC_ACTIVE --> TERMINATED : User Disconnect (SESSION_CLOSE 0x3F)
    RELAY_WS_ACTIVE --> TERMINATED : User Disconnect (SESSION_CLOSE 0x3F)
```

---

## 4. Clean Modular SOLID Architecture (10 Separated Responsibilities)

### 4.1 SOLID Design Principles Enforcement
- **Single Responsibility (SRP):** Each of the 10 modules owns exactly one reason to change (e.g., `InputSerializer` packs/validates 52-byte buffers and knows nothing about WebRTC, Bluetooth, or Takion UDP).
- **Open/Closed (OCP):** New PlayStation output mechanisms (`RemotePlayLanDriver`, `VirtualGamepadDriver`, `GimxUdpDriver`, `MockConsoleLoopbackDriver`) or new transports (`WebRtcDataChannelTransport`, `WebSocketRelayTransport`, `UdpDirectTransport`) plug in by implementing `IPlayStationOutputDriver` or `IRealtimeTransport` without modifying session or watchdog orchestrators.
- **Liskov Substitution (LSP):** Every `IPlayStationOutputDriver`, `IRealtimeTransport`, and `IUserRepository` (`SqliteUserRepository` vs `PostgresUserRepository`) satisfies identical behavioral contracts and passes the same contract test suite.
- **Interface Segregation (ISP):** Narrow, role-specific interfaces (`IInputFrameCodec`, `IAeadCipher`, `IControllerDiscovery`, `IControllerInputStream`, `ITelemetryCollector`) prevent consumers from depending on unused methods.
- **Dependency Inversion (DIP):** High-level domain coordinators (`ActiveSessionCoordinator`, `BridgeInjectionPipeline`) depend strictly on abstract interfaces injected via Constructor DI (Node/TS Composition Root) and Riverpod `Provider` overrides (Flutter).

### 4.2 Monorepo Directory Structure

```text
remote-ps-controller-bridge/
├── package.json                          # npm workspaces root (shared-protocol, backend-server, ps-bridge)
├── tsconfig.base.json                    # Strict TypeScript 5 configuration
├── docs/
│   ├── 01-feasibility-and-limitations.md
│   └── 02-system-architecture-and-mvp.md
├── packages/
│   ├── shared-protocol/                  # Responsibility (4) Input Serialization + E2EE + Telemetry Math
│   │   ├── src/
│   │   │   ├── frames/                   # 52B ControllerInputFrame, 24B PingPongFrame, HandshakeCodec
│   │   │   ├── crypto/                   # X25519 + HKDF-SHA256 + ChaCha20-Poly1305 / AES-256-GCM + AntiReplayWindow
│   │   │   ├── telemetry/                # EWMA RTT, RFC 3550 Jitter, 256-seq Sliding Loss Calculator
│   │   │   └── validation/               # Bounds, SOCD cleaner, Crockford Base32 6-char room codes
│   │   └── test/                         # Cross-language hex test vectors, fuzz & replay unit tests
│   ├── backend-server/                   # Responsibilities (8) Auth/Profiles/Friends & (9) Backend Signaling/Relay
│   │   ├── src/
│   │   │   ├── auth/                     # scrypt hasher, JWT issuer/verifier, auth middleware
│   │   │   ├── profiles-friends/         # Profile service, Friend invite/accept/presence service
│   │   │   ├── sessions/                 # Session room lifecycle, 6-char code & invite token manager
│   │   │   ├── signaling-relay/          # WebRTC SDP/ICE router + zero-knowledge 80B Binary WS Relay + RateLimiter
│   │   │   ├── repositories/             # Clean interfaces + node:sqlite WAL implementation (+ Postgres contract)
│   │   │   └── server.ts                 # Composition root (HTTP REST + WSS upgrade)
│   │   └── test/                         # Real SQLite + HTTP + WS signaling & binary relay integration tests
│   ├── ps-bridge/                        # Responsibility (7) PlayStation Input Bridge + Watchdog + Drivers
│   │   ├── src/
│   │   │   ├── pipeline/                 # E2EE receiver, 120ms WatchdogSupervisor, Out-of-order guard
│   │   │   ├── drivers/
│   │   │   │   ├── IPlayStationOutputDriver.ts
│   │   │   │   ├── RemotePlayLanDriver.ts    # SRCH, RP-Regist (9295), WAKEUP, Takion UDP (9296/9297), A/V drop
│   │   │   │   ├── VirtualGamepadDriver.ts   # ViGEmBus / uinput DS4 feeder
│   │   │   │   ├── GimxUdpDriver.ts          # GIMX Network API v7.1 (0x00 probe + 0x01 BE int32 reports)
│   │   │   │   └── MockConsoleLoopbackDriver.ts
│   │   │   ├── peer/                     # WebRTC DataChannel + Binary WS Relay client + Local App Control WS
│   │   │   └── cli.ts                    # Daemon entrypoint + JSON structured diagnostics
│   │   └── test/                         # Watchdog 120ms timeout tests, Takion/GIMX packet tests, E2E bridge tests
│   └── apple-controller-kit/             # Standalone Swift 6.4 Package for native GameController verification
│       ├── Package.swift
│       ├── Sources/AppleControllerKit/   # GCDualShockGamepad / GCDualSenseGamepad / GCMotion / Battery mapper
│       └── Tests/AppleControllerKitTests/
└── apps/
    └── mobile_app/                       # Flutter 3.47.8 App (iOS, Android, macOS host testing)
        ├── pubspec.yaml
        ├── ios/Runner/                   # Swift GameController MethodChannel + EventChannel (Zero CocoaPods)
        ├── macos/Runner/                 # Shared Swift GameController MethodChannel + EventChannel
        ├── android/app/src/main/kotlin/  # Kotlin InputManager + SensorManager + BatteryState channels
        ├── lib/
        │   ├── main.dart                 # ProviderScope DI composition root & theme
        │   ├── ui/                       # Responsibility (1): All 10 Required Screens & CustomPainters
        │   ├── bluetooth_controller/     # Responsibility (2): Discovery, Pairing Guidance, Battery, Model ID
        │   ├── input_capture/            # Responsibility (3): Native EventChannel stream, Deadzone, Calibration
        │   ├── serialization/            # Responsibility (4): Dart 52B ByteData codec & X25519/ChaCha20 E2EE
        │   ├── realtime_comm/            # Responsibility (5): WebRTC DataChannel + Binary WS Relay + Failover
        │   ├── session_management/       # Responsibility (6): Host/Join, 6-char codes, Bridge LAN link
        │   ├── auth_friends/             # Responsibility (8): JWT client, Secure storage, Profiles & Friend Invites
        │   └── diagnostics/              # Responsibility (10): RTT/Jitter/Loss HUD, Charts, Structured Log Export
        └── test/                         # Widget tests for all 10 screens + binary codec + live E2E tests
```

### 4.3 The 10 Separated Architectural Modules & Explicit Interfaces

#### Module 1: User Interface (`apps/mobile_app/lib/ui/`)
Pure presentation layer consuming immutable Riverpod view states and dispatching user intents; contains **zero** raw socket, database, or native channel calls. Implements **all 10 mandatory functional screens**:

| # | Screen Name | Route | Core Functional Elements & Actions (Zero Decorative Stubs) |
| :-: | :--- | :--- | :--- |
| 1 | **Welcome Screen** | `/welcome` | Role overview (**User B Remote Player** vs **User A PS Owner**), local environment readiness indicator, **Create Account**, **Sign In**, and **Offline Controller Test** CTAs. |
| 2 | **Login / Registration Screen** | `/auth` | Tabbed Sign In / Register form (`username`, `email`, `password`, `displayName`), client + server validation, JWT persistence, automatic token refresh. |
| 3 | **Home Dashboard** | `/home` | Profile header, live status cards (**Active Bluetooth Controller** battery/model & **LAN PS Bridge** status), **Friends & Invitations** panel (add friend, accept/decline, online presence, 1-tap **Invite to Session**), and navigation tiles to Host, Join, Test Controller, Network Dashboard, and Settings. |
| 4 | **Bluetooth Controller Connection** | `/controller/connect` | Step-by-step pairing assistant for DualShock 4 (`Share + PS`) and DualSense (`Create + PS`), OS Bluetooth settings deep-link, live connected devices list with USB/BT badge, Sony model (`DS4 v1/v2`, `DualSense`, `DualSense Edge`), battery % & charging state, and active device selector. |
| 5 | **Controller Testing Screen** | `/controller/test` | Real-time 60/120 fps interactive controller schematic: all 19 buttons illuminating on press, L/R stick 2D crosshairs + raw/calibrated numeric axes, L2/R2 analog fill bars (`0..255`), 2-finger capacitive touchpad canvas (`1920x1080`) plotting Finger 0 & Finger 1 IDs, live 6-axis Gyro/Accel waveform gauges, rumble motor test button, and measured input polling rate (`Hz`). |
| 6 | **Create Session Screen (User A)** | `/session/create` | LAN PlayStation Input Bridge discovery/connect, output driver selector (`Direct Remote Play LAN`, `Virtual DS4 Companion`, `GIMX UDP`), PS4/PS5 console discovery & one-time 8-digit Remote Play PIN registration dialog, private **6-char Session Code** generator with Copy & Direct Friend Invite dispatch, peer lobby + 6-digit E2EE SAS badge, and **Start Active Session** gate. |
| 7 | **Join Session Screen (User B)** | `/session/join` | Crockford Base32 6-character code keypad/input + 1-tap **Pending Friend Invitations** list, pre-flight controller check (warns or offers virtual test harness if no physical pad attached), real-time ICE / Relay / X25519 handshake progress stepper. |
| 8 | **Active Gaming Session Screen** | `/session/active` | High-contrast low-CPU gaming HUD (`Wakelock` enabled): transport badge (`P2P WebRTC UDP` vs `Encrypted WS Relay`), E2EE cipher lock, live `Ping ms / Avg ms / Loss % / Tx Hz` strip, controller battery indicator, on-screen fallback **PS Home** & **Touchpad Click/Swipe** strip (in case iOS/Android intercepts the physical Home button), **Pause / Neutralize Input** toggle, and **Disconnect** button. |
| 9 | **Network Performance Dashboard** | `/diagnostics/network` | Rolling time-series sparklines (`60s` window) for **Ping RTT**, **EWMA Avg Latency**, **RFC 3550 Jitter**, and **Packet Loss %**; live counters for Tx/Rx packets, wire bitrate (`kbps`), out-of-order drops, anti-replay rejections, watchdog trips, active ICE candidate pair (`host`/`srflx`/`relay`), and **Export JSON Diagnostic Report**. |
| 10 | **Settings Screen** | `/settings` | Left/Right stick inner & outer deadzones (`0%–25%`), L2/R2 trigger deadzone & sensitivity curve, motion sensor (Gyro/Accel) enable & sensitivity scale, target transmit rate (`60 Hz` / `120 Hz` / `250 Hz`), transport preference (`Auto P2P -> Relay` vs `Force Relay`), saved PlayStation Bridge LAN endpoints & paired console profiles, and **Sign Out**. |

#### Module 2: Bluetooth Controller Management (`IControllerDeviceManager`)
Handles hardware enumeration, hot-plug connect/disconnect lifecycle, Sony VID/PID model classification, battery polling, and rumble output commands.
```dart
abstract interface class IControllerDeviceManager {
  Stream<List<ConnectedControllerInfo>> watchControllers();
  Future<List<ConnectedControllerInfo>> listControllers();
  Future<void> selectActiveController(String deviceId);
  Future<void> triggerRumble({required int lowFreqMotor, required int highFreqMotor, required int durationMs});
}
```

#### Module 3: Controller Input Capture (`IControllerInputCapture`)
Consumes high-rate raw hardware events from the native iOS Swift / Android Kotlin `EventChannel`, applies user-configured stick deadzones, axis normalization, SOCD D-pad cleaning, and emits canonical `RawControllerSnapshot` objects + `50 ms` idle keepalives.
```dart
abstract interface class IControllerInputCapture {
  Stream<RawControllerSnapshot> captureStream({required CaptureCalibrationConfig config});
  double get measuredPollingHz;
}
```

#### Module 4: Input Serialization & Cryptography (`IInputFrameCodec` & `ISessionE2eeCipher`)
Shared specification across TypeScript (`@ps-bridge/shared-protocol`) and Dart (`lib/serialization/`): deterministic 52-byte `ControllerInputFrame` binary packing, 12-bit 2-finger touchpad bit-packing, X25519 + HKDF-SHA256 handshake, 80-byte `EncryptedEnvelope` AEAD sealing/opening, and 64-bit sliding anti-replay window.
```typescript
export interface IInputFrameCodec {
  encodeInputFrame(frame: ControllerInputFrame, out?: Uint8Array): Uint8Array; // 52 bytes
  decodeInputFrame(bytes: Uint8Array): ControllerInputFrame; // Throws ProtocolValidationError on bounds violation
}

export interface ISessionE2eeCipher {
  seal(plaintext: Uint8Array): Uint8Array; // Prepends 12B AAD + appends 16B Poly1305/GCM tag
  open(envelope: Uint8Array): Uint8Array;  // Checks 64-bit anti-replay bitmap + verifies AEAD tag
}
```

#### Module 5: Real-Time Communication (`IRealtimeTransport` & `FailoverTransportManager`)
Encapsulates WebRTC Unreliable UDP DataChannel (`ordered: false, maxRetransmits: 0`), Binary WebSocket Relay fallback, ICE candidate negotiation, `250 ms` `PING`/`PONG` probing, and exponential-backoff auto-reconnection.
```typescript
export interface IRealtimeTransport {
  readonly kind: 'webrtc-udp' | 'ws-binary-relay' | 'udp-direct';
  readonly state: TransportConnectionState;
  sendBinary(envelope: Uint8Array): void;
  onBinaryFrame(handler: (envelope: Uint8Array) => void): () => void;
  close(): Promise<void>;
}
```

#### Module 6: Session Management (`ISessionCoordinator`)
Orchestrates hosting (User A) and joining (User B), 6-character Crockford Base32 room codes, friend invite deep-joining, handshake progression, pause/resume safety gating, and session lease renewal.

#### Module 7: PlayStation Input Bridge (`BridgeInjectionPipeline` & `IPlayStationOutputDriver`)
Decouples incoming E2EE network packets and the **120 ms `WatchdogSupervisor`** from the concrete console delivery protocol:
```typescript
export interface IPlayStationOutputDriver {
  readonly driverId: 'remote-play-lan' | 'virtual-gamepad' | 'gimx-udp' | 'mock-loopback';
  connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus>;
  applyControllerState(state: NormalizedPlayStationState): void;
  applyNeutralSafeState(reason: WatchdogResetReason): void; // Invoked immediately on >120ms gap or close
  disconnect(): Promise<void>;
}
```

#### Module 8: Authentication, User Profiles & Friend Invitations (`IAuthService` & `IFriendService`)
Manages account registration, `scrypt` credential verification, JWT issuance/refresh, user display profiles, friend search/add/accept/decline workflows, online presence via WebSocket heartbeats, and instant in-app session invitations.

#### Module 9: Backend Services (`packages/backend-server`)
Stateless HTTP REST controllers + stateful WebSocket Signaling & Binary Relay multiplexer backed by clean repository interfaces (`IUserRepository`, `IFriendRepository`, `ISessionRepository`) and per-IP / per-session token-bucket rate limiters.

#### Module 10: Monitoring & Diagnostics (`ITelemetryCollector` & `IDiagnosticsLogger`)
Lock-free ring-buffer collector tracking instantaneous Ping RTT, EWMA latency, RFC 3550 jitter, 256-packet rolling loss %, Tx/Rx packet rate, wire kbps, watchdog trips, and security drops, feeding both the **Active Gaming HUD** and the **Network Performance Dashboard**.

---

## 5. Required Hardware & Software Matrix

### 5.1 User A — PlayStation 4 / PlayStation 5 Owner Requirements

| Component | Option A1: Direct Remote Play LAN Bridge *(Recommended Default)* | Option A2: PC Companion + Official PS Remote Play | Option A3: GIMX Hardware USB Bridge |
| :--- | :--- | :--- | :--- |
| **Target Console** | **PS4** (FW 9.00+) or **PS5** (all current retail FW) | **PS4** or **PS5** (all current retail FW) | **PS4** (all FW) or **PS5 running PS4 games only** |
| **Native PS5 Game Support** | **Yes — Full DualSense/Remote Play input parity** | **Yes — Official Sony Remote Play tunnel** | **No** (blocked by DualSense hardware crypto chip) |
| **Console Settings** | `Settings -> System -> Remote Play -> Enable Remote Play` (+ `Stay Connected to Internet` in Rest Mode for wakeup) | Same (`Enable Remote Play`) | `Settings -> Accessories -> Controller -> Communication Method: Use USB Cable` |
| **Bridge Host Device** | Any device on User A's LAN running Node.js 26 (`macOS 13+`, `Windows 10/11`, `Linux`, or `Raspberry Pi 4/5`) | `Windows 10/11 (x64/ARM64)` or `Linux (Kernel 5.12+)` PC on User A's LAN | PC or Raspberry Pi running `GIMX 8.x` (`gimx --src 127.0.0.1:51914`) |
| **Extra Software** | Only `@ps-bridge/ps-bridge` daemon (zero 3rd-party apps) | Official **Sony PS Remote Play** app + **ViGEmBus v1.22+** (Win) or `/dev/uinput` (Linux) | `GIMX` software with `DualShock4` config profile |
| **Extra Physical Hardware** | **None (Zero extra cables, adapters, or donor controllers)** | **None** | **GIMX USB UART/MCU adapter** + **wired physical Donor DualShock 4** (for 8-sec RSA auth) |
| **One-Time Setup** | Enter 64-bit PSN Account ID + 8-digit Console Link PIN once | Sign into PSN inside official Sony PS Remote Play app once | Plug USB adapter into PS4 & donor DS4 into host |
| **LAN Network** | **Wired Gigabit Ethernet** to PS4/PS5 strongly recommended (5 GHz Wi-Fi supported); router AP isolation **disabled** | Wired Gigabit Ethernet to PS4/PS5 recommended | Direct physical USB cable (`< 1 ms` console hop) |

### 5.2 User B — Remote Player Requirements

| Requirement | iOS / iPadOS Setup | Android Setup |
| :--- | :--- | :--- |
| **OS Version** | **iOS / iPadOS 14.5 or newer** (`14.5+` mandatory for PS5 DualSense `GCDualSenseGamepad`; `14.0+` supports DS4) | **Android 12+ (API 31+)** strongly recommended for full `hid-playstation` 6-axis IMU (`InputDevice.getSensorManager()`) + `BatteryState` *(Android 10–11 supported for buttons/sticks/triggers without native controller IMU/battery)* |
| **Supported Controllers** | Sony **DualShock 4** (`CUH-ZCT1` / `CUH-ZCT2`), **DualSense** (`CFI-ZCT1W`), **DualSense Edge** (`CFI-ZCP1`) | Sony **DualShock 4 v2** (`054c:09cc`), **DualShock 4 v1** (`054c:05c4`), **DualSense** (`054c:0ce6`), **DualSense Edge** (`054c:0df2`) |
| **Local Connection** | Bluetooth (`Share+PS` / `Create+PS` pairing) or USB-C wired (iPhone 15+/iPad USB-C) | Bluetooth or USB-C OTG cable (USB-C reduces local HID jitter to `< 1 ms`) |
| **Runtime Constraints** | App must remain **in foreground** during active gameplay (`isIdleTimerDisabled = true` wakelock prevents screen lock; iOS suspends `GCController` delivery in background) | App runs in foreground with screen wakelock + optional foreground network notification; composite touchpad `SOURCE_TOUCHPAD` captured natively |
| **Internet Link** | Low-jitter 5 GHz Wi-Fi or 5G cellular (`>= 250 kbps` symmetric upload/download; `< 80 ms` RTT to User A recommended) | Low-jitter 5 GHz Wi-Fi or 5G cellular (`>= 250 kbps` symmetric; `< 80 ms` RTT to User A recommended) |

### 5.3 Network Ports & Firewall Matrix

| Scope | Protocol & Port | Direction | Purpose |
| :--- | :--- | :--- | :--- |
| **WAN Signaling & API** | `TCP 443` (`HTTPS` / `WSS`) *(or configurable `3000` in dev)* | User A & User B -> Backend | REST Auth/Friends/Sessions, WebRTC Signaling, and Binary WebSocket Relay fallback |
| **WAN P2P WebRTC** | `UDP 1024–65535` (Ephemeral ICE + `UDP 3478` STUN) | User B <-> User A Bridge | Primary `ordered: false, maxRetransmits: 0` P2P encrypted input stream |
| **User A LAN Discovery/Wake** | `UDP 987` (PS4) / `UDP 9302` (PS5) | PS Bridge <-> PS4/PS5 | Console LAN broadcast discovery (`SRCH`) and Rest Mode wakeup (`WAKEUP`) |
| **User A LAN Registration** | `TCP 9295` | PS Bridge -> PS4/PS5 | One-time `RP-Regist` PIN pairing and `/sce/rp/session/ctrl` handshake |
| **User A LAN Takion & Probe** | `UDP 9297` (`Senkusha`) & `UDP 9296` (`Takion`) | PS Bridge <-> PS4/PS5 | `Senkusha` MTU/RTT probe (`9297`) & headless `Takion` `FEEDBACK_STATE` / `FEEDBACK_EVENT` controller stream (`9296`) |

---

## 6. Minimum Viable Implementation & Incremental Test Plan

Every phase below produces **100% real, working, automated-test-verified code** using the verified local toolchains (`node v26.13.0`, `npm 11.20.0`, `/Users/mac/development/flutter/bin/flutter 3.47.8`, `swift 6.4.2`, `sqlite3 3.54.0`). Mock-only UI screens, unwired buttons, or JSON input shortcuts are strictly forbidden.

### Phase 1 — Shared Binary Wire Protocol, E2EE Crypto & Anti-Replay SDK
- **Deliverables:**
  - `packages/shared-protocol` (TypeScript) and mirrored Dart `lib/serialization/` implementing the exact **52-byte `ControllerInputFrame`**, 12-bit 2-point touchpad bit-packing, **24-byte `PING`/`PONG`**, ephemeral **X25519 + HKDF-SHA256** handshake, **80-byte `ChaCha20-Poly1305` / `AES-256-GCM` `EncryptedEnvelope`**, 64-packet sliding anti-replay bitmap, SOCD cleaner, and telemetry calculators (EWMA RTT, RFC 3550 jitter, 256-packet loss bitmap).
- **Automated Verification Gate:**
  - `npm test -w @ps-bridge/shared-protocol` & `/Users/mac/development/flutter/bin/flutter test test/protocol_codec_test.dart`:
    - Verify **byte-identical canonical hex vectors** between TypeScript and Dart across all 19 buttons (+4 DualSense Edge buttons), stick extrema (`±32767`), triggers (`0..255`), dual-finger 12-bit touchpad coordinates (`1919x1079`), `±2000 dps` gyro, `±8 G` accel, model ID, and battery flags.
    - Verify replay detection (duplicate counter rejected, `counter <= max - 64` rejected, tampered AAD/ciphertext rejected without advancing replay window) and malformed/fuzz buffer rejection (`10,000` mutated buffers, zero unhandled exceptions).

### Phase 2 — Auth, Profiles, Friends, Sessions, Signaling & Binary Relay Backend
- **Deliverables:**
  - `packages/backend-server` using Node 26 `node:sqlite` (`WAL` mode) behind `IUserRepository`, `IFriendRepository`, and `ISessionRepository`.
  - Real `scrypt` registration/login, JWT access + rotating refresh tokens, user profiles, friend search/request/accept/remove + live WS online presence, 6-character Crockford Base32 private session creation/joining, WebRTC SDP/ICE signaling router, token-bucket rate limiter, and zero-knowledge `TCP_NODELAY` Binary WebSocket Relay.
- **Automated Verification Gate:**
  - `npm test -w @ps-bridge/backend-server`:
    - Real ephemeral SQLite DB + live HTTP/WSS server test suite covering registration, duplicate rejection, JWT expiry/refresh, complete friend invitation workflow between User A & User B, invalid session code rate-limiting, WebRTC offer/answer/ICE relay, and high-rate 80-byte binary frame relaying under `300 pkt/s` enforcement.

### Phase 3 — PlayStation Input Bridge, 120 ms Watchdog & Pluggable Console Drivers
- **Deliverables:**
  - `packages/ps-bridge` implementing `BridgeInjectionPipeline`, `WatchdogSupervisor` (`120 ms` dead-man neutral reset), `RemotePlayLanDriver` (`SRCH` discovery, `RP-Regist` PIN + PSN Account ID AES-128-CBC pairing, `WAKEUP`, session handshake, Takion UDP `FeedbackState`/`FeedbackEvent` packer with immediate A/V packet discard), `GimxUdpDriver` (`0x00 0x00` probe + `0x01` big-endian `int32` axis packets), `VirtualGamepadDriver`, and `MockConsoleLoopbackDriver`.
- **Automated Verification Gate:**
  - `npm test -w @ps-bridge/ps-bridge`:
    - Verify GIMX UDP binary datagram output against official GIMX v7.1 byte spec over real loopback UDP sockets.
    - Verify Remote Play `SRCH`/`WAKEUP`/`RP-Regist` crypto & Takion controller state packet packing against a local simulated PS5 UDP/TCP responder.
    - **Critical Safety Test:** Inject `BTN_CROSS | BTN_R2_DIGITAL` (`r2 = 255`, `LX = +24000`), abruptly halt incoming packets, and assert `WatchdogSupervisor` injects 3x zeroed neutral frames within `120–135 ms`, leaving zero stuck inputs.
    - Verify out-of-order UDP frames (`#105` followed by delayed `#104`) update telemetry without reverting console controller state to `#104`.

### Phase 4 — Native Hardware Controller Capture (iOS/macOS Swift + Android Kotlin)
- **Deliverables:**
  - `packages/apple-controller-kit` + `apps/mobile_app/ios/Runner` & `macos/Runner` Swift 6.4 `GameController.framework` plugin (`GCDualShockGamepad`, `GCDualSenseGamepad`, 2-finger `touchpadPrimary`/`touchpadSecondary`, `GCMotion` 6-axis gyro/accel, `GCDeviceBattery`, `CHHapticEngine`) over zero-copy `FlutterEventChannel` (zero CocoaPods dependency; SwiftPM enabled).
  - `apps/mobile_app/android/app/src/main/kotlin/.../PsControllerPlugin.kt` (`InputManager`, DS4/DualSense VID/PID detection, `KeyEvent`/`MotionEvent`, composite `SOURCE_TOUCHPAD` 2-point tracking, Android 12+ `InputDevice.getSensorManager()` & `BatteryState`).
- **Automated Verification Gate:**
  - `swift test --package-path packages/apple-controller-kit --scratch-path /tmp/swift-build` verifying native DualShock 4 & DualSense snapshot normalization, 12-bit touchpad scaling, IMU scaling, and binary buffer layout.
  - Dart platform-channel contract tests verifying binary `EventChannel` decoding, deadzone math, and hardware hot-plug state transitions.

### Phase 5 — Cross-Platform Flutter Client App (All 10 Functional Screens + Real Transports)
- **Deliverables:**
  - `apps/mobile_app` implementing all **10 required UI screens** (`/welcome`, `/auth`, `/home`, `/controller/connect`, `/controller/test`, `/session/create`, `/session/join`, `/session/active`, `/diagnostics/network`, `/settings`) wired via Riverpod DI to real Auth/Friends REST+WS services, real Native Controller EventChannel (+ deterministic Virtual Controller Test Injector for headless CI/testing without a Bluetooth pad paired), WebRTC UDP DataChannel (`ordered: false, maxRetransmits: 0`) + Binary WebSocket Relay auto-failover, and live `CustomPainter` controller & network telemetry dashboards.
- **Automated Verification Gate:**
  - `/Users/mac/development/flutter/bin/flutter analyze` (zero errors/warnings) and `/Users/mac/development/flutter/bin/flutter test`:
    - Widget & state-flow tests exercising **all 10 screens**, verifying every button, form validation, controller visualizer render response to synthetic DualSense input frames, deadzone/rate settings persistence, and telemetry chart updates.

### Phase 6 — Full-Stack End-to-End Integration, Failover & Latency Benchmark
- **Deliverables:**
  - Automated multi-process E2E verification suite (`scripts/verify-e2e.mjs` / integration test runner) orchestrating live `backend-server` + live `ps-bridge` (`MockConsoleLoopbackDriver` & simulated Takion/GIMX UDP sinks) + User A Host & User B Remote Player clients.
- **Automated Verification Gate (Release Readiness Criteria):**
  1. **Auth & Social Flow:** Register User A & User B -> send & accept Friend Invite -> User A creates private session & invites User B -> User B joins via invite / 6-char code.
  2. **E2EE & Full DualSense Fidelity:** Complete X25519 handshake -> stream `1,000` encrypted `80-byte` DualSense frames at `120 Hz` sweeping all 19 buttons, 4 stick axes, L2/R2 analog ramps, 2 simultaneous touchpad fingers, 6-axis gyro/accel sine waves, and battery telemetry -> assert 100% value fidelity at the PlayStation driver sink.
  3. **P2P-to-Relay Hot Failover:** Simulate P2P UDP drop mid-session -> assert automatic failover to Binary WebSocket Relay in `< 250 ms` without tearing down session credentials.
  4. **Watchdog Safety & Security Hardening:** Sever User B transport while buttons are held -> assert PlayStation output zeros within `135 ms`; inject replayed, oversized, and tampered packets -> assert 100% rejection with zero crashes and `< 2.0 ms` local bridge processing P99 latency.
