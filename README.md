# Remote PlayStation Controller Bridge

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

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

## Core Features & Engineering Scope

- **100% DualShock 4 & DualSense Input Fidelity:** Captures D-pad, Cross/Circle/Square/Triangle, L1/R1, digital + 8-bit analog L2/R2 triggers, L3/R3, 16-bit Left/Right thumbsticks, Options, Share/Create, PS Home, Touchpad Click, Mic Mute, two-finger 12-bit capacitive touchpad coordinates (`1920×942` DS4 / `1920×1080` DualSense), 6-axis gyroscope & accelerometer IMU telemetry, controller model ID, and battery state.
- **52-Byte Compact Binary Wire Protocol:** Little-endian byte-packed `ControllerInputFrame` (`0x5053` magic, monotonic `uint32` sequence number, `uint64` microsecond timestamp) replacing verbose JSON payloads.
- **End-to-End Authenticated Encryption (80-Byte Envelope):** Ephemeral X25519 ECDH key exchange with HKDF-SHA256 key derivation, ChaCha20-Poly1305 / AES-256-GCM AEAD encryption, 64-packet sliding anti-replay window, strict 5-gate packet validation, and `300 pkt/s` token-bucket rate limiting.
- **Low-Latency P2P & Fallback Transport:** Unordered, unreliable WebRTC UDP DataChannel (`ordered: false, maxRetransmits: 0`) primary path with automatic failover to a `TCP_NODELAY` zero-knowledge Binary WebSocket Relay across symmetric NATs.
- **120 ms Stuck-Button Prevention Watchdog:** Dead-man safety timer on the PlayStation Input Bridge that immediately emits 3× neutral zero-state controller pulses if packet flow stalls beyond `120 ms` or a peer disconnects.
- **Pluggable PlayStation Output Drivers:**
  1. **Direct PS4/PS5 Remote Play LAN Protocol Driver (Primary — Zero Extra Hardware):** Headless `RP-Regist`, `session_ctrl`, and `Takion` UDP control/feedback injection over Gigabit LAN with zero-decode A/V packet drop (supports both native PS5 and PS4 games).
  2. **Virtual Gamepad Companion Driver (Secondary):** Kernel virtual DualShock 4 (`ViGEmBus` on Windows / `uinput` on Linux) paired with official Sony PS Remote Play.
  3. **GIMX UDP Hardware Bridge Driver (Tertiary):** Physical USB HID injection via GIMX adapter + donor DualShock 4 cryptographic passthrough.
- **Live Network Diagnostics:** Binary `PING`/`PONG` RTT measurement, EWMA smoothed latency, RFC 3550 jitter tracking, 256-packet sequence-gap packet-loss percentage, and automatic session reconnection.

---

## Architecture & Feasibility Documentation

Phase 1 pre-coding engineering specifications are finalized and audited under [`docs/`](./docs):

| Document | Summary |
| :--- | :--- |
| [**01 — Technical Feasibility, OS Restrictions & PlayStation Input Injection Analysis**](./docs/01-feasibility-and-limitations.md) | Exhaustive investigation of iOS `GameController.framework` (`GCDualShockGamepad`, `GCDualSenseGamepad`, 2-point touchpad, `GCMotion`, `GCDeviceBattery`), Android `InputManager` & `hid-playstation` (`SensorManager`, `BatteryState`, touchpad source quirks), why unjailbroken smartphones cannot directly spoof Bluetooth Classic/USB HID controllers to PS4/PS5, and comparative evaluation of all 4 PlayStation input injection approaches. |
| [**02 — System Architecture, Binary Wire Protocol & MVP Specification**](./docs/02-system-architecture-and-mvp.md) | Complete system specification covering end-to-end P2P/Relay topology and latency budgets, evidence-based tech stack selection, exact byte offsets for the 52-byte `ControllerInputFrame` and 80-byte E2EE `EncryptedEnvelope`, 120 ms stuck-button watchdog state machine, 10 clean SOLID modules, 10 functional mobile UI screens, User A / User B hardware-software matrices, and the 6-phase incremental build & automated verification plan. |

---

## Tech Stack

- **Mobile Client (`Flutter` + Native Channels):** Flutter `3.47+` / Dart `3.13+` (Riverpod DI), iOS Swift `6.4` (`GameController.framework` via `MethodChannel` / `EventChannel`), Android Kotlin (`InputManager`, `InputDevice.getSensorManager()`, `BatteryState`)
- **Signaling, Auth & Binary Relay Backend:** Node.js `26+`, TypeScript (`npm` workspaces), `ws` (`TCP_NODELAY` binary relay + WebRTC signaling), `scrypt` + JWT authentication, clean repository layer backed by `node:sqlite` (WAL) and PostgreSQL contract
- **PlayStation Input Bridge:** Node.js `26+`, TypeScript, pluggable `IPlayStationOutputDriver` (`RemotePlayLanDriver`, `VirtualGamepadDriver`, `GimxUdpDriver`, `MockConsoleLoopbackDriver`)
- **Cryptography & Wire Protocol:** X25519 ECDH, HKDF-SHA256, ChaCha20-Poly1305 / AES-256-GCM, 52-byte binary input frames (`80 B` encrypted wire envelope)

## Current Repository Structure

```text
remote-ps-controller-bridge/
├── docs/
│   ├── 01-feasibility-and-limitations.md    # Phase 1 OS & PS4/PS5 protocol feasibility analysis
│   └── 02-system-architecture-and-mvp.md    # Phase 1 system architecture, binary wire spec & MVP plan
├── .gitignore                               # Tailored Node/TS, Flutter/Dart, iOS/Android, DB & secret rules
├── LICENSE                                  # MIT License
└── README.md                                # Project overview & documentation index
```

## Getting Started

Clone the repository and review the Phase 1 engineering specifications:

```bash
git clone https://github.com/m365980/remote-ps-controller-bridge.git
cd remote-ps-controller-bridge
```

- Start with [`docs/01-feasibility-and-limitations.md`](./docs/01-feasibility-and-limitations.md) for platform capabilities, OS restrictions, and PlayStation console protocol mechanics.
- Continue to [`docs/02-system-architecture-and-mvp.md`](./docs/02-system-architecture-and-mvp.md) for the wire protocol layout, E2EE security model, clean architecture module interfaces, and Phase 2 implementation blueprint.

> **Project Status:** **Phase 1 Complete** (Platform Feasibility & System Architecture Specifications finalized and audited). Workspace package scaffolding (`packages/` and `apps/`) and automated test suites follow the 6-phase plan in [`docs/02-system-architecture-and-mvp.md`](./docs/02-system-architecture-and-mvp.md).

## License

Released under the [MIT License](./LICENSE).

## Author

- **m365980** — [@m365980](https://github.com/m365980)
