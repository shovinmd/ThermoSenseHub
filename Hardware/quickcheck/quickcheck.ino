#include <Arduino.h>
#include <OneWire.h>
#include <DallasTemperature.h>

// Final pins
#define TEMP_PIN 5
#define TOUCH_PIN 18
#define BUZZER 4
#define RED_LED 27
#define WHITE_LED 14

OneWire oneWire(TEMP_PIN);
DallasTemperature sensors(&oneWire);

bool touchLatched = false;

void beepOnce(int freq, int durationMs) {
  tone(BUZZER, freq);
  delay(durationMs);
  noTone(BUZZER);
}

void setup() {
  Serial.begin(115200);
  delay(1000);

  pinMode(TOUCH_PIN, INPUT);
  pinMode(BUZZER, OUTPUT);
  pinMode(RED_LED, OUTPUT);
  pinMode(WHITE_LED, OUTPUT);

  digitalWrite(RED_LED, LOW);
  digitalWrite(WHITE_LED, LOW);

  sensors.begin();

  Serial.println();
  Serial.println("=== ThermoSenseHub Hardware Test ===");

  // LED test
  Serial.println("Testing WHITE LED...");
  digitalWrite(WHITE_LED, HIGH);
  delay(700);
  digitalWrite(WHITE_LED, LOW);

  Serial.println("Testing RED LED...");
  digitalWrite(RED_LED, HIGH);
  delay(700);
  digitalWrite(RED_LED, LOW);

  // buzzer test
  Serial.println("Testing BUZZER...");
  beepOnce(1200, 200);
  delay(150);
  beepOnce(1800, 200);

  // temperature sensor test
  Serial.println("Testing DS18B20...");
  sensors.requestTemperatures();
  float tempC = sensors.getTempCByIndex(0);

  if (tempC == DEVICE_DISCONNECTED_C || tempC == -127.0 || tempC == 85.0) {
    Serial.println("DS18B20 NOT detected or invalid reading");
  } else {
    Serial.print("DS18B20 OK: ");
    Serial.print(tempC);
    Serial.println(" C");
  }

  Serial.println("Touch sensor test started");
  Serial.println("Touch sensor to hear a beep and turn on white LED");
}

void loop() {
  int touchState = digitalRead(TOUCH_PIN);

  // touch sensor live test
  if (touchState == HIGH && !touchLatched) {
    touchLatched = true;
    Serial.println("Touch detected");
    digitalWrite(WHITE_LED, HIGH);
    beepOnce(2000, 120);
  }

  if (touchState == LOW && touchLatched) {
    touchLatched = false;
    digitalWrite(WHITE_LED, LOW);
  }

  // periodic temp print
  static unsigned long lastTempRead = 0;
  if (millis() - lastTempRead >= 2000) {
    lastTempRead = millis();

    sensors.requestTemperatures();
    float tempC = sensors.getTempCByIndex(0);

    Serial.print("Temp: ");
    if (tempC == DEVICE_DISCONNECTED_C || tempC == -127.0 || tempC == 85.0) {
      Serial.println("INVALID");
      digitalWrite(RED_LED, HIGH);
      delay(100);
      digitalWrite(RED_LED, LOW);
    } else {
      Serial.print(tempC);
      Serial.println(" C");
    }
  }
}
