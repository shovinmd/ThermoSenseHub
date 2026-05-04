#include <Arduino.h>
#include <WiFi.h>
#include <WebServer.h>
#include <OneWire.h>
#include <DallasTemperature.h>
#include <U8g2lib.h>

// -------- WIFI STA --------
const char* ssid = "BabyHub";
const char* password = "12345678";

// -------- WIFI AP / QUICK CHECK --------
const char* ap_ssid = "BabyHub_Local";
const char* ap_pass = "12345678";

// -------- PINS --------
#define TEMP_PIN 5
#define TOUCH_PIN 18
#define BUZZER 4
#define RED_LED 27
#define WHITE_LED 14

// OLED on free pins to avoid LED pin conflicts
#define OLED_SCL 22
#define OLED_SDA 21

// Optional battery ADC input
#define BATTERY_ADC_PIN 34

// -------- SETTINGS --------
const float HIGH_TEMP_THRESHOLD_C = 37.5f;
const uint32_t SINGLE_TOUCH_DELAY_MS = 2000;
const uint32_t SINGLE_MEASURE_DURATION_MS = 15000;
const uint32_t CONTINUOUS_SAMPLE_MS = 1000;
const uint32_t TOUCH_DEBOUNCE_MS = 250;
const uint32_t MULTI_TAP_WINDOW_MS = 900;
const uint32_t HIGH_ALERT_REPEAT_MS = 5000;
const uint32_t HIGH_ALERT_BEEP_MS = 600;
const uint32_t SCREEN_INTERVAL_MS = 5000;
const uint32_t FACE_ANIM_MS = 180;
const uint32_t BATTERY_REFRESH_MS = 10000;

const float BATTERY_MIN_VOLTAGE = 3.20f;
const float BATTERY_MAX_VOLTAGE = 4.20f;
const float BATTERY_DIVIDER_RATIO = 2.0f;

void whiteLed(bool on);
void touchFeedback();
void modeToggleFeedback();

OneWire oneWire(TEMP_PIN);
DallasTemperature sensors(&oneWire);
WebServer server(80);
U8G2_SSD1306_128X64_NONAME_F_SW_I2C u8g2(U8G2_R0, OLED_SCL, OLED_SDA, U8X8_PIN_NONE);

enum ReadMode {
  MODE_IDLE,
  MODE_WAITING_SINGLE,
  MODE_SINGLE_READING,
  MODE_CONTINUOUS
};

enum ScreenMode {
  SCREEN_DEFAULT,
  SCREEN_REPORT
};

ReadMode currentMode = MODE_IDLE;
ScreenMode currentScreen = SCREEN_DEFAULT;

float temperatureC = 0.0f;
bool hasValidReading = false;
bool highTempAlert = false;

unsigned long singleTouchStartTime = 0;
unsigned long singleMeasureStartTime = 0;
unsigned long lastSampleTime = 0;
unsigned long lastBlinkTime = 0;
unsigned long lastTouchEventTime = 0;
unsigned long firstTouchTime = 0;
unsigned long lastHighAlertTime = 0;
unsigned long lastHighAlertBeat = 0;
unsigned long lastScreenChange = 0;
unsigned long lastFaceAnim = 0;
unsigned long lastBatteryRead = 0;

int touchCount = 0;
int singleSampleCount = 0;
int facePhase = 0;
int batteryPercent = 0;
float singleSampleSum = 0.0f;
bool whiteBlinkState = false;
bool touchLatched = false;
bool pendingSingleTap = false;
bool continuousTapHandled = false;

float toFahrenheit(float c) {
  return (c * 9.0f / 5.0f) + 32.0f;
}

const char* getTempStatusLabel(float c) {
  if (!hasValidReading) return "NO READ";
  if (c < 36.5f) return "LOW";
  if (c <= 37.4f) return "NORMAL";
  if (c < 38.0f) return "WATCH";
  return "HIGH";
}

String getModeText() {
  switch (currentMode) {
    case MODE_IDLE: return "idle";
    case MODE_WAITING_SINGLE: return "waiting_single";
    case MODE_SINGLE_READING: return "single_reading";
    case MODE_CONTINUOUS: return "continuous";
    default: return "unknown";
  }
}

