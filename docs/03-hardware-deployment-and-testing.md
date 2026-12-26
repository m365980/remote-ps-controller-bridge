# 03 — Hardware Deployment & Field Testing Guide

**Project:** Remote PlayStation Controller Bridge (`remote-ps-controller-bridge`)  
**Scope:** Production self-hosting, physical PlayStation 4 / PlayStation 5 console wiring, iOS / Android / macOS mobile client deployment, and live hardware safety & latency field validation.  
**Related Docs:** [`01-feasibility-and-limitations.md`](./01-feasibility-and-limitations.md) · [`02-system-architecture-and-mvp.md`](./02-system-architecture-and-mvp.md) · [`packages/virtual-gamepad-companion/README.md`](../packages/virtual-gamepad-companion/README.md)

---

## 1. Self-Hosting Backend + TURN (`docker-compose.yml` + `coturn`)

The signaling, authentication, friend presence, and zero-knowledge 80-byte binary WebSocket relay server (`@ps-bridge/backend-server`) ships with multi-stage Dockerfiles ([`Dockerfile.backend`](../Dockerfile.backend), [`Dockerfile.ps-bridge`](../Dockerfile.ps-bridge)) and an optional **Coturn** STUN/TURN profile in [`docker-compose.yml`](../docker-compose.yml).

### 1.1 Configure `.env` Secrets & ICE Endpoints

Copy [`.env.example`](../.env.example) to `.env` on your host/VPS (never commit `.env`):

```bash
cp .env.example .env
```

Generate a strong 48-byte `JWT_SECRET` and configure your public domain/IP:

```bash
# Generate JWT_SECRET
openssl rand -base64 48
```

Key backend variables in `.env`:

| Variable | Recommended Production Value | Notes |
| :--- | :--- | :--- |
| `HOST` / `PORT` | `0.0.0.0` / `3000` | Terminate TLS (`https://` & `wss://`) via Caddy/Nginx reverse proxy on `443` forwarding to `127.0.0.1:3000` (with WebSocket `Upgrade` headers). |
| `DB_DRIVER` | `sqlite` *(standalone default)* | Uses Node.js built-in `node:sqlite` in WAL mode (`SQLITE_PATH=/data/ps-bridge.sqlite` persisted in Docker volume `ps-bridge-data`). *(Parameterized PostgreSQL repositories + `001_initial_postgres.sql` are available when embedding a `pg.Pool` via `createPostgresRepositoryBundle`.)* |
| `JWT_SECRET` | `<base64-secret>` | Required for persistent tokens across restarts (if omitted, an ephemeral CSPRNG dev secret is generated). |
| `CORS_ORIGIN` | `https://your-domain.example` | Set `*` only during local LAN testing. |
| `LOG_LEVEL` | `info` | Emits structured JSON request & operational logs (`debug`, `info`, `warn`, `error`). |
| `STUN_URLS` | `stun:stun.l.google.com:19302,stun:turn.example.com:3478` | Comma-separated STUN endpoints vended by `GET /api/v1/ice-servers`. |
| `TURN_URLS` | `turn:turn.example.com:3478?transport=udp,turn:turn.example.com:3478?transport=tcp` | Optional TURN endpoints (or supply `ICE_SERVERS_JSON` for full custom ICE arrays). |
| `TURN_USERNAME` / `TURN_CREDENTIAL` | `<turn-user>` / `<turn-secret>` | Credentials returned to authenticated peers via `GET /api/v1/ice-servers`. |

### 1.2 Configure `coturn` for Symmetric-NAT Traversal

1. Copy [`infra/coturn/turnserver.conf.template`](../infra/coturn/turnserver.conf.template) to a gitignored private config file (`infra/coturn/turnserver.conf`):
   ```bash
   cp infra/coturn/turnserver.conf.template infra/coturn/turnserver.conf
   ```
