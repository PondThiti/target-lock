/*
 * ESP32 DevKit V1 Non-Blocking Actuator Firmware
 * Contract: Serial 115200 baud, newline-terminated commands:
 *   "LOCK\n" -> LED blink, servo 45 deg, brief soft ready chirp
 *   "HIT\n"  -> LED rapid pulse -> solid, buzzer hit burst, servo 135 deg for 350ms then 90 deg
 *   "IDLE\n" -> LED off, servo 90 deg, buzzer off
 * Watchdog: automatically returns to IDLE after 2000 ms without valid commands.
 */

#include <ESP32Servo.h>
#include <string.h>

constexpr int PIN_LED = 2;
constexpr int PIN_SERVO = 18;
constexpr int PIN_BUZZER = 19;

constexpr unsigned long SERIAL_BAUD = 115200UL;
constexpr unsigned long WATCHDOG_TIMEOUT_MS = 2000UL;

constexpr int SERVO_IDLE_ANGLE = 90;
constexpr int SERVO_LOCK_ANGLE = 45;
constexpr int SERVO_HIT_ANGLE = 135;

constexpr unsigned long LOCK_BLINK_INTERVAL_MS = 180UL;
constexpr unsigned long LOCK_CHIRP_DURATION_MS = 80UL;
constexpr uint16_t BUZZER_LOCK_FREQ_HZ = 1100U;

constexpr unsigned long HIT_SERVO_SWEEP_MS = 350UL;
constexpr unsigned long HIT_LED_PULSE_MS = 60UL;
constexpr unsigned long HIT_BURST_1_END_MS = 100UL;
constexpr unsigned long HIT_BURST_2_START_MS = 160UL;
constexpr unsigned long HIT_BURST_2_END_MS = 260UL;
constexpr uint16_t BUZZER_HIT_FREQ_1_HZ = 2000U;
constexpr uint16_t BUZZER_HIT_FREQ_2_HZ = 2400U;

enum SystemState : uint8_t {
  STATE_IDLE = 0,
  STATE_LOCK = 1,
  STATE_HIT = 2
};

static Servo turretServo;
static SystemState currentState = STATE_IDLE;

static unsigned long lastValidCmdMs = 0UL;
static unsigned long stateEnterMs = 0UL;
static unsigned long lastLedToggleMs = 0UL;

static bool ledOn = false;
static bool lockChirpActive = false;
static bool hitServoReturned = true;
static uint8_t hitBuzzerPhase = 3U;

static char buf[32];
static size_t bufLen = 0U;
static bool bufOverflow = false;

static void buzzerOn(uint16_t freqHz) {
  tone(PIN_BUZZER, freqHz);
}

static void buzzerOff() {
  noTone(PIN_BUZZER);
  digitalWrite(PIN_BUZZER, LOW);
}

static void setLed(bool on) {
  ledOn = on;
  digitalWrite(PIN_LED, on ? HIGH : LOW);
}

static void enterIdle() {
  currentState = STATE_IDLE;
  lockChirpActive = false;
  hitServoReturned = true;
  hitBuzzerPhase = 3U;
  setLed(false);
  buzzerOff();
  turretServo.write(SERVO_IDLE_ANGLE);
}

static void enterLock(unsigned long now) {
  currentState = STATE_LOCK;
  stateEnterMs = now;
  lastLedToggleMs = now;
  lockChirpActive = true;
  hitServoReturned = true;
  hitBuzzerPhase = 3U;
  setLed(true);
  turretServo.write(SERVO_LOCK_ANGLE);
  buzzerOn(BUZZER_LOCK_FREQ_HZ);
}

static void enterHit(unsigned long now) {
  currentState = STATE_HIT;
  stateEnterMs = now;
  lastLedToggleMs = now;
  lockChirpActive = false;
  hitServoReturned = false;
  hitBuzzerPhase = 0U;
  setLed(true);
  turretServo.write(SERVO_HIT_ANGLE);
  buzzerOn(BUZZER_HIT_FREQ_1_HZ);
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
  if (currentState == STATE_LOCK) {
    if (lockChirpActive && (now - stateEnterMs) >= LOCK_CHIRP_DURATION_MS) {
      buzzerOff();
      lockChirpActive = false;
    }
    if ((now - lastLedToggleMs) >= LOCK_BLINK_INTERVAL_MS) {
      lastLedToggleMs = now;
      setLed(!ledOn);
    }
  } else if (currentState == STATE_HIT) {
    const unsigned long elapsed = now - stateEnterMs;

    if (!hitServoReturned && elapsed >= HIT_SERVO_SWEEP_MS) {
      turretServo.write(SERVO_IDLE_ANGLE);
      hitServoReturned = true;
    }

    if (elapsed < HIT_SERVO_SWEEP_MS) {
      if ((now - lastLedToggleMs) >= HIT_LED_PULSE_MS) {
        lastLedToggleMs = now;
        setLed(!ledOn);
      }
    } else if (!ledOn) {
      setLed(true);
    }

    if (hitBuzzerPhase == 0U && elapsed >= HIT_BURST_1_END_MS) {
      buzzerOff();
      hitBuzzerPhase = 1U;
    } else if (hitBuzzerPhase == 1U && elapsed >= HIT_BURST_2_START_MS) {
      buzzerOn(BUZZER_HIT_FREQ_2_HZ);
      hitBuzzerPhase = 2U;
    } else if (hitBuzzerPhase == 2U && elapsed >= HIT_BURST_2_END_MS) {
      buzzerOff();
      hitBuzzerPhase = 3U;
    }
  }
}

void setup() {
  Serial.begin(SERIAL_BAUD);
  pinMode(PIN_LED, OUTPUT);
  pinMode(PIN_BUZZER, OUTPUT);
  digitalWrite(PIN_LED, LOW);
  digitalWrite(PIN_BUZZER, LOW);

  // Use LEDC timer 1 to avoid colliding with timer 0 used by tone() on arduino-esp32 v2.x
  ESP32PWM::allocateTimer(1);
  turretServo.setPeriodHertz(50);
  turretServo.attach(PIN_SERVO, 500, 2400);

  lastValidCmdMs = millis();
  enterIdle();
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