String getStatusText() {
  if (!hasValidReading) return "no_reading";
  if (temperatureC < 36.5f) return "low_temperature";
  if (temperatureC < 38.0f) return highTempAlert ? "high_temperature" : "normal";
  return "high_temperature";
}

bool isValidTemperature(float t) {
  return !(t == DEVICE_DISCONNECTED_C || t == -127.0f || t == 85.0f || t < 20.0f || t > 50.0f);
}

void beepOnce(int freq, int durationMs) {
  tone(BUZZER, freq);
  delay(durationMs);
  noTone(BUZZER);
}

void touchFeedback() {
  whiteLed(true);
  beepOnce(1800, 90);
  delay(60);
  beepOnce(2200, 90);
  whiteLed(false);
}

void modeToggleFeedback() {
  for (int i = 0; i < 2; i++) {
    whiteLed(true);
    beepOnce(2200 + (i * 200), 70);
    whiteLed(false);
      delay(50);
  }
}

void whiteLed(bool on) {
  ledcWrite(WHITE_LED, on ? 170 : 0);
}

void redLed(bool on) {
  ledcWrite(RED_LED, on ? 255 : 0);
}

void runHighAlertBeat() {
  unsigned long now = millis();

  if (!highTempAlert) {
    return;
  }

  if (now - lastHighAlertBeat >= HIGH_ALERT_BEEP_MS) {
    lastHighAlertBeat = now;
    redLed(true);
    tone(BUZZER, 1800);
    delay(90);
    noTone(BUZZER);
  }
}

bool isTouchPressed() {
  return digitalRead(TOUCH_PIN) == HIGH;
}

bool isQuickCheckMode() {
  return WiFi.status() != WL_CONNECTED;
}

int readBatteryPercent() {
  const int samples = 8;
  uint32_t totalMilliVolts = 0;

  for (int i = 0; i < samples; i++) {
    totalMilliVolts += analogReadMilliVolts(BATTERY_ADC_PIN);
    delay(2);
  }

  float adcMilliVolts = totalMilliVolts / (float)samples;
  float batteryVoltage = (adcMilliVolts / 1000.0f) * BATTERY_DIVIDER_RATIO;

  // Li-ion batteries do not discharge linearly. This piecewise curve gives a
  // much more realistic percentage for a 3.7V nominal / 4.2V full cell.
  float percent;

  if (batteryVoltage >= 4.20f) {
    percent = 100.0f;
  } else if (batteryVoltage >= 4.00f) {
    percent = 80.0f + ((batteryVoltage - 4.00f) / 0.20f) * 20.0f;
  } else if (batteryVoltage >= 3.85f) {
    percent = 60.0f + ((batteryVoltage - 3.85f) / 0.15f) * 20.0f;
  } else if (batteryVoltage >= 3.75f) {
    percent = 40.0f + ((batteryVoltage - 3.75f) / 0.10f) * 20.0f;
  } else if (batteryVoltage >= 3.65f) {
    percent = 25.0f + ((batteryVoltage - 3.65f) / 0.10f) * 15.0f;
  } else if (batteryVoltage >= 3.50f) {
    percent = 15.0f + ((batteryVoltage - 3.50f) / 0.15f) * 10.0f;
  } else if (batteryVoltage >= 3.35f) {
    percent = 5.0f + ((batteryVoltage - 3.35f) / 0.15f) * 10.0f;
  } else if (batteryVoltage >= BATTERY_MIN_VOLTAGE) {
    percent = ((batteryVoltage - BATTERY_MIN_VOLTAGE) / (3.35f - BATTERY_MIN_VOLTAGE)) * 5.0f;
  } else {
    percent = 0.0f;
  }

  if (percent < 0.0f) percent = 0.0f;
  if (percent > 100.0f) percent = 100.0f;
  return (int)(percent + 0.5f);
}

void refreshBatteryIfNeeded(bool force = false) {
  unsigned long now = millis();
  if (force || now - lastBatteryRead >= BATTERY_REFRESH_MS) {
    lastBatteryRead = now;
    batteryPercent = readBatteryPercent();
  }
}

