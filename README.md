# Remote PlayStation Controller Bridge

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Node.js](https://img.shields.io/badge/Node.js-26+-339933.svg)](https://nodejs.org/)
[![TypeScript](https://img.shields.io/badge/TypeScript-5.9-3178C6.svg)](https://www.typescriptlang.org/)
[![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B.svg)](https://flutter.dev/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138.svg)](https://www.swift.org/)

Low-latency peer-to-peer mobile and host bridge for transmitting physical PS4 DualShock 4 and PS5 DualSense controller inputs over the internet to a target PlayStation console.

---

## Overview

**Remote PlayStation Controller Bridge** enables a remote player (**User B**) to pair a physical PlayStation 4 (**DualShock 4**) or PlayStation 5 (**DualSense / DualSense Edge**) controller to their smartphone via Bluetooth (or USB-C OTG) and stream real-time controller inputs over the internet to a PlayStation owner (**User A**), where a local **PlayStation Input Bridge** delivers authenticated controller actions to a target PS4 or PS5 console.

Unlike remote desktop or cloud gaming tools, this system is strictly a **low-latency physical controller input and telemetry bridge**—it carries zero video encoding or screen-sharing overhead.

```mermaid
flowchart LR
    DS["Physical DualShock 4 / DualSense\n(User B Smartphone via BT / USB-C)"] --> AppB["Flutter + Native OS Capture\n52B Binary Frame + X25519 E2EE"]
    AppB ==>|"Primary: P2P WebRTC UDP DataChannel\n(ordered: false, maxRetransmits: 0)"| Bridge["PlayStation Input Bridge\n(User A LAN Host + 120 ms Watchdog)"]
    AppB -.->|"Fallback: Zero-Knowledge\nBinary WebSocket Relay"| Relay["Signaling, Auth & Relay Backend\n(Node.js + TypeScript)"]
    Relay -.-> Bridge
    Bridge -->|"Takion UDP Remote Play LAN /\nVirtual DS4 / GIMX Hardware"| PS["PlayStation 4 / PlayStation 5"]
```

## Key Features

- **Full DualShock 4 & DualSense Input Fidelity:** D-pad (with SOCD cleaning), Cross/Circle/Square/Triangle, L1/R1, digital + 8-bit analog L2/R2 triggers, L3/R3, 16-bit Left/Right thumbsticks, Options, Share/Create, PS Home, Touchpad Click, Mic Mute, DualSense Edge paddles, two-finger 12-bit capacitive touchpad coordinates (`1920×942` DS4 / `1920×1080` DualSense), 6-axis gyroscope & accelerometer IMU telemetry, controller model ID, and battery/charging state.
- **52-Byte Compact Binary Wire Protocol:** Little-endian byte-packed `ControllerInputFrame` (`0x5053` magic, monotonic `uint32` sequence number, `uint64` microsecond timestamp) with byte-for-byte parity verified across **TypeScript**, **Swift**, and **Dart** via [`packages/shared-protocol/test/vectors.json`](./packages/shared-protocol/test/vectors.json).
- **End-to-End Authenticated Encryption (80-Byte Envelope):** Ephemeral X25519 ECDH key exchange with HKDF-SHA256 directional keys, 6-digit SAS verification code, ChaCha20-Poly1305 / AES-256-GCM AEAD encryption, RFC 6479 64-packet sliding anti-replay window, strict 5-gate validation pipeline, and `300 pkt/s` (burst `32`) token-bucket rate limiting.
- **Zero-Knowledge Binary Relay & WebRTC Signaling Backend:** Node.js + TypeScript service with `scrypt` password hashing, HS256 JWT + rotating SHA-256 refresh tokens, SQLite WAL repositories (plus PostgreSQL contract interface), profiles, friends & presence, 6-character Crockford Base32 private session codes, friend invites, and `perMessageDeflate: false` binary frame forwarding.
- **120 ms Stuck-Button Prevention Watchdog:** Independent dead-man timer on the PlayStation Input Bridge emitting 3 consecutive neutral zero-state pulses if packet flow stalls beyond `120 ms`, on `SESSION_CLOSE`, on pause, or on abrupt remote peer disconnect (`peer_left` / socket cut).
- **Pluggable PlayStation Output Drivers:**
  1. **`RemotePlayLanDriver` (Primary — Zero Extra Hardware):** UDP `SRCH` discovery (`987`/`9302`), `WAKEUP`, `POST /sce/rp/regist` AES-128-CBC pairing (`TCP 9295`), encrypted credential storage, and headless Takion UDP `FEEDBACK_EVENT`/`FEEDBACK_STATE` v12 packets (discards A/V UDP packets with zero decode overhead).
  2. **`GimxUdpDriver` (Hardware Bridge):** GIMX Network API v7.1 UDP client (`0x00 0x00` probe + `0x01` big-endian `int32` reports) for USB adapter + donor DualShock 4 setups.
  3. **`VirtualGamepadDriver` (Companion IPC):** 48-byte fixed LE binary IPC feeder for Windows `ViGEmBus` / Linux `uinput` companion processes.
  4. **`MockConsoleLoopbackDriver` (Testing):** Telemetry-recording virtual console target for automated integration and E2E tests.
- **Flutter Mobile Client (10 Functional Screens):** Dark gaming-inspired Material 3 UI with Riverpod DI, live `CustomPainter` DualSense/DS4 schematic & sparkline diagnostics, Virtual Test Controller Injector, and native Swift (`GameController.framework` + `CoreHaptics`) and Kotlin (`InputManager`, `SensorManager`, `android.hardware.BatteryState`) platform plugins.

---

## Architecture & Feasibility Documentation

Pre-coding engineering specifications are located under [`docs/`](./docs):

| Document | Summary |
| :--- | :--- |
| [**01 — Technical Feasibility, OS Restrictions & PlayStation Input Injection Analysis**](./docs/01-feasibility-and-limitations.md) | iOS `GameController.framework` and Android `InputManager` / `hid-playstation` capabilities and quirks, why unjailbroken smartphones cannot directly spoof Bluetooth Classic/USB HID controllers to PS4/PS5, and comparative evaluation of all 4 PlayStation input injection approaches. |
| [**02 — System Architecture, Binary Wire Protocol & MVP Specification**](./docs/02-system-architecture-and-mvp.md) | End-to-end P2P/Relay topology and latency budgets, tech stack selection, exact byte offsets for the 52-byte `ControllerInputFrame` and 80-byte E2EE `EncryptedEnvelope`, 120 ms watchdog state machine, 10 clean SOLID modules, 10 UI screens, hardware-software matrices, and incremental verification plan. |

---

## Monorepo Structure

```text
remote-ps-controller-bridge/
├── docs/
│   ├── 01-feasibility-and-limitations.md   # Platform & PS4/PS5 protocol feasibility analysis
│   └── 02-system-architecture-and-mvp.md   # System architecture, wire spec & MVP blueprint
├── packages/
│   ├── shared-protocol/                    # @ps-bridge/shared-protocol (TS binary codecs, E2EE, validation, telemetry, vectors.json)
│   ├── backend-server/                     # @ps-bridge/backend-server (Auth, profiles, friends, sessions, signaling & binary WS relay)
│   ├── ps-bridge/                          # @ps-bridge/ps-bridge (5-gate pipeline, 120 ms watchdog, console drivers & control WS)
│   └── apple-controller-kit/               # AppleControllerKit SwiftPM package (Swift 6.0, GameController.framework, zero CocoaPods)
├── apps/
│   └── mobile_app/                         # Flutter 3.47 mobile app (10 screens, Riverpod, native iOS/macOS Swift & Android Kotlin plugins)
├── scripts/
│   └── verify-e2e.mjs                      # Live multi-process end-to-end verification harness
├── package.json                            # Root npm workspaces & scripts
├── tsconfig.base.json                      # Shared strict TypeScript 5 configuration
├── .gitignore
├── LICENSE                                 # MIT License
└── README.md
```

## Tech Stack

- **Wire Protocol & E2EE:** 52-byte LE binary frames, X25519 ECDH, HKDF-SHA256, ChaCha20-Poly1305 / AES-256-GCM (`node:crypto` on Node.js; `cryptography` on Dart)
- **Backend & Input Bridge:** Node.js `26+`, TypeScript `5.9` (`npm` workspaces), `ws` (`TCP_NODELAY`, `perMessageDeflate: false`), `scrypt` + HS256 JWT, `node:sqlite` (WAL) with PostgreSQL repository contract
- **Apple Native Package:** Swift `6.0` strict concurrency, SwiftPM (`AppleControllerKit`), `GameController.framework`, `CoreHaptics` (no CocoaPods required)
- **Mobile Client:** Flutter `3.47` / Dart `3.13`, `flutter_riverpod`, native iOS/macOS Swift & Android Kotlin platform channels

---

## Getting Started

### Prerequisites

- **Node.js** `>= 22` (verified on `v26.13.0`) and **npm** `>= 10` (verified on `11.20.0`)
- **Swift** `>= 6.0` / Xcode (optional, for `AppleControllerKit` on macOS/iOS)
- **Flutter** `3.47+` / Dart `3.13+` (optional, for `apps/mobile_app`)

### Install, Build & Test (TypeScript Workspaces)

```bash
git clone https://github.com/m365980/remote-ps-controller-bridge.git
cd remote-ps-controller-bridge

npm install
npm run build
npm run typecheck
npm test
```

### Run Live End-to-End Verification

```bash
node scripts/verify-e2e.mjs
```

### Run Swift Package Tests (macOS)

```bash
swift test --package-path packages/apple-controller-kit --scratch-path /tmp/apple-controller-kit-build
```

### Analyze & Test Flutter App

```bash
cd apps/mobile_app
flutter pub get
flutter analyze
flutter test
```

### Start Services Locally

```bash
# Backend (auth, signaling & binary WS relay)
node packages/backend-server/dist/cli.js

# PlayStation Input Bridge daemon (choose driver: mock-loopback | remote-play-lan | gimx-udp | virtual-gamepad)
node packages/ps-bridge/dist/cli.js --driver mock-loopback --backend ws://127.0.0.1:8080/ws --session-id <SESSION_ID> --token <JWT> --ticket <HOST_TICKET>
```

---

## Verified Test Summary

All automated checks below were executed locally on `macos_arm64` (`Node v26.13.0`, `TypeScript 5.9.3`, `Swift 6.4.2`, `Flutter 3.47.8` / `Dart 3.13.7`):

| Target | Command | Result |
| :--- | :--- | :--- |
| **`@ps-bridge/shared-protocol`** | `npm test -w @ps-bridge/shared-protocol` | **26/26 passed** (10 suites, incl. 10,000-mutation fuzz test & `vectors.json`) |
| **`@ps-bridge/backend-server`** | `npm test -w @ps-bridge/backend-server` | **12/12 passed** (4 suites; SQLite WAL, auth/JWT, friends, sessions, binary WS relay) |
| **`@ps-bridge/ps-bridge`** | `npm test -w @ps-bridge/ps-bridge` | **14/14 passed** (6 suites; 5-gate pipeline, 120 ms watchdog, `peer_left`, GIMX/RP/Virtual drivers) |
| **`AppleControllerKit`** | `swift test --package-path packages/apple-controller-kit --scratch-path /tmp/apple-controller-kit-build` | **15/15 passed** (byte-exact `vectors.json` parity & `GameController` mapping) |
| **`apps/mobile_app`** | `flutter analyze && flutter test` | **0 analyzer issues, 23/23 passed** (byte-exact `vectors.json` incl. E2EE, all 10 screens) |
| **Live Multi-Process E2E** | `node scripts/verify-e2e.mjs` | **8/8 stages passed** (9.73s; 1,000/1,000 encrypted 80B frames at 120 Hz, `P99 = 0.429 ms`, 100% attack rejection, watchdog silent freeze 3 pulses in `140.8 ms` & abrupt cut in `20.6 ms`) |

### Hardware & Environment Validation Limits

The automated suites above validate wire protocols, E2EE cryptography, relay security, watchdog safety, GIMX UDP framing, Remote Play `SRCH`/`WAKEUP`/`RP-Regist`/Takion packet construction, native Swift mapping, and all 10 Flutter UI screens using loopback simulators and unit/widget tests. **Not yet validated on physical target hardware:**

- Live pairing and gameplay injection against physical PS4 / PS5 hardware with active PSN credentials and current console firmware
- Physical Bluetooth pairing and polling latency benchmarks with DualShock 4 / DualSense controllers on iOS and Android devices
- Full Android Gradle APK compilation and on-device execution of `PsControllerPlugin.kt`

## License

Released under the [MIT License](./LICENSE).

## Author

- **m365980** — [@m365980](https://github.com/m365980)
