# Smart Glove App — Smart Hand Rehabilitation

Smart Glove App is the Android and web companion for an Arduino Nano rehabilitation glove. The glove reads five flex sensors and a grip sensor, drives five independent vibration motors, and displays its state on an SSD1306 OLED. The HC-05 or HC-06 module connects the glove through Bluetooth Classic.

The Flutter app provides a live hand view, guided calibration and haptic controls in English, Telugu and Hindi. The default Android build connects directly to the glove and saves timed exercise summaries on the phone. [Android setup](docs/SETUP_GUIDE.md#run-on-android)

Patient recording is available on the web and in Android builds with an API URL. Enter the patient’s details and a report mail address before connecting the glove. Recording starts after connection and the profile saves. Use the same patient ID to compare visits. **Export CSV** downloads saved readings, and **Send to mail** sends that CSV to the saved address when SMTP is configured. The API supports local MySQL and TiDB Cloud. [TiDB Cloud setup](docs/TIDB_CLOUD_GUIDE.md)

The live view shows a left hand with independent finger movement, a 4096 × 4096 skin material, refined geometry and studio lighting. Rendering follows the display resolution. [Mail setup and the existing database migration](docs/SETUP_GUIDE.md#export-a-patients-hand-readings)

## Start here

| Guide | What it covers |
|---|---|
| [Setup](docs/SETUP_GUIDE.md) | Set up MySQL, run Android or the web app, use a Jetson Nano, and review or export patient recordings |
| [TiDB Cloud](docs/TIDB_CLOUD_GUIDE.md) | Connect the API to the online database, move existing records and share access with the phone and website |
| [Hardware](docs/HARDWARE_GUIDE.md) | Pin map, sensor dividers, protected motor drivers and power supply |
| [Calibration](docs/CALIBRATION_GUIDE.md) | Open-hand and bent-hand captures, EEPROM recovery and sensor tuning |
| [Protocol](docs/PROTOCOL.md) | 3.0 sensor frames, commands, acknowledgements, haptic limits and legacy compatibility |
| [Data flow](docs/DATA_FLOW.md) | Firmware scheduling, Android and browser transports, recording and storage |
| [Bench and soak tests](docs/BENCH_TEST_GUIDE.md) | Acceptance tests for the assembled glove on Android and the web |

## Verification status

Validation covers Flutter tests, API tests against MySQL, and the Android and web builds. Chrome was exercised at desktop and phone widths. The Android emulator verified hand movement, reduced motion and signal loss, plus CSV saving with patient recording enabled. These checks used simulated glove data. [GitHub Validation](https://github.com/phanikumar122/Smart-Hand-Rehabilitation/actions/runs/48371537538)

Physical Bluetooth pairing, sensor response, motor behavior and Jetson Nano setup still need bench verification. Electrical reliability and clinical suitability require separate qualification. [Bench and soak tests](docs/BENCH_TEST_GUIDE.md)

CSV export and email delivery are available on demand. Scheduled weekly report generation is pending. The required report regex or an accepted sample and the demo document with expected extraction output are still needed for acceptance testing. [Current export format](docs/SETUP_GUIDE.md#export-a-patients-hand-readings)

Force-closing the app can leave a visit marked open in the database. Use **Disconnect Glove** and leave the app open while pending readings save. [Recording lifecycle](docs/DATA_FLOW.md#patient-capture-and-reanalysis)

Standard copyright restrictions apply.