void drawCenteredText(const char* text, uint8_t y, const uint8_t* font) {
  u8g2.setFont(font);
  int16_t w = u8g2.getStrWidth(text);
  int16_t x = (128 - w) / 2;
  u8g2.drawStr(x, y, text);
}

void drawBatterySmallTopRight(int percent) {
  if (percent < 0) percent = 0;
  if (percent > 100) percent = 100;

  char batText[6];
  snprintf(batText, sizeof(batText), "%d%%", percent);

  u8g2.setFont(u8g2_font_4x6_tr);
  u8g2.drawStr(91, 10, batText);

  const int x = 110;
  const int y = 4;
  const int w = 12;
  const int h = 7;

  u8g2.drawFrame(x, y, w, h);
  u8g2.drawBox(x + w, y + 2, 2, 3);

  int fillW = map(percent, 0, 100, 0, w - 4);
  if (fillW > 0) {
    u8g2.drawBox(x + 2, y + 2, fillW, h - 4);
  }
}

void drawCuteMouth(int cx, int cy, bool happy) {
  if (happy) {
    u8g2.drawPixel(cx - 4, cy);
    u8g2.drawPixel(cx - 3, cy + 1);
    u8g2.drawPixel(cx - 2, cy + 1);
    u8g2.drawPixel(cx - 1, cy + 2);
    u8g2.drawPixel(cx, cy + 2);
    u8g2.drawPixel(cx + 1, cy + 2);
    u8g2.drawPixel(cx + 2, cy + 1);
    u8g2.drawPixel(cx + 3, cy + 1);
    u8g2.drawPixel(cx + 4, cy);
  } else {
    u8g2.drawPixel(cx - 4, cy + 1);
    u8g2.drawPixel(cx - 3, cy);
    u8g2.drawPixel(cx - 2, cy);
    u8g2.drawPixel(cx - 1, cy);
    u8g2.drawPixel(cx, cy);
    u8g2.drawPixel(cx + 1, cy);
    u8g2.drawPixel(cx + 2, cy);
    u8g2.drawPixel(cx + 3, cy);
    u8g2.drawPixel(cx + 4, cy + 1);
  }
}

void drawEyebrows(const char* status) {
  bool alertFace = (strcmp(status, "HIGH") == 0 || strcmp(status, "LOW") == 0);

  if (alertFace) {
    u8g2.drawLine(12, 15, 24, 12);
    u8g2.drawLine(46, 12, 58, 15);
  } else {
    u8g2.drawLine(14, 13, 24, 12);
    u8g2.drawLine(46, 12, 56, 13);
  }
}

void drawFace(bool blink, int pupilOffsetX, int pupilOffsetY) {
  const char* status = getTempStatusLabel(temperatureC);
  bool happyFace = hasValidReading && strcmp(status, "LOW") != 0 && strcmp(status, "HIGH") != 0;

  const int leftX = 10;
  const int rightX = 36;
  const int eyeY = 18;
  const int eyeW = 22;
  const int eyeH = 16;

  drawEyebrows(status);

  if (blink) {
    u8g2.drawLine(leftX + 2, eyeY + 8, leftX + eyeW - 2, eyeY + 8);
    u8g2.drawLine(rightX + 2, eyeY + 8, rightX + eyeW - 2, eyeY + 8);
  } else {
    u8g2.drawRBox(leftX, eyeY, eyeW, eyeH, 6);
    u8g2.drawRBox(rightX, eyeY, eyeW, eyeH, 6);

    u8g2.setDrawColor(0);
    u8g2.drawDisc(leftX + eyeW / 2 + pupilOffsetX, eyeY + eyeH / 2 + pupilOffsetY, 3);
    u8g2.drawDisc(rightX + eyeW / 2 + pupilOffsetX, eyeY + eyeH / 2 + pupilOffsetY, 3);

    u8g2.setDrawColor(1);
    u8g2.drawPixel(leftX + eyeW / 2 + pupilOffsetX - 1, eyeY + eyeH / 2 + pupilOffsetY - 1);
    u8g2.drawPixel(rightX + eyeW / 2 + pupilOffsetX - 1, eyeY + eyeH / 2 + pupilOffsetY - 1);
  }

  drawCuteMouth(34, 45, happyFace);
}

