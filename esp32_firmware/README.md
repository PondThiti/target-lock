# Bare ESP32 Firmware (`esp32_firmware.ino`)

Non-blocking `millis()` state-machine firmware for a **bare ESP32 DevKit V1** (onboard Built-in LED only, zero external components, zero third-party Arduino libraries) receiving newline-terminated serial commands (`LOCK\n`, `HIT\n`, `IDLE\n`) at **115200 baud** from `bridge/main.py`.

## Hardware Configuration (Bare ESP32 Only)

| Component | ESP32 Pin | Config Macro | Notes |
| --- | --- | --- | --- |
| Onboard Built-in LED | `GPIO 2` | `#define LED_PIN 2` | Easily configurable at top of `esp32_firmware.ino` (`#define LED_ACTIVE_HIGH 1` for DevKit V1) |
| USB Data & Power | USB Micro / USB-C | Host PC USB | Serial `115200` baud + board power; no external wiring required |

## LED State Contract (`millis()` Non-Blocking)

| Command (`115200`, `\n`) | Serial Reply | Onboard LED (`GPIO 2`) Behavior |
| --- | --- | --- |
| *(Boot / Reset)* | `READY` | **OFF** (`STATE_IDLE`) |
| `IDLE\n` | `ACK:IDLE` | **OFF** immediately |
| `LOCK\n` | `ACK:LOCK` | **SOLID ON** (refreshes watchdog on 1.0 s HUD keepalive without flicker) |
| `HIT\n` | `ACK:HIT` | **Clean 1x blink** (`150 ms` ON -> `150 ms` OFF), then returns to `IDLE` (OFF) or next received command |
| *(2000 ms silence while active)* | `IDLE_TIMEOUT` | Automatically returns to **OFF** (`STATE_IDLE`) |

## Required Board Core (Zero External Libraries)

- **Board package only**: `esp32` by Espressif Systems (select **DOIT ESP32 DEVKIT V1** / `esp32:esp32:esp32`).
- **No external libraries required** (standard `string.h` only).

## Build & Upload

### Option A: Arduino IDE
1. Install **esp32** board support via **Tools -> Board -> Boards Manager**.
2. Open `esp32_firmware/esp32_firmware.ino`.
3. Select **Board**: `DOIT ESP32 DEVKIT V1` (or `ESP32 Dev Module`) and your ESP32 **Port** (e.g. `COM3` or `/dev/ttyUSB0`).
4. Click **Upload**.

### Option B: `arduino-cli`
```powershell
arduino-cli core install esp32:esp32
arduino-cli compile --fqbn esp32:esp32:esp32 esp32_firmware
arduino-cli upload -p COM3 --fqbn esp32:esp32:esp32 esp32_firmware
```
*(Replace `COM3` with your actual ESP32 COM port.)*

## Manual Verification (115200 Serial Monitor)

1. Open **Serial Monitor** at **115200 baud** with line ending set to **Newline (`\n`)** or **Both NL & CR (`\r\n`)**.
2. Press the ESP32 **EN/RST** button and confirm:
   - Serial prints `READY`.
   - Onboard LED (`GPIO 2`) is **OFF**.
3. Send `LOCK`:
   - Serial prints `ACK:LOCK`.
   - Onboard LED turns **SOLID ON**.
4. Wait **> 2 seconds** without sending any command:
   - Serial prints `IDLE_TIMEOUT` and the LED automatically turns **OFF**.
5. Send `HIT`:
   - Serial prints `ACK:HIT`.
   - Onboard LED blinks cleanly **1 time** (`150 ms` ON / `150 ms` OFF), then stays **OFF**.
6. Send `LOCK`, then immediately send `IDLE`:
   - Serial prints `ACK:LOCK`, then `ACK:IDLE`, and the LED turns **OFF** immediately.
7. Send an unknown line (e.g. `PING`) or blank line:
   - Ignored cleanly with no crash and does not reset the watchdog.
8. **Close Serial Monitor** before launching `bridge/main.py --serial-port COM3` so Windows releases the COM port.
