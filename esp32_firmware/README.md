# ESP32 Firmware (`esp32_firmware.ino`)

Non-blocking `millis()` state-machine firmware for **ESP32 DevKit V1** receiving newline-terminated serial commands (`LOCK\n`, `HIT\n`, `IDLE\n`) at **115200 baud** from `bridge/main.py`.

## Wiring Table (ESP32 DevKit V1)

| Component | Component Pin | ESP32 DevKit V1 Pin / Power | Notes |
| --- | --- | --- | --- |
| Status LED (or onboard LED) | Anode (+) | `GPIO 2` (`PIN_LED`) via 220–330 Ω resistor | Built-in DevKit V1 LED is also wired to `GPIO 2` |
| Status LED | Cathode (-) | `GND` | Common ground |
| Servo (SG90 / MG996R) | Signal (Orange/Yellow) | `GPIO 18` (`PIN_SERVO`) | 50 Hz PWM via `ESP32Servo` |
| Servo | VCC (Red) | **External 5V PSU (+)** | **See Servo Power Note below** |
| Servo | GND (Brown/Black) | **External 5V GND + ESP32 `GND`** | Must share common ground |
| Passive Piezo Buzzer | Signal (+) | `GPIO 19` (`PIN_BUZZER`) | Driven with non-blocking `tone()` / `noTone()` (for an active DC buzzer, swap `tone()` to `digitalWrite(PIN_BUZZER, HIGH)`) |
| Passive Piezo Buzzer | GND (-) | `GND` | Common ground |
| ESP32 DevKit V1 | USB Micro / USB-C | Host PC USB | Serial data (115200 baud) + ESP32 logic power |

> **IMPORTANT — SERVO POWER NOTE (Prevent Brownout Resets)**
> - Power the servo **VCC** from a dedicated **external 5V supply rated >= 1A–2A** (2A+ recommended for MG996R or stalled loads).
> - Connect the external 5V supply **GND** directly to the ESP32 **GND** (shared common ground is mandatory for clean PWM signaling).
> - Place a **100 µF – 470 µF electrolytic decoupling capacitor** (>= 10V rating, observe polarity) across the external 5V and GND rails close to the servo to absorb current spikes.
> - **Do NOT power the servo from the ESP32 3.3V pin or an unstable USB rail** — servo inrush current causes voltage drops and triggers ESP32 brownout detector resets (`Brownout detector was triggered`).

## Required Board Core & Library

1. **Board package**: `esp32` by Espressif Systems (select **DOIT ESP32 DEVKIT V1** / `esp32:esp32:esp32`).
2. **Library**: **`ESP32Servo`** by Kevin Harrington / John K. Bennett.

## Build & Upload

### Option A: Arduino IDE
1. Install **esp32** board support via **Tools -> Board -> Boards Manager**.
2. Install **`ESP32Servo`** via **Tools -> Manage Libraries**.
3. Open `esp32_firmware/esp32_firmware.ino`.
4. Select **Board**: `DOIT ESP32 DEVKIT V1` and the ESP32 **Port** (e.g. `COM3` or `/dev/ttyUSB0`).
5. Click **Upload**.

### Option B: `arduino-cli`
```bash
arduino-cli core install esp32:esp32
arduino-cli lib install "ESP32Servo"
arduino-cli compile --fqbn esp32:esp32:esp32 esp32_firmware
arduino-cli upload -p COM3 --fqbn esp32:esp32:esp32 esp32_firmware
```
*(Replace `COM3` with your actual ESP32 serial port.)*

## Manual Verification (115200 Serial Monitor)

1. Open **Serial Monitor** at **115200 baud** with line ending set to **Newline (`\n`)** or **Both NL & CR (`\r\n`)**.
2. Press the ESP32 **EN/RST** button and confirm:
   - Serial prints `READY`.
   - LED (`GPIO2`) is OFF, servo (`GPIO18`) centers at **90°**, buzzer (`GPIO19`) is silent.
3. Send `LOCK`:
   - Serial prints `ACK:LOCK`.
   - LED blinks continuously, servo moves to **45°**, buzzer plays a brief (~80 ms) ready chirp.
4. Send `HIT`:
   - Serial prints `ACK:HIT`.
   - LED pulses rapidly then stays solid, buzzer plays a 2-pulse hit burst, servo sweeps to **135°** for **350 ms** and returns to **90°**.
5. Send `IDLE`:
   - Serial prints `ACK:IDLE`.
   - LED turns OFF, servo returns to **90°**, buzzer stops immediately.
6. Test **2-second watchdog timeout**:
   - Send `LOCK`, then stop sending any commands for > 2 seconds.
   - After **2000 ms**, serial prints `IDLE_TIMEOUT` and the board automatically returns to `IDLE` (LED OFF, servo **90°**, buzzer OFF).
7. Send an unknown line (e.g. `PING`) or blank line:
   - Ignored cleanly with no crash and does not reset the watchdog.
