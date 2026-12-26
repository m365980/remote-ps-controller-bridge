# Remote PlayStation Controller Bridge

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

Low-latency peer-to-peer mobile and host bridge for transmitting physical PS4 DualShock 4 and PS5 DualSense controller inputs over the internet to a target PlayStation console.

---

## Overview

**Remote PlayStation Controller Bridge** enables a remote player (**User B**) to connect a physical PlayStation 4 (DualShock 4) or PlayStation 5 (DualSense) controller to their device over Bluetooth and transmit real-time controller state across the internet to a PlayStation console owner (**User A**), where a local PlayStation Input Bridge delivers those inputs to a PS4 or PS5.

Unlike remote screen-sharing tools, this project focuses strictly on **ultra-low-latency controller transport and console input injection** without video encoding or decoding overhead.

## Core Capabilities & Scope

- **Full DualShock 4 & DualSense Input Fidelity:** Captures D-pad, Cross/Circle/Square/Triangle, L1/R1, analog + digital L2/R2 triggers, L3/R3, Left/Right analog sticks, Options, Share/Create, PS, Mute, two-point capacitive touchpad coordinates and click, 6-axis gyroscope/accelerometer motion telemetry, controller model ID, and battery state.
- **Compact Binary Wire Protocol:** Fixed-layout binary input frames with monotonic sequence numbers and microsecond timestamps rather than high-overhead JSON payloads.
- **Low-Latency P2P & Relay Transport:** Unordered, unreliable WebRTC UDP DataChannel (`ordered: false, maxRetransmits: 0`) primary path for real-time input delivery, paired with a binary WebSocket relay fallback when strict symmetric NATs prevent direct peer-to-peer connectivity.
- **Safety & Security Controls:** End-to-end authenticated encryption, packet schema/bounds validation, anti-replay sequence tracking, rate limiting, automatic session reconnection, and a **stuck-button prevention watchdog** that zeroes all active inputs if packet flow stalls or drops.
- **Pluggable PlayStation Input Bridge:** Modular host/LAN bridge architecture supporting PS4/PS5 LAN Remote Play control sessions, PC virtual controller output, and hardware USB/HID bridge adapters.
- **Live Network Telemetry:** Continuous RTT (`PING`/`PONG`), smoothed average latency, jitter, and sequence-gap packet-loss monitoring.

## Architecture-First Engineering Workflow

Because unjailbroken iOS and Android devices cannot directly spoof an authenticated Bluetooth Classic HID DualShock 4 or DualSense controller to a PS4 or PS5 console using public OS APIs, this repository follows an **architecture-first workflow**:

1. **Phase 1 — Platform Feasibility & System Architecture:** Rigorous verification of iOS `GameController`, Android `InputManager`/`SensorManager`, Sony PS4/PS5 Remote Play LAN control protocols, virtual/hardware HID injection boundaries, binary packet specifications, and 10-module clean architecture boundaries.
2. **Phase 2 — Core Protocol, Backend, Console Bridge & Client Implementation:** Incremental implementation and automated testing of the shared binary wire protocol, signaling/relay/session backend, PlayStation Input Bridge drivers, and client UI/controller modules.

## Planned Tech Stack

- **Wire Protocol & Security:** Custom byte-packed binary frames, X25519 key agreement, authenticated AEAD encryption (ChaCha20-Poly1305 / AES-256-GCM), dead-man input watchdog
- **Signaling, Auth & Binary Relay Backend:** Node.js, TypeScript, WebSockets, JWT authentication, SQLite / PostgreSQL repository abstraction
- **Client & Native Controller Capture:** Cross-platform client architecture with native iOS Swift (`GameController.framework`) and Android Kotlin (`InputManager` / `SensorManager` / `BatteryState`) input channels
- **PlayStation Input Bridge:** Pluggable driver layer for PS4/PS5 LAN Remote Play control protocol sessions, virtual DualShock 4 companion output, and GIMX/UDP hardware bridges

## Getting Started

Clone the repository:

```bash
git clone https://github.com/m365980/remote-ps-controller-bridge.git
cd remote-ps-controller-bridge
```

> **Status:** Initial repository scaffolding and Phase 1 feasibility/architecture specifications are currently underway. Build, test, and run commands for each workspace package will be added alongside the Phase 2 implementation commits.

## License

Released under the [MIT License](./LICENSE).

## Author

- **m365980** — [@m365980](https://github.com/m365980)