2. Edit `infra/coturn/turnserver.conf`:
   - Set `realm=turn.example.com`.
   - Replace `static-auth-secret` with `openssl rand -hex 32` (or disable `use-auth-secret` and enable `lt-cred-mech` + `user=<TURN_USERNAME>:<TURN_CREDENTIAL>` to match static `.env` credentials).
   - Uncomment and set `external-ip=<PUBLIC_IPV4>/<PRIVATE_IPV4>` if your VPS sits behind cloud 1:1 NAT (AWS EC2, GCP, Oracle Cloud).
   - Update the `coturn` volume mount in `docker-compose.yml` from `./infra/coturn/turnserver.conf.template:/etc/coturn/turnserver.conf:ro` to `./infra/coturn/turnserver.conf:/etc/coturn/turnserver.conf:ro`.
3. Open host firewall ports:
   - `TCP 443` (Reverse-proxied HTTPS/WSS) or `TCP 3000` (direct LAN testing)
   - `UDP 3478` & `TCP 3478` (STUN/TURN)
   - `TCP 5349` (TURNS TLS, once TLS certs are mounted)
   - `UDP 49160–49200` (Coturn media/data relay port range)

### 1.3 Launch & Verify `/health` and Prometheus `/metrics`

```bash
# Start backend + coturn TURN profile
docker compose --profile turn up -d --build backend coturn

# Check container health status
docker compose ps
```

Verify both operational endpoints (zero PII, tokens, or session codes are ever exposed in `/metrics`):

```bash
# 1. JSON Liveness & Relay State Check (returns HTTP 200 when SQLite WAL is healthy)
curl -fsS http://127.0.0.1:3000/health

# 2. Prometheus v0.0.4 Metrics Scrape
curl -fsS http://127.0.0.1:3000/metrics
```

Expected Prometheus series from `/metrics`:
- `ps_bridge_uptime_seconds`
- `ps_bridge_db_healthy{driver="sqlite"} 1`
- `ps_bridge_http_requests_total{method="GET",status="200"}`
- `ps_bridge_ws_connections_active`, `ps_bridge_online_users`, `ps_bridge_sessions_active`
- `ps_bridge_relay_binary_frames_forwarded_total`, `ps_bridge_relay_binary_bytes_forwarded_total`
- `ps_bridge_relay_invalid_frames_dropped_total`, `ps_bridge_relay_rate_limited_frames_dropped_total`

---

## 2. PlayStation 4 & PlayStation 5 Setup (User A — Console Owner)

### 2.1 Console Network & Remote Play Preparation (PS4 & PS5)

1. **Wire the Console via Gigabit Ethernet:** Strongly recommended over Wi-Fi to keep LAN Takion jitter `< 1.5 ms`. Assign a DHCP static IP reservation (e.g., `192.168.1.50`) on your router and ensure **AP / Client Isolation is disabled** so your bridge host can reach the console on `UDP 987` (PS4) / `UDP 9302` (PS5) and `TCP/UDP 9295–9297`.
2. **Enable Remote Play:**
   - **PS5:** `Settings -> System -> Remote Play -> Enable Remote Play` (toggle **ON**).
   - **PS4:** `Settings -> Remote Play Connection Settings -> Enable Remote Play` (check **ON**).
3. **Enable Rest Mode Network Wakeup:**
   - **PS5:** `Settings -> System -> Power Saving -> Features Available in Rest Mode` -> enable **Stay Connected to the Internet** and **Enable Turning On PS5 from Network**.
   - **PS4:** `Settings -> Power Save Settings -> Set Features Available in Rest Mode` -> enable **Stay Connected to the Internet** and **Enable Turning On PS4 from Network**.

---

### 2.2 Option A (Primary — Zero Extra Hardware): Direct Remote Play LAN Driver (`--driver remote-play-lan`)