void drawTempPanel() {
  u8g2.drawLine(67, 8, 67, 56);

  if (hasValidReading) {
    u8g2.setFont(u8g2_font_6x10_tr);
    u8g2.drawStr(73, 19, "C");
    u8g2.setFont(u8g2_font_logisoso16_tr);
    u8g2.setCursor(82, 22);
    u8g2.print(temperatureC, 1);

    u8g2.setFont(u8g2_font_6x10_tr);
    u8g2.drawStr(73, 40, "F");
    u8g2.setFont(u8g2_font_logisoso16_tr);
    u8g2.setCursor(82, 43);
    u8g2.print(toFahrenheit(temperatureC), 1);

    u8g2.setFont(u8g2_font_5x7_tr);
    u8g2.drawStr(76, 58, getTempStatusLabel(temperatureC));
  } else {
    u8g2.setFont(u8g2_font_6x10_tr);
    u8g2.drawStr(75, 20, "C");
    u8g2.drawStr(75, 41, "F");
    u8g2.setFont(u8g2_font_7x13B_tr);
    u8g2.drawStr(84, 20, "--");
    u8g2.drawStr(84, 41, "--");
    u8g2.setFont(u8g2_font_5x7_tr);
    u8g2.drawStr(72, 58, "NO READ");
  }
}

void drawMainFaceScreen(bool blink, int pupilOffsetX, int pupilOffsetY) {
  u8g2.clearBuffer();
  u8g2.drawRFrame(2, 2, 124, 60, 8);
  drawFace(blink, pupilOffsetX, pupilOffsetY);
  drawTempPanel();
  u8g2.sendBuffer();
}

void formatUptime(char* buffer, size_t len) {
  unsigned long totalSeconds = millis() / 1000UL;
  unsigned long hours = totalSeconds / 3600UL;
  unsigned long minutes = (totalSeconds % 3600UL) / 60UL;
  unsigned long seconds = totalSeconds % 60UL;
  snprintf(buffer, len, "%02lu:%02lu:%02lu", hours, minutes, seconds);
}

void drawReportScreen() {
  char uptimeText[16];
  formatUptime(uptimeText, sizeof(uptimeText));

  u8g2.clearBuffer();
  u8g2.drawRFrame(2, 2, 124, 60, 8);
  drawBatterySmallTopRight(batteryPercent);

  u8g2.setFont(u8g2_font_6x10_tr);
  u8g2.drawStr(8, 12, "Thermo Report");

  u8g2.setFont(u8g2_font_5x7_tr);
  u8g2.drawStr(8, 24, "Current:");
  u8g2.setCursor(50, 24);
  if (hasValidReading) {
    u8g2.print(temperatureC, 1);
    u8g2.print("C");
    u8g2.setCursor(50, 34);
    u8g2.print(toFahrenheit(temperatureC), 1);
    u8g2.print("F");
  } else {
    u8g2.print("--C");
    u8g2.setCursor(50, 34);
    u8g2.print("--F");
  }

  u8g2.drawStr(8, 46, "Status:");
  u8g2.drawStr(48, 46, getTempStatusLabel(temperatureC));

  u8g2.drawStr(8, 58, "Uptime:");
  u8g2.drawStr(48, 58, uptimeText);

  u8g2.sendBuffer();
}

void bootScreen() {
  u8g2.clearBuffer();
  u8g2.drawRFrame(2, 2, 124, 60, 8);
  drawCenteredText("ThermoSenseHub", 24, u8g2_font_ncenB08_tr);
  drawCenteredText("Booting...", 42, u8g2_font_6x10_tr);
  u8g2.sendBuffer();
  delay(1400);

  for (int i = 0; i <= 96; i += 16) {
    u8g2.clearBuffer();
    u8g2.drawRFrame(2, 2, 124, 60, 8);
    drawCenteredText("ThermoSenseHub", 22, u8g2_font_ncenB08_tr);
    drawCenteredText("Booting...", 38, u8g2_font_6x10_tr);
    u8g2.drawFrame(16, 46, 96, 8);
    u8g2.drawBox(18, 48, i, 4);
    u8g2.sendBuffer();
    delay(120);
  }
}

