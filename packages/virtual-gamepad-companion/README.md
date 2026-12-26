# PS Bridge Virtual Gamepad Companion

Cross-platform Python 3 daemon (`ps-bridge-gamepad-companion`) that receives the
fixed **48-byte little-endian binary UDP IPC frames** emitted by
[`VirtualGamepadDriver.ts`](../ps-bridge/src/drivers/VirtualGamepadDriver.ts) and
drives a virtual **DualShock 4** controller on Windows or Linux (with an in-memory
loopback recorder backend for macOS and CI).

The core daemon and test suite use the **Python standard library only** — zero
install required to run or test on Python 3.10+.

## Wire Protocol (48 bytes, Little-Endian)

Default bind address: `127.0.0.1:51920` (UDP).

| Byte Offset | Type | Field | Notes |
| --- | --- | --- | --- |
| `0..1` | `uint16` | `magic` | `0x4756` (`"VG"` on wire: `56 47`) |
| `2` | `uint8` | `version` | `0x01` |
| `3` | `uint8` | `flags` | bit 0 = `neutralSafeState`, bit 1 = `touch0Active`, bit 2 = `touch1Active` |
| `4..7` | `uint32` | `sequenceNumber` | Monotonic frame sequence counter |
| `8..11` | `uint32` | `buttons` | 23 active PlayStation bits (`0x007FFFFF`); bits 23..31 reserved |
| `12..13` | `int16` | `leftStickX` | Canonical `[-32767, +32767]` (`-32768` forbidden in strict mode) |
| `14..15` | `int16` | `leftStickY` | Canonical `[-32767, +32767]` |
| `16..17` | `int16` | `rightStickX` | Canonical `[-32767, +32767]` |
| `18..19` | `int16` | `rightStickY` | Canonical `[-32767, +32767]` |
| `20` | `uint8` | `l2Trigger` | `0..255` |
| `21` | `uint8` | `r2Trigger` | `0..255` |
| `22..23` | `uint16` | `touch0X` | `0..1919` |
| `24..25` | `uint16` | `touch0Y` | `0..1079` (DualSense) / `0..941` (DS4) |
| `26..27` | `uint16` | `touch1X` | `0..1919` |
| `28..29` | `uint16` | `touch1Y` | `0..1079` (DualSense) / `0..941` (DS4) |
| `30..31` | `int16` | `gyroX` | Raw gyroscope X |
| `32..33` | `int16` | `gyroY` | Raw gyroscope Y |
| `34..35` | `int16` | `gyroZ` | Raw gyroscope Z |
| `36..37` | `int16` | `accelX` | Raw accelerometer X |
| `38..39` | `int16` | `accelY` | Raw accelerometer Y (`1G ≈ 4096`) |
| `40..41` | `int16` | `accelZ` | Raw accelerometer Z |
| `42` | `uint8` | `controllerType` | `0x01` DS4 v1, `0x02` DS4 v2, `0x03` DualSense, `0x04` Edge, `0x0F` Test |
| `43` | `uint8` | `touch0Id` | 7-bit tracking ID (`0..127`) |
| `44` | `uint8` | `touch1Id` | 7-bit tracking ID (`0..127`) |
| `45..47` | `uint8[3]` | `reserved` | Must be `0x00 0x00 0x00` |

## Dead-Man Safety Watchdog

An independent daemon thread monitors packet arrivals using `time.monotonic()`.
If no valid non-neutral frame arrives within `--watchdog-ms` (default **`120 ms`**),
the companion immediately calls `backend.apply_neutral()` to release every button,
center both sticks, and zero both triggers. Explicit neutral frames disarm the
watchdog until active input resumes, and `SIGINT` / `SIGTERM` always emits a final
neutral reset before closing the virtual controller.

## Platform Setup

### Windows (`ViGEmBus` + Official PS Remote Play)

1. Install **ViGEmBus v1.22+** (Nefarius virtual gamepad bus driver) and reboot if prompted.
2. Install the companion with the Windows extra:
   ```powershell
   pip install "./packages/virtual-gamepad-companion[windows]"
   ```
3. Start the companion daemon:
   ```powershell
   ps-bridge-companion --backend windows-vigem --host 127.0.0.1 --port 51920
   ```
4. Launch **Sony PS Remote Play** on Windows and connect to your PS4/PS5. PS Remote Play
   detects the virtual DualShock 4 created by `vgamepad.VDS4Gamepad`.
5. Run `ps-bridge` configured with `--driver virtual-gamepad` pointing at `127.0.0.1:51920`.

### Linux (`/dev/uinput` + `evdev`)

1. Load the kernel `uinput` module and grant your user access via a udev rule:
   ```bash
   sudo modprobe uinput
   echo 'KERNEL=="uinput", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"' | \
     sudo tee /etc/udev/rules.d/99-uinput.rules
   sudo usermod -aG input "$USER"
   sudo udevadm control --reload-rules && sudo udevadm trigger
   ```
   Log out and back in so the `input` group membership takes effect.
2. Install the companion with the Linux extra:
   ```bash
   pip install "./packages/virtual-gamepad-companion[linux]"
   ```
3. Start the companion daemon (advertises Sony DualShock 4 v2 VID:PID `054c:09cc`):
   ```bash
   ps-bridge-companion --backend linux-uinput --host 127.0.0.1 --port 51920
   ```

> **Note:** Sony Remote Play clients may check USB/HID descriptors and platform
> requirements. On Linux, pair with `chiaki-ng` or another local client reading
> standard DualShock 4 `evdev` devices.

### macOS & CI (`loopback` backend)

Run directly with zero installs:

```bash
cd packages/virtual-gamepad-companion
python3 -m companion --backend loopback --host 127.0.0.1 --port 51920 --verbose --status-interval 2
```

## CLI Options

```text
--host HOST             UDP bind address (default: 127.0.0.1)
--port PORT             UDP bind port (default: 51920)
--backend BACKEND       auto | windows-vigem | linux-uinput | loopback (default: auto)
--watchdog-ms MS        Dead-man neutral reset timeout in ms (default: 120)
--status-interval SEC   Periodic stats log interval in seconds (0 disables)
--ack                   Reply with an 8-byte binary ACK ("VA" + status + 0 + seq)
--no-strict             Relax reserved-field and -32768 stick checks on decode
-v, --verbose           Enable debug logging and per-frame telemetry output
```

## Running Tests

```bash
cd packages/virtual-gamepad-companion
python3 -m unittest discover -s tests -v
```
