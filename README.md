# Remote PlayStation Controller Bridge

[![CI](https://github.com/m365980/remote-ps-controller-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/m365980/remote-ps-controller-bridge/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Node.js](https://img.shields.io/badge/Node.js-26+-339933.svg)](https://nodejs.org/)
[![TypeScript](https://img.shields.io/badge/TypeScript-5.9-3178C6.svg)](https://www.typescriptlang.org/)
[![Python](https://img.shields.io/badge/Python-3.12+-3776AB.svg)](https://www.python.org/)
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
    Bridge -->|"Takion UDP Remote Play LAN /\nVirtual DS4 Companion / GIMX Hardware"| PS["PlayStation 4 / PlayStation 5"]
```

## Key Features

- **Full DualShock 4 & DualSense Input Fidelity:** D-pad (with SOCD cleaning), Cross/Circle/Square/Triangle, L1/R1, digital + 8-bit analog L2/R2 triggers, L3/R3, 16-bit Left/Right thumbsticks, Options, Share/Create, PS Home, Touchpad Click, Mic Mute, DualSense Edge paddles, two-finger 12-bit capacitive touchpad coordinates (`1920×942` DS4 / `1920×1080` DualSense), 6-axis gyroscope & accelerometer IMU telemetry, controller model ID, and battery/charging state.
- **52-Byte Compact Binary Wire Protocol:** Little-endian byte-packed `ControllerInputFrame` (`0x5053` magic, monotonic `uint32` sequence number, `uint64` microsecond timestamp) with byte-for-byte parity verified across **TypeScript**, **Swift**, and **Dart** via [`packages/shared-protocol/test/vectors.json`](./packages/shared-protocol/test/vectors.json).
- **End-to-End Authenticated Encryption (80-Byte Envelope):** Ephemeral X25519 ECDH key exchange with HKDF-SHA256 directional keys, 6-digit SAS verification code, ChaCha20-Poly1305 / AES-256-GCM AEAD encryption, RFC 6479 64-packet sliding anti-replay window, strict 5-gate validation pipeline, and `300 pkt/s` (burst `32`) token-bucket rate limiting.
- **Production-Ready Backend (SQLite WAL + PostgreSQL):** Node.js + TypeScript service with `scrypt` password hashing, HS256 JWT + rotating SHA-256 refresh tokens, parameterized PostgreSQL repositories + SQL schema migration (`001_initial_postgres.sql`), profiles, friends & presence, 6-character Crockford Base32 private session codes, friend invites, `perMessageDeflate: false` zero-knowledge binary relay, Prometheus `GET /metrics` (zero PII), structured JSON logging (`LOG_LEVEL`), and graceful `SIGINT`/`SIGTERM` shutdown.
- **120 ms Stuck-Button Prevention Watchdog:** Independent dead-man timer on both the PlayStation Input Bridge and Python Virtual Gamepad Companion that emits neutral zero-state pulses if packet flow stalls beyond `120 ms`, on `SESSION_CLOSE`, on pause, or on abrupt remote peer disconnect (`peer_left` / socket cut).
- **Pluggable PlayStation Output Drivers:**
  1. **`RemotePlayLanDriver` (Primary — Zero Extra Hardware):** UDP `SRCH` discovery (`987`/`9302`), `WAKEUP`, `POST /sce/rp/regist` AES-128-CBC pairing (`TCP 9295`), `/sce/rp/session/ctrl` + PS4/PS5 `RP-Version` negotiation + ECDH P-256 key share (`sessionCtrl.ts`), Senkusha UDP `9297` RTT/MTU probe (`senkushaProbe.ts`), encrypted credential storage, and headless Takion UDP `FEEDBACK_EVENT`/`FEEDBACK_STATE` v12 packets (discards A/V UDP packets with zero decode overhead).
  2. **`VirtualGamepadDriver` + Python Companion (`ps-bridge-companion`):** 48-byte fixed LE binary IPC (`0x4756`, UDP `127.0.0.1:51920`) feeding [`packages/virtual-gamepad-companion`](./packages/virtual-gamepad-companion/README.md) for Windows `ViGEmBus` / Linux `/dev/uinput` DualShock 4 emulation with independent `120 ms` watchdog.
  3. **`GimxUdpDriver` (Hardware Bridge):** GIMX Network API v7.1 UDP client (`0x00 0x00` probe + `0x01` big-endian `int32` reports) for USB adapter + donor DualShock 4 setups.
  4. **`MockConsoleLoopbackDriver` (Testing):** Telemetry-recording virtual console target for automated integration and E2E tests.
- **Flutter Mobile Client (PlayStation Pro Design System — 10 Functional Screens):** Atmospheric dark Material 3 console UI (`PsAmbientScaffold`, `PsGlassCard`, `PsSignalBars`, `PsCodeDisplay`) with Riverpod DI, local JSON `Settings` & saved bridge profile persistence, sculpted two-tone DualSense vector `ControllerSchematicPainter` (trapezoidal dot-matrix 2-finger touchpad, Edge paddles, L2/R2 gauges), 3D `ImuHorizonPainter`, Dual-Peer Esports HUD, `SparklinePainter` telemetry charts, Virtual Test Controller Injector, responsive mobile (`390×844`) and desktop (`1280×860`) layouts, and native Swift (`GameController.framework` + `CoreHaptics`) and Kotlin (`InputManager`, `SensorManager`, `android.hardware.BatteryState`) plugins compiled cleanly for **macOS**, **iOS Simulator**, and **Android (`arm64`)**.
- **CI/CD & Container Infrastructure:** GitHub Actions workflow (`.github/workflows/ci.yml`), multi-stage non-root Dockerfiles (`Dockerfile.backend`, `Dockerfile.ps-bridge`), `docker-compose.yml` (with `turn` and `bridge` profiles), `coturn` template, and `.env.example`.

---

## UI Preview & Screenshots

All 6 showcase captures below are rendered directly from the Flutter client at 2× Retina resolution (`2360×1640`) with live DualSense input snapshots and real-time telemetry sparkline samples:

| Welcome & 3-Node E2EE Pipeline | Command-Center Bento Dashboard |
| :---: | :---: |
| ![Welcome Hero & E2EE Pipeline](./docs/screenshots/01-welcome.png) | ![Command-Center Home Dashboard](./docs/screenshots/02-home-dashboard.png) |
| **Sculpted DualSense Diagnostic Lab & 6-Axis IMU** | **Dual-Peer Esports Active Session HUD** |
| ![Controller Diagnostic Studio](./docs/screenshots/03-controller-test-lab.png) | ![Active Gaming Session HUD](./docs/screenshots/04-active-session-hud.png) |
| **Live Network Telemetry & Security Counters** | **3-Step Host Wizard & 6-Keycap Room Code** |
| ![Network Performance Telemetry](./docs/screenshots/05-network-telemetry.png) | ![Create Session Host Wizard](./docs/screenshots/06-create-session.png) |

---

## Architecture & Feasibility Documentation

Pre-coding engineering specifications and companion setup guides:

| Document | Summary |
| :--- | :--- |
| [**01 — Technical Feasibility, OS Restrictions & PlayStation Input Injection Analysis**](./docs/01-feasibility-and-limitations.md) | iOS `GameController.framework` and Android `InputManager` / `hid-playstation` capabilities and quirks, why unjailbroken smartphones cannot directly spoof Bluetooth Classic/USB HID controllers to PS4/PS5, and comparative evaluation of all 4 PlayStation input injection approaches. |
| [**02 — System Architecture, Binary Wire Protocol & MVP Specification**](./docs/02-system-architecture-and-mvp.md) | End-to-end P2P/Relay topology and latency budgets, tech stack selection, exact byte offsets for the 52-byte `ControllerInputFrame` and 80-byte E2EE `EncryptedEnvelope`, 120 ms watchdog state machine, 10 clean SOLID modules, 10 UI screens, hardware-software matrices, and incremental verification plan. |
| [**03 — Hardware Deployment & Field Testing Guide**](./docs/03-hardware-deployment-and-testing.md) | Step-by-step guide for self-hosting backend + `coturn` + Prometheus `/metrics`, PS4/PS5 Remote Play pairing, Windows `ViGEmBus` / Linux `/dev/uinput` / GIMX setups, physical Android/iOS deployment, and end-to-end field validation checklist. |
| [**Virtual Gamepad Companion Guide**](./packages/virtual-gamepad-companion/README.md) | Windows `ViGEmBus` + official Sony PS Remote Play setup, Linux `/dev/uinput` udev rules, macOS loopback testing, and `ps-bridge-companion` CLI usage. |

---

## Monorepo Structure

```text
remote-ps-controller-bridge/
├── .github/workflows/ci.yml               # GitHub Actions (Node 22/24 + E2E + companion E2E, Python, Swift macOS, Flutter 3.47.8)
├── docs/
│   ├── 01-feasibility-and-limitations.md   # Platform & PS4/PS5 protocol feasibility analysis
│   ├── 02-system-architecture-and-mvp.md   # System architecture, wire spec & MVP blueprint
│   ├── 03-hardware-deployment-and-testing.md # Hardware deployment & field validation guide
│   └── screenshots/                        # 2x Retina PlayStation Pro UI showcase captures (01..06)
├── infra/
│   └── coturn/turnserver.conf.template     # Production TURN server config template
├── packages/
│   ├── shared-protocol/                    # @ps-bridge/shared-protocol (TS binary codecs, E2EE, validation, telemetry, vectors.json)
│   ├── backend-server/                     # @ps-bridge/backend-server (Auth, SQLite WAL & PostgreSQL, /metrics, signaling & WS relay)
│   ├── ps-bridge/                          # @ps-bridge/ps-bridge (5-gate pipeline, 120 ms watchdog, RP/Senkusha/SessionCtrl/GIMX/Virtual drivers)
│   ├── virtual-gamepad-companion/          # Python 3 companion daemon (ViGEmBus / uinput / loopback, 48B LE UDP + 120 ms watchdog)
│   └── apple-controller-kit/               # AppleControllerKit SwiftPM package (Swift 6.0, GameController.framework, zero CocoaPods)
├── apps/
│   └── mobile_app/                         # Flutter 3.47 mobile app (10 screens, Riverpod, settings persistence, native Swift & Kotlin plugins)
├── scripts/
│   ├── verify-e2e.mjs                      # Live multi-process end-to-end verification harness
│   └── verify-companion-e2e.mjs            # Cross-language Node.js VirtualGamepadDriver -> Python companion UDP E2E harness
├── .env.example                            # Documented backend & bridge environment variables (placeholders only)
├── Dockerfile.backend                      # Multi-stage non-root backend container
├── Dockerfile.ps-bridge                    # Multi-stage non-root PlayStation Input Bridge container
├── docker-compose.yml                      # backend + optional coturn (turn) & ps-bridge (bridge) profiles
├── package.json                            # Root npm workspaces & scripts
├── tsconfig.base.json                      # Shared strict TypeScript 5 configuration
├── .gitignore
├── LICENSE                                 # MIT License
└── README.md
```

## Tech Stack

- **Wire Protocol & E2EE:** 52-byte LE binary frames, X25519 ECDH, HKDF-SHA256, ChaCha20-Poly1305 / AES-256-GCM (`node:crypto` on Node.js; `cryptography` on Dart)
- **Backend & Input Bridge:** Node.js `26+`, TypeScript `5.9` (`npm` workspaces), `ws` (`TCP_NODELAY`, `perMessageDeflate: false`), `scrypt` + HS256 JWT, `node:sqlite` (WAL) + parameterized PostgreSQL adapter, Prometheus `/metrics`
- **Virtual Gamepad Companion:** Python `3.12+` standard library core + optional `vgamepad` (Windows) / `evdev` (Linux) extras
- **Apple Native Package:** Swift `6.0` strict concurrency, SwiftPM (`AppleControllerKit`), `GameController.framework`, `CoreHaptics` (no CocoaPods required)
- **Mobile Client:** Flutter `3.47` / Dart `3.13`, `flutter_riverpod`, local JSON settings store, native iOS/macOS Swift & Android Kotlin platform channels
- **CI & Containers:** GitHub Actions, Docker multi-stage builds, Docker Compose, Coturn

---

## Getting Started

### Prerequisites

- **Node.js** `>= 22` (verified on `v26.13.0`) and **npm** `>= 10` (verified on `11.20.0`)
- **Python** `>= 3.12` (optional, for `packages/virtual-gamepad-companion`)
- **Swift** `>= 6.0` / Xcode (optional, for `AppleControllerKit` on macOS/iOS)
- **Flutter** `3.47+` / Dart `3.13+` (optional, for `apps/mobile_app`)
- **Docker** (optional, for containerized deployment)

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
node scripts/verify-companion-e2e.mjs
```

### Run Python Virtual Gamepad Companion Tests & Daemon

```bash
cd packages/virtual-gamepad-companion
python3 -m unittest discover -s tests -v
python3 -m companion --backend auto --host 127.0.0.1 --port 51920 --watchdog-ms 120
```

See [`packages/virtual-gamepad-companion/README.md`](./packages/virtual-gamepad-companion/README.md) for Windows `ViGEmBus` and Linux `/dev/uinput` setup.

### Run Swift Package Tests (macOS)

```bash
swift test --package-path packages/apple-controller-kit --scratch-path /tmp/apple-controller-kit-build
```

### Analyze, Test & Build Flutter App

```bash
cd apps/mobile_app
flutter pub get
flutter analyze
flutter test

# Native debug builds
flutter build macos --debug
flutter build ios --simulator --debug
flutter build apk --debug --target-platform android-arm64
```

### Start Services Locally or with Docker Compose

```bash
# Backend (auth, signaling, binary WS relay & Prometheus /metrics)
node packages/backend-server/dist/cli.js

# PlayStation Input Bridge daemon (driver: mock-loopback | remote-play-lan | gimx-udp | virtual-gamepad)
# Supports CLI flags, PS_BRIDGE_* env vars, or --config <path.json>
node packages/ps-bridge/dist/cli.js --driver mock-loopback --backend ws://127.0.0.1:8080/ws --session-id <SESSION_ID> --token <JWT> --ticket <HOST_TICKET>

# Docker Compose (copy .env.example to .env and replace placeholder secrets first)
cp .env.example .env
docker compose up --build backend
# Optional profiles:
docker compose --profile turn up -d coturn
docker compose --profile bridge up --build ps-bridge
```

---

## Verified Test & Build Summary

All automated checks below were executed locally on `macos_arm64` (`Node v26.13.0`, `TypeScript 5.9.3`, `Python 3.15.0a8`, `Swift 6.4.2`, `Xcode 27.2`, `Flutter 3.47.8` / `Dart 3.13.7`) — **144 unit/widget/integration tests + 8/8 live stack E2E stages + 5/5 cross-language companion E2E stages passing**:

| Target | Command | Result |
| :--- | :--- | :--- |
| **`@ps-bridge/shared-protocol`** | `npm test -w @ps-bridge/shared-protocol` | **26/26 passed** (10 suites, incl. 10,000-mutation fuzz test & `vectors.json`) |
| **`@ps-bridge/backend-server`** | `npm test -w @ps-bridge/backend-server` | **17/17 passed** (6 suites; SQLite WAL, PostgreSQL adapter, auth/JWT, friends, sessions, WS relay, Prometheus `/metrics`) |
| **`@ps-bridge/ps-bridge`** | `npm test -w @ps-bridge/ps-bridge` | **18/18 passed** (9 suites; 5-gate pipeline, 120 ms watchdog, `peer_left`, Senkusha/SessionCtrl/RP/GIMX/Virtual drivers, config loader) |
| **`virtual-gamepad-companion`** | `python3 -m unittest discover -s tests -v` | **23/23 passed** (48B LE protocol parity, fake `vgamepad`/`evdev` mapping, UDP server, 120 ms watchdog, CLI) |
| **`AppleControllerKit`** | `swift test --package-path packages/apple-controller-kit --scratch-path /tmp/apple-controller-kit-build` | **15/15 passed** (byte-exact `vectors.json` parity & `GameController` mapping) |
| **`apps/mobile_app`** | `flutter analyze && flutter test` | **0 analyzer issues, 45/45 passed** (`~1` Retina screenshot generator gated on `GENERATE_SCREENSHOTS=1`; byte-exact `vectors.json` incl. E2EE, settings persistence, all 10 screens across `390×844` phone & `1280×860` desktop w/ `0px` overflow) |
| **Native Mobile Builds** | `flutter build macos/ios/apk` | **macOS PASS** (`ps_bridge_app.app`), **iOS Simulator PASS** (`Runner.app`), **Android `arm64` APK PASS** (`app-debug.apk`, `75M`) |
| **Live Multi-Process E2E** | `node scripts/verify-e2e.mjs` | **8/8 stages passed** (`9.70s`; 1,000/1,000 encrypted 80B frames at 120 Hz, `P99 = 0.274 ms`, `PING` RTT `0.71 ms`, 100% attack rejection, watchdog silent freeze `136.1 ms` & socket cut `18.6 ms`) |
| **Cross-Language Companion E2E** | `node scripts/verify-companion-e2e.mjs` | **5/5 stages passed** (live Node.js `VirtualGamepadDriver` -> Python `CompanionUdpServer` 48B LE UDP: 24/24 byte-exact frames, `120 ms` watchdog auto-reset, strict malformed packet rejection & recovery `seq=100`, graceful exit `0`) |
| **CI & Compose Config** | YAML parse & `docker compose config` | **PASS** (`.github/workflows/ci.yml` 4 jobs w/ pinned Flutter `3.47.8`, `docker-compose.yml` 3 services) |

### Validation Limits

- **Physical hardware & PSN credentials:** Live pairing and gameplay injection against physical PS4 / PS5 consoles, physical Bluetooth DualShock 4 / DualSense latency benchmarks on iOS/Android, and real `ViGEmBus` / Linux `/dev/uinput` kernel device injection require target hardware and were verified via loopback simulators, mocked driver modules, and unit/widget suites.
- **Android multi-ABI APK:** `flutter build apk --debug --target-platform android-arm64` compiled and packaged cleanly; the full multi-ABI build hit a host network error (`No route to host`) while fetching `armeabi_v7a_debug` and `x86_64_debug` engine artifacts from `storage.googleapis.com`.
- **Docker daemon:** `docker compose config` passed, but `docker build` was not executed locally because the Docker daemon was not running.

## License

Released under the [MIT License](./LICENSE).

## Author

- **m365980** — [@m365980](https://github.com/m365980)