void updateScreenMode() {
  unsigned long now = millis();
  if (now - lastScreenChange >= SCREEN_INTERVAL_MS) {
    lastScreenChange = now;
    currentScreen = (currentScreen == SCREEN_DEFAULT) ? SCREEN_REPORT : SCREEN_DEFAULT;
  }
}

void updateFaceAnimation() {
  unsigned long now = millis();
  if (now - lastFaceAnim < FACE_ANIM_MS) {
    return;
  }
  lastFaceAnim = now;

  facePhase++;
  if (facePhase > 16) {
    facePhase = 0;
  }
}

void updateDisplay(bool force = false) {
  static ScreenMode lastDrawnScreen = SCREEN_REPORT;
  static int lastDrawnPhase = -1;
  static bool lastHasReading = false;
  static float lastTemp = -999.0f;
  static int lastBattery = -1;

  updateScreenMode();
  updateFaceAnimation();

  if (!force && currentScreen == SCREEN_DEFAULT && lastDrawnScreen == SCREEN_DEFAULT && lastDrawnPhase == facePhase &&
      lastHasReading == hasValidReading && fabs(lastTemp - temperatureC) < 0.05f) {
    return;
  }

  if (!force && currentScreen == SCREEN_REPORT && lastDrawnScreen == SCREEN_REPORT &&
      lastHasReading == hasValidReading && fabs(lastTemp - temperatureC) < 0.05f && lastBattery == batteryPercent) {
    return;
  }

  if (currentScreen == SCREEN_REPORT) {
    drawReportScreen();
  } else {
    bool blink = false;
    int pupilX = 0;
    int pupilY = 0;

    if (facePhase < 5) {
      pupilX = 0;
    } else if (facePhase < 8) {
      pupilX = -2;
    } else if (facePhase == 8) {
      pupilX = -2;
      blink = true;
    } else if (facePhase < 12) {
      pupilX = 2;
    } else if (facePhase == 12) {
      pupilX = 2;
      blink = true;
    } else {
      pupilY = (facePhase % 2 == 0) ? -1 : 1;
    }

    drawMainFaceScreen(blink, pupilX, pupilY);
  }

  lastDrawnScreen = currentScreen;
  lastDrawnPhase = facePhase;
  lastHasReading = hasValidReading;
  lastTemp = temperatureC;
  lastBattery = batteryPercent;
}

void alertHighTemperature() {
  for (int i = 0; i < 6; i++) {
    redLed(true);
    tone(BUZZER, 1800);
    delay(120);
    noTone(BUZZER);
    redLed(false);
    delay(120);
    server.handleClient();
    updateDisplay(true);
  }
  redLed(true);
}

void setTemperatureState(float t) {
  bool wasHigh = highTempAlert;

  temperatureC = t;
  hasValidReading = true;
  highTempAlert = (temperatureC > HIGH_TEMP_THRESHOLD_C);

  if (highTempAlert) {
    if (!wasHigh) {
      alertHighTemperature();
      lastHighAlertTime = millis();
      lastHighAlertBeat = millis();
    } else {
      redLed(true);
    }
  } else {
    redLed(false);
  }

  updateDisplay(true);
}

void readOneTemperatureSample() {
  sensors.requestTemperatures();
  float t = sensors.getTempCByIndex(0);

  if (isValidTemperature(t)) {
    setTemperatureState(t);
    Serial.print("Temp C: ");
    Serial.println(t, 2);
  } else {
    Serial.println("Invalid temperature sample");
  }
}

void startSingleReading() {
  currentMode = MODE_SINGLE_READING;
  singleMeasureStartTime = millis();
  lastSampleTime = 0;
  lastBlinkTime = 0;
  whiteBlinkState = false;
  singleSampleCount = 0;
  singleSampleSum = 0.0f;
  hasValidReading = false;
  highTempAlert = false;
  redLed(false);
  updateDisplay(true);
}