#### Step 1: Obtain Your 64-Bit Base64 PSN Account ID & 8-Digit Console PIN
- **64-Bit Base64 PSN Account ID:** Sony's `RP-Regist` handshake requires your numeric 64-bit PSN Account ID encoded as an **8-byte little-endian Base64 string** (not your online username). Once you retrieve your numeric `account_id` (e.g., from your Sony PlayStation Account privacy data request or PSN profile page), convert it locally without sharing credentials with third-party sites:
  ```bash
  node -e 'const b = Buffer.alloc(8); b.writeBigUInt64LE(BigInt("YOUR_DECIMAL_ACCOUNT_ID")); console.log(b.toString("base64"));'
  ```
- **8-Digit Pairing PIN:** On the console, open:
  - **PS5:** `Settings -> System -> Remote Play -> Link Device`
  - **PS4:** `Settings -> Remote Play Connection Settings -> Add Device`  
  Keep the 8-digit code screen open (valid for 5 minutes) while completing registration from User A's **Create Session** screen (connected to the local bridge control WebSocket).

> [!NOTE]
> Retail PS4/PS5 consoles validate firmware-specific `RP-Version` and AES key schedule salts during `/sce/rp/regist`. If a future Sony console firmware update rotates the proprietary registration salt before community protocol tables update, switch immediately to **Option B (`--driver virtual-gamepad` + Official Sony PS Remote Play)** below, which uses Sony's official first-party Remote Play client and is immune to protocol changes.

#### Step 2: Run `@ps-bridge/ps-bridge` (CLI Flags, `--config` JSON, or Linux Docker Profile)

Build the TypeScript workspaces once on User A's LAN host (`macOS`, `Windows`, `Linux`, or `Raspberry Pi`):

```bash
npm install && npm run build
```

You can configure `ps-bridge` via **CLI flags**, **`PS_BRIDGE_*` environment variables**, or a **JSON config file (`--config`)** (precedence: `CLI flags > Environment variables > --config JSON > Defaults`):

**Method 1 — Direct CLI Invocation:**
```bash
node packages/ps-bridge/dist/cli.js \
  --driver remote-play-lan \
  --console-type PS5 \
  --target-host 192.168.1.50 \
  --control-host 0.0.0.0 \
  --control-port 9455 \
  --control-token "YOUR_LOCAL_LAN_CONTROL_SECRET" \
  --backend ws://YOUR_BACKEND_HOST:3000/ws \
  --watchdog-ms 120
```

**Method 2 — JSON Config File (`--config ./bridge.config.json`):**
```json
{
  "driver": "remote-play-lan",
  "consoleType": "PS5",
  "targetHost": "192.168.1.50",
  "controlHost": "0.0.0.0",
  "controlPort": 9455,
  "controlToken": "YOUR_LOCAL_LAN_CONTROL_SECRET",
  "backendWsUrl": "wss://bridge.example.com/ws",
  "watchdogTimeoutMs": 120
}
```
```bash
node packages/ps-bridge/dist/cli.js --config ./bridge.config.json
```

**Method 3 — Linux Docker Compose `bridge` Profile (`network_mode: host`):**
```bash
# Linux hosts only (macOS/Windows Docker Desktop VM NAT isolates LAN UDP 987/9302 broadcast;
# on macOS/Windows run `node packages/ps-bridge/dist/cli.js` directly on the host OS).
PS_BRIDGE_DRIVER=remote-play-lan \
PS_BRIDGE_CONSOLE_TYPE=PS5 \
PS_BRIDGE_TARGET_HOST=192.168.1.50 \
PS_BRIDGE_CONTROL_HOST=0.0.0.0 \
docker compose --profile bridge up -d --build ps-bridge
```

---

### 2.3 Option B (Windows): `ViGEmBus` + Official Sony PS Remote Play + `ps-bridge-companion`

Ideal when you want 100% native PS5 & PS4 compatibility backed by Sony's official desktop Remote Play client:

1. Download and install **ViGEmBus v1.22+** on your Windows 10/11 PC (reboot if prompted).
2. Install the Python companion with the `windows` extra (`vgamepad`):
   ```powershell
   pip install "./packages/virtual-gamepad-companion[windows]"
   ```
