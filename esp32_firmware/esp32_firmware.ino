/*
 * Bare ESP32 DevKit V1 Non-Blocking Onboard-LED Firmware (Contract v1)
 * Hardware: Bare ESP32 board only (no external servo, no external buzzer,
 *           zero third-party library dependencies).
 *
 * Serial Contract: 115200 baud, newline-terminated commands:
 *   "IDLE\n" -> LED OFF                                   (ACK:IDLE)
 *   "LOCK\n" -> LED SOLID ON                              (ACK:LOCK)
 *   "HIT\n"  -> LED clean 1x blink (150ms ON / 150ms OFF),
 *               then returns to IDLE (LED OFF)            (ACK:HIT)
 *
 * Watchdog: automatically returns to IDLE (LED OFF) and prints
 *           "IDLE_TIMEOUT" after 2000 ms without a valid command.
 */

#include <string.h>

// Easily configurable onboard Built-in LED pin (GPIO 2 on ESP32 DevKit V1).
#define LED_PIN 2
// Set to 0 if your board's onboard LED is active-LOW.
#define LED_ACTIVE_HIGH 1

constexpr unsigned long SERIAL_BAUD = 115200UL;
constexpr unsigned long WATCHDOG_TIMEOUT_MS = 2000UL;

constexpr unsigned long HIT_BLINK_ON_MS = 150UL;
constexpr unsigned long HIT_BLINK_OFF_MS = 150UL;
constexpr unsigned long HIT_TOTAL_MS = HIT_BLINK_ON_MS + HIT_BLINK_OFF_MS;

enum SystemState : uint8_t {
  STATE_IDLE = 0,
  STATE_LOCK = 1,
  STATE_HIT = 2
};

static SystemState currentState = STATE_IDLE;
static unsigned long lastValidCmdMs = 0UL;
static unsigned long stateEnterMs = 0UL;
static bool ledOn = false;

static char buf[32];
static size_t bufLen = 0U;
static bool bufOverflow = false;

static void setLed(bool on) {
  ledOn = on;
#if LED_ACTIVE_HIGH
  digitalWrite(LED_PIN, on ? HIGH : LOW);
#else
  digitalWrite(LED_PIN, on ? LOW : HIGH);
#endif
}

static void enterIdle() {
  currentState = STATE_IDLE;
  setLed(false);
}

static void enterLock(unsigned long now) {
  currentState = STATE_LOCK;
  stateEnterMs = now;
  setLed(true);
}

static void enterHit(unsigned long now) {
  currentState = STATE_HIT;
  stateEnterMs = now;
  setLed(true);
}

static void handleCommand(const char *cmd, unsigned long now) {
  if (strcmp(cmd, "LOCK") == 0) {
    lastValidCmdMs = now;
    if (currentState != STATE_LOCK) {
      enterLock(now);
    }
    Serial.println("ACK:LOCK");
  } else if (strcmp(cmd, "HIT") == 0) {
    lastValidCmdMs = now;
    enterHit(now);
    Serial.println("ACK:HIT");
  } else if (strcmp(cmd, "IDLE") == 0) {
    lastValidCmdMs = now;
    enterIdle();
    Serial.println("ACK:IDLE");
  }
}

static void pollSerial(unsigned long now) {
  while (Serial.available() > 0) {
    const char c = static_cast<char>(Serial.read());
    if (c == '\r') {
      continue;
    }
    if (c == '\n') {
      if (!bufOverflow && bufLen > 0U) {
        buf[bufLen] = '\0';
        handleCommand(buf, now);
      }
      bufLen = 0U;
      bufOverflow = false;
      continue;
    }
    if (bufLen < (sizeof(buf) - 1U)) {
      buf[bufLen++] = c;
    } else {
      bufOverflow = true;
    }
  }
}

static void updateState(unsigned long now) {
  if (currentState == STATE_HIT) {
    const unsigned long elapsed = now - stateEnterMs;
    if (elapsed >= HIT_TOTAL_MS) {
      enterIdle();
    } else if (elapsed >= HIT_BLINK_ON_MS && ledOn) {
      setLed(false);
    }
  }
}

void setup() {
  Serial.begin(SERIAL_BAUD);
  pinMode(LED_PIN, OUTPUT);
  enterIdle();
  lastValidCmdMs = millis();
  Serial.println("READY");
}

void loop() {
  const unsigned long now = millis();
  pollSerial(now);

  if (currentState != STATE_IDLE && (now - lastValidCmdMs) >= WATCHDOG_TIMEOUT_MS) {
    enterIdle();
    Serial.println("IDLE_TIMEOUT");
  }

  updateState(now);
}