void finishSingleReading() {
  whiteLed(false);

  if (singleSampleCount > 0) {
    float avgTemp = singleSampleSum / singleSampleCount;
    setTemperatureState(avgTemp);
    beepOnce(1000, 200);
  } else {
    hasValidReading = false;
    highTempAlert = false;
    redLed(false);
    beepOnce(700, 150);
    delay(120);
    beepOnce(700, 150);
    updateDisplay(true);
  }

  currentMode = MODE_IDLE;
}

void startContinuousMode() {
  currentMode = MODE_CONTINUOUS;
  hasValidReading = false;
  highTempAlert = false;
  redLed(false);
  whiteLed(false);
  lastSampleTime = 0;
  lastBlinkTime = millis();
  lastHighAlertTime = 0;
  modeToggleFeedback();
  updateDisplay(true);
}

void stopContinuousMode() {
  currentMode = MODE_IDLE;
  whiteLed(false);
  redLed(false);
  highTempAlert = false;
  modeToggleFeedback();
  updateDisplay(true);
}

void handleTouchInput() {
  bool pressed = isTouchPressed();
  unsigned long now = millis();

  if (pressed && !touchLatched && (now - lastTouchEventTime > TOUCH_DEBOUNCE_MS)) {
    touchLatched = true;
    lastTouchEventTime = now;

    if (touchCount == 0 || (now - firstTouchTime > MULTI_TAP_WINDOW_MS)) {
      touchCount = 1;
      firstTouchTime = now;
    } else {
      touchCount++;
    }

    touchFeedback();

    if (touchCount >= 2 && !continuousTapHandled) {
      continuousTapHandled = true;
      touchCount = 0;
      firstTouchTime = 0;
      pendingSingleTap = false;

      if (currentMode == MODE_CONTINUOUS) {
        stopContinuousMode();
      } else {
        startContinuousMode();
      }
      return;
    }

    if (currentMode != MODE_CONTINUOUS) {
      pendingSingleTap = true;
    }
  }

  if (!pressed) {
    touchLatched = false;
  }

  if (touchCount > 0 && (now - firstTouchTime > MULTI_TAP_WINDOW_MS)) {
    if (pendingSingleTap && touchCount == 1 && currentMode != MODE_CONTINUOUS) {
      currentMode = MODE_WAITING_SINGLE;
      singleTouchStartTime = now;
      updateDisplay(true);
    }

    touchCount = 0;
    firstTouchTime = 0;
    pendingSingleTap = false;
    continuousTapHandled = false;
  }

  if (!pressed && continuousTapHandled && (now - lastTouchEventTime > TOUCH_DEBOUNCE_MS)) {
    continuousTapHandled = false;
  }
}

void runSingleReading() {
  unsigned long now = millis();

  if (now - lastBlinkTime >= 350) {
    lastBlinkTime = now;
    whiteBlinkState = !whiteBlinkState;
    whiteLed(whiteBlinkState);

    if (whiteBlinkState) {
      tone(BUZZER, 1200);
      delay(60);
      noTone(BUZZER);
    }
    updateDisplay(true);
  }

  if (now - lastSampleTime >= 1000) {
    lastSampleTime = now;
    sensors.requestTemperatures();
    float t = sensors.getTempCByIndex(0);

    if (isValidTemperature(t)) {
      singleSampleSum += t;
      singleSampleCount++;
      temperatureC = t;
      hasValidReading = true;

      Serial.print("Single sample ");
      Serial.print(singleSampleCount);
      Serial.print(": ");
      Serial.println(t, 2);
      updateDisplay(true);
    } else {
      Serial.println("Invalid single sample skipped");
    }
  }

  if (now - singleMeasureStartTime >= SINGLE_MEASURE_DURATION_MS) {
    finishSingleReading();
  }
}