3. Start the companion UDP daemon (listens for 48-byte LE `0x4756` frames on `127.0.0.1:51920` with its own independent `120 ms` dead-man watchdog):
   ```powershell
   ps-bridge-companion --backend windows-vigem --host 127.0.0.1 --port 51920 --watchdog-ms 120 --status-interval 5
   ```
4. Open **Sony PS Remote Play** on Windows, sign into PSN, and connect to your PS4 or PS5. Confirm the virtual DualShock 4 responds when the companion starts.
5. Launch `ps-bridge` targeting the companion socket:
   ```powershell
   node packages/ps-bridge/dist/cli.js --driver virtual-gamepad --target-host 127.0.0.1 --target-port 51920 --control-host 0.0.0.0 --control-port 9455
   ```

---

### 2.4 Option C (Linux): `/dev/uinput` udev Rules + `ps-bridge-companion`

Creates a kernel-level virtual Sony DualShock 4 v2 (`VID 0x054C`, `PID 0x09CC`) consumable by `chiaki-ng` or any Linux `evdev` Remote Play client:

1. Enable `uinput` and grant non-root `input` group access:
   ```bash
   sudo modprobe uinput
   echo 'KERNEL=="uinput", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"' | \
     sudo tee /etc/udev/rules.d/99-uinput.rules
   sudo usermod -aG input "$USER"
   sudo udevadm control --reload-rules && sudo udevadm trigger
   ```
   *(Log out and back in so the `input` group membership applies.)*
2. Install the Python companion with the `linux` extra (`evdev`) and start it:
   ```bash
   pip install "./packages/virtual-gamepad-companion[linux]"
   ps-bridge-companion --backend linux-uinput --host 127.0.0.1 --port 51920 --watchdog-ms 120 --status-interval 5
   ```
3. Launch `ps-bridge` with `--driver virtual-gamepad --target-host 127.0.0.1 --target-port 51920`.

---

### 2.5 Option D (Hardware USB): GIMX Adapter + Donor DualShock 4 (`--driver gimx-udp`)

Delivers sub-millisecond physical USB wire injection on **PS4** (and **PS4 backward-compatible games on PS5**; native PS5 titles require DualSense hardware cryptographic signing and must use Option A or B):

1. On PS4, set `Settings -> Devices -> Controllers -> Communication Method: Use USB Cable`.
2. Connect your **GIMX USB adapter** (`CP2102`/`FT232RL` + `ATmega32u4` firmware `EMUPS4`) between your PC/Raspberry Pi and the PS4 USB port, and plug a powered-off **physical Donor DualShock 4** into the host PC/Pi USB port (required to answer the PS4's ~8-minute `0xF0/0xF1/0xF2` RSA-2048 challenge-response).
3. Start GIMX in network UDP listener mode (`127.0.0.1:51914`):
   ```bash
   gimx --type DS4 --src 127.0.0.1:51914 --dst /dev/ttyUSB0
   ```
4. Start `ps-bridge` using the GIMX Network API v7.1 driver (`0x00 0x00` DS4 type probe + `0x01` big-endian `int32` axis reports):
   ```bash
   node packages/ps-bridge/dist/cli.js --driver gimx-udp --target-host 127.0.0.1 --target-port 51914 --control-host 0.0.0.0 --control-port 9455
   ```

---

## 3. Mobile Client Deployment (User B & User A)

### 3.1 Physical Android 12+ (API 31+) Deployment via `adb`

Android 12+ (`API 31+`) is strongly recommended so the Linux `hid-playstation` driver exposes `InputDevice.getSensorManager()` (6-axis DualSense/DS4 gyroscope & accelerometer) and `InputDevice.getBatteryState()`.

1. **Build & Sideload `app-debug.apk`:**
   ```bash
   cd apps/mobile_app
   flutter pub get
   flutter build apk --debug --target-platform android-arm64

   # Verify USB Debugging connection and install APK
   adb devices
   adb install -r build/app/outputs/flutter-apk/app-debug.apk
   ```
2. **Pair Physical DualShock 4 or DualSense Controller:**
   - **DualSense (`054c:0ce6` / Edge `054c:0df2`):** Hold **Create + PS** for ~3 seconds until the lightbar flashes rapid double-blue, then pair **DualSense Wireless Controller** in Android Bluetooth Settings *(or connect directly via a USB-C OTG cable for `< 1 ms` local polling)*.
   - **DualShock 4 (`054c:09cc` / `054c:05c4`):** Hold **Share + PS** for ~3 seconds until the lightbar flashes rapid double-white, then pair **Wireless Controller** in Android Bluetooth Settings.
3. **Android Runtime Permissions & OS Power Checklist:**
   - Allow **Nearby Devices** (`BLUETOOTH_CONNECT` / `BLUETOOTH_SCAN`, declared with `neverForLocation` in `AndroidManifest.xml`—zero GPS/location tracking required).
   - Set `Settings -> Apps -> ps_bridge_app -> Battery -> Unrestricted` so OEM background limiters do not throttle high-rate input threads.
   - Keep the app visible on screen during active play (`WAKE_LOCK` keeps the display awake automatically on the **Active Gaming Session** HUD).

### 3.2 Physical iOS 14.5+ / iPadOS 14.5+ & macOS 13+ Deployment via Xcode (Zero CocoaPods)

The native Swift `GameController.framework` + `CoreHaptics` channel is integrated directly into the `Runner` targets with **zero CocoaPods dependency** (do **not** run `pod install`).

1. **Prepare Flutter Assets:**
   ```bash
   cd apps/mobile_app
   flutter pub get
   ```
2. **Sign & Deploy in Xcode:**
   - **For iPhone / iPad (`iOS 14.5+` required for DualSense):** Open `apps/mobile_app/ios/Runner.xcworkspace` (or `Runner.xcodeproj`) in Xcode.
   - **For macOS (`macOS 13+`):** Open `apps/mobile_app/macos/Runner.xcworkspace` in Xcode.
   - Select the **Runner** target -> **Signing & Capabilities** -> enable **Automatically manage signing**, choose your Apple **Team**, and set a unique **Bundle Identifier** (e.g., `com.yourname.psbridge`).
   - Verify pre-configured entitlements & `Info.plist` keys remain intact (`NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription`, `GCSupportsControllerUserInteraction`, `ExtendedGamepad`, and macOS `com.apple.security.network.client` + `com.apple.security.device.bluetooth`).
   - On physical iOS 16+ devices, enable **Developer Mode** (`Settings -> Privacy & Security -> Developer Mode`) and trust your developer certificate (`Settings -> General -> VPN & Device Management`), connect via cable, select your iPhone in the Xcode run destination bar, and press **Run (`⌘R`)** (or `flutter run -d <device-id> --release`).
3. **Pair Controller & Foreground Requirement:**
   - Put DualSense (`Create + PS`) or DualShock 4 (`Share + PS`) into pairing mode and pair under **iOS Settings -> Bluetooth**.
   - Keep `ps_bridge_app` **in the foreground** during active sessions—iOS suspends `GCController` input delivery whenever an app enters the background.

---

## 4. End-to-End Field Validation Checklist

Before starting a full gameplay session over the internet, complete all 5 hardware and safety checks below in order:

- [ ] **1. Hardware Input Fidelity & Polling Rate (`Hz`) Check (`/controller/test`)**
  - Open **Bluetooth Controller Connection** (`/controller/connect`) on User B's phone and confirm the exact model badge (`DualSense`, `DualSense Edge`, or `DualShock 4 v2`), battery percentage, and charging flag.
  - Open **Controller Testing** (`/controller/test`) and verify:
    - Measured input rate reads **`60–250 Hz`** while moving both sticks.
    - All **19 digital buttons** (D-Pad Up/Down/Left/Right, Cross, Circle, Square, Triangle, L1/R1, L2/R2 digital thresholds, L3/R3, Options, Share/Create, PS Home, Touchpad Click, and DualSense Mic Mute) illuminate individually with zero cross-talk.
    - `L2` and `R2` analog pressure bars sweep smoothly from `0` to `255`.
    - Placing **two fingers simultaneously** on the touchpad tracks independent `Finger 0` and `Finger 1` dots across the `1920×1080` (DualSense) / `1920×942` (DS4) canvas.
    - Tilting and rotating the controller updates all 6 Gyroscope (`±2000 dps`) and Accelerometer (`±8 G`) gauges, and tapping **Test Rumble** spins the controller motors.

- [ ] **2. Session Pairing & 6-Digit E2EE SAS Verification (`/session/create` & `/session/join`)**
  - In **Settings** (`/settings`), point both devices at your self-hosted Backend URL (`https://...`) and connect User A's **Create Session** screen to User A's LAN bridge (`ws://<bridge-lan-ip>:9455`).
  - Generate the **6-character Crockford Base32 Session Code** (or send an in-app **Friend Invite** from `/home`) and join from User B's device.
  - Confirm the **6-digit E2EE SAS code** displayed on User B's screen matches User A's lobby screen **and** the bridge daemon log (`"event":"e2ee_handshake_complete","sasCode":"XXXXXX"`), proving zero MITM tampering.

- [ ] **3. Live RTT, EWMA Latency, Jitter & Packet Loss Audit (`/diagnostics/network`)**
  - Open **Network Performance Dashboard** (`/diagnostics/network`) during active input streaming (`120 Hz` default, `~76.8 kbps` wire bitrate).
  - Verify **Ping RTT** (`< 50 ms` regional P2P, `< 80 ms` WAN/Relay), **EWMA Avg Latency**, **RFC 3550 Jitter** (`< 8 ms` on 5 GHz Wi-Fi / Ethernet), **Rolling 256-Packet Loss** (`< 1.0%`), and `0` anti-replay / schema validation rejections.
  - Tap **Export JSON Diagnostic Report** to verify structured telemetry capture.

- [ ] **4. P2P-to-Binary-WebSocket Relay Failover Verification**
  - Confirm primary session transport negotiates `P2P WebRTC UDP` when both peers have cone NAT / STUN connectivity (or TURN via `coturn`).
  - In **Settings** (`/settings`), switch transport policy to **Force Relay** (or move User B onto a Symmetric-NAT cellular hotspot blocking direct UDP) and verify seamless continuation over `Encrypted WS Relay` while `ps_bridge_relay_binary_frames_forwarded_total` increments on `GET /metrics`.

- [ ] **5. Physical `120 ms` Stuck-Button Prevention Watchdog Test *(Mandatory Safety Gate)***
  - Enter a safe test area on the PS4/PS5 (e.g., an open driving straightaway or character movement zone).
  - On User B's physical DualSense/DS4, **hold `R2` fully depressed (`255`) and push Left Stick full forward (`LY = -32767`)** so the console character/vehicle is actively moving.
  - While holding both inputs physically down, swipe down and toggle **Airplane Mode ON** on User B's smartphone (severing packets mid-hold).
  - **Pass Criteria:**
    1. Console movement/throttle stops **immediately (`<= 135 ms`)** with zero stuck buttons or drifting axes.
    2. `ps-bridge` stdout logs `{"level":"warn","event":"watchdog_neutral_tripped","reason":"INPUT_TIMEOUT","tripCount":1}` (or `"PEER_DISCONNECTED"` if socket teardown arrived first).
    3. If running `--driver virtual-gamepad`, `ps-bridge-companion` also independently logs `watchdog_resets=1` and zeros the virtual DualShock 4.
    4. Disable Airplane Mode on User B's phone and confirm automatic backoff reconnection restores live control cleanly without restarting the console or bridge daemon.