void runContinuousReading() {
  unsigned long now = millis();

  if (now - lastBlinkTime >= 1000) {
    lastBlinkTime = now;
    whiteBlinkState = !whiteBlinkState;
    whiteLed(whiteBlinkState);
  }

  if (now - lastSampleTime >= CONTINUOUS_SAMPLE_MS) {
    lastSampleTime = now;
    readOneTemperatureSample();
  }

  if (highTempAlert && (now - lastHighAlertTime >= HIGH_ALERT_REPEAT_MS)) {
    alertHighTemperature();
    lastHighAlertTime = now;
  }

  runHighAlertBeat();
}

void handleApiStatus() {
  String json = "{";
  json += "\"temperature_c\":" + String(temperatureC, 2) + ",";
  json += "\"temperature_f\":" + String(toFahrenheit(temperatureC), 2) + ",";
  json += "\"has_valid_reading\":" + String(hasValidReading ? "true" : "false") + ",";
  json += "\"high_temp\":" + String(highTempAlert ? "true" : "false") + ",";
  json += "\"status\":\"" + getStatusText() + "\",";
  json += "\"mode\":\"" + getModeText() + "\",";
  json += "\"wifi_connected\":" + String(WiFi.status() == WL_CONNECTED ? "true" : "false") + ",";
  json += "\"quick_check_mode\":" + String(isQuickCheckMode() ? "true" : "false") + ",";
  json += "\"battery_percent\":" + String(batteryPercent) + ",";
  json += "\"sta_ip\":\"" + WiFi.localIP().toString() + "\",";
  json += "\"ap_ip\":\"" + WiFi.softAPIP().toString() + "\"";
  json += "}";

  server.send(200, "application/json", json);
}

void handleApiTemp() {
  String json = "{";
  json += "\"celsius\":" + String(temperatureC, 2) + ",";
  json += "\"fahrenheit\":" + String(toFahrenheit(temperatureC), 2) + ",";
  json += "\"battery_percent\":" + String(batteryPercent);
  json += "}";

  server.send(200, "application/json", json);
}

void handleRoot() {
  String html = "<!DOCTYPE html><html><head>";
  html += "<meta http-equiv='refresh' content='2'/>";
  html += "<meta name='viewport' content='width=device-width, initial-scale=1.0'/>";
  html += "<title>ThermoSenseHub</title>";
  html += "<style>";
  html += "body{margin:0;font-family:Arial,sans-serif;background:linear-gradient(135deg,#fff8fb,#ffe6ee);color:#4a2b36;display:flex;justify-content:center;align-items:center;min-height:100vh;padding:18px;}";
  html += ".card{width:100%;max-width:440px;background:#fffdfd;border-radius:22px;padding:26px 20px;text-align:center;box-shadow:0 14px 40px rgba(201,84,126,0.16);border:1px solid #ffd7e3;}";
  html += "h1{margin:0 0 12px;font-size:30px;color:#a13d67;}";
  html += ".temp-main{font-size:44px;font-weight:bold;margin:10px 0 6px;}";
  html += ".temp-sub{font-size:22px;font-weight:600;margin-bottom:12px;color:#7b4b5d;}";
  html += ".ok{color:#218c5a;font-size:18px;font-weight:bold;}";
  html += ".warn{color:#d7263d;font-size:18px;font-weight:bold;}";
  html += ".measuring{color:#b06a00;font-size:18px;font-weight:bold;}";
  html += ".info{margin-top:16px;padding:14px;border-radius:16px;background:#fff1f6;color:#6e4d58;font-size:14px;line-height:1.6;}";
  html += ".foot{margin-top:16px;font-size:13px;color:#8f6f79;line-height:1.6;}";
  html += "</style>";
  html += "</head><body><div class='card'>";

  html += "<h1>ThermoSenseHub</h1>";

  if (currentMode == MODE_WAITING_SINGLE) {
    html += "<div class='temp-main'>Ready...</div>";
    html += "<div class='temp-sub'>Starting in 2 seconds</div>";
    html += "<div class='measuring'>Single reading mode</div>";
  } else if (currentMode == MODE_SINGLE_READING) {
    html += "<div class='temp-main'>Reading...</div>";
    html += "<div class='temp-sub'>15 second measurement</div>";
    html += "<div class='measuring'>Please keep sensor in place</div>";
  } else if (hasValidReading) {
    html += "<div class='temp-main'>" + String(toFahrenheit(temperatureC), 1) + " &deg;F</div>";
    html += "<div class='temp-sub'>" + String(temperatureC, 1) + " &deg;C</div>";
    if (highTempAlert) {
      html += "<div class='warn'>High Temperature Detected</div>";
    } else if (temperatureC < 36.5f) {
      html += "<div class='warn'>Temperature Low</div>";
    } else if (currentMode == MODE_CONTINUOUS) {
      html += "<div class='ok'>Continuous Monitoring Active</div>";
    } else {
      html += "<div class='ok'>Temperature Normal</div>";
    }
  } else {
    html += "<div class='temp-main'>--.- &deg;F</div>";
    html += "<div class='temp-sub'>--.- &deg;C</div>";
    html += "<div class='measuring'>1 touch: delayed read | 2 fast taps: continuous on/off</div>";
  }

  html += "<div class='info'>";
  html += "Status: " + getStatusText();
  html += "<br>Battery: " + String(batteryPercent) + "%";
  html += "<br>Normal range: 36.5-37.4 &deg;C";
  html += "<br>High: &ge; 38.0 &deg;C | Low: &lt; 36.5 &deg;C";
  html += "</div>";

  html += "<div class='info'>";
  if (WiFi.status() == WL_CONNECTED) {
    html += "WiFi Connected<br>STA IP: " + WiFi.localIP().toString();
  } else {
    html += "Quick Check Mode Active<br>Connect to hotspot: " + String(ap_ssid);
  }
  html += "<br>Local AP IP: " + WiFi.softAPIP().toString();
  html += "</div>";

  html += "</div></body></html>";

  server.send(200, "text/html", html);
}

void setup() {
  Serial.begin(115200);

  pinMode(TOUCH_PIN, INPUT);
  pinMode(BUZZER, OUTPUT);
  pinMode(BATTERY_ADC_PIN, INPUT);
  analogSetPinAttenuation(BATTERY_ADC_PIN, ADC_11db);

  ledcAttach(RED_LED, 5000, 8);
  ledcAttach(WHITE_LED, 5000, 8);

  redLed(false);
  whiteLed(false);

  u8g2.begin();
  bootScreen();

  refreshBatteryIfNeeded(true);
  sensors.begin();

  WiFi.mode(WIFI_AP_STA);
  WiFi.softAP(ap_ssid, ap_pass);
  WiFi.begin(ssid, password);

  Serial.print("Connecting to WiFi");
  int timeout = 0;
  while (WiFi.status() != WL_CONNECTED && timeout < 10) {
    delay(500);
    Serial.print(".");
    timeout++;
  }

  Serial.println();
  Serial.println("--- NETWORK INFO ---");

  if (WiFi.status() == WL_CONNECTED) {
    Serial.print("STA IP: ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println("STA WiFi not connected. Quick Check hotspot remains active.");
  }

  Serial.print("AP IP: ");
  Serial.println(WiFi.softAPIP());

  server.on("/", handleRoot);
  server.on("/api/status", handleApiStatus);
  server.on("/api/temp", handleApiTemp);
  server.begin();

  currentScreen = SCREEN_DEFAULT;
  lastScreenChange = millis();
  lastFaceAnim = 0;
  updateDisplay(true);

  Serial.println("Web server started");
  Serial.println("API endpoints:");
  Serial.println("/api/status");
  Serial.println("/api/temp");
}

void loop() {
  server.handleClient();
  handleTouchInput();
  refreshBatteryIfNeeded();

  unsigned long now = millis();

  if (currentMode == MODE_WAITING_SINGLE && (now - singleTouchStartTime >= SINGLE_TOUCH_DELAY_MS)) {
    startSingleReading();
  }

  if (currentMode == MODE_SINGLE_READING) {
    runSingleReading();
  } else if (currentMode == MODE_CONTINUOUS) {
    runContinuousReading();
  }

  runHighAlertBeat();

  updateDisplay();
}
