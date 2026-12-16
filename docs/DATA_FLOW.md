# Data flow and runtime state

## Firmware boundary

`smart_glove.ino` owns actual ADC, GPIO, SoftwareSerial, Wire, EEPROM and USB diagnostic operations. `glove_core.h` owns bounded framing, complete command validation, filtering, signed movement mapping, calibration, automatic/manual requests, effective outputs, timers and record encoding. It has no Arduino dependency or heap allocation and is executed directly in host tests. `text_oled.h` streams text to the SSD1306 in 16-column slices, retaining only one 22-byte text row and a cached display snapshot.

```text
Six-channel ADC acquisition
    -> independently initialized integer EMA
    -> one SensorFrame: raw, filtered, movement, grip ADC, grip delta
        -> automatic haptic requests -> mode/safety arbitration -> GPIO writer
        -> CSV serialization / Bluetooth and USB diagnostics
        -> snapshot used by all eight OLED text rows
```

Acquisition is the only ADC reader. The Bluetooth, OLED and haptic functions all consume the cached frame. The slower display refresh can show a snapshot from an earlier acquisition than the latest transmitted frame.

## Scheduling and backpressure

| Work | Schedule |
|---|---|
| Sample/filter/map/haptics | Every 20 ms nominal. Advance the schedule past any missed periods |
| Bluetooth commands | Every loop, at most 16 buffered bytes per receive pass |
| Haptic safety/GPIO | Check motor time and lease before and after scheduled work. Apply GPIO changes after commands and samples |
| Sensor telemetry | Every 100 ms nominal, skipped when control traffic or saving occupies TX |
| OLED snapshot | Every 250 ms nominal, transfer one slice during idle windows |
| EEPROM | At most one update per 5 ms pass, only when hardware ready |
| USB diagnostics | Every 10 s on the hardware UART at 115200 baud |

The scheduler counts skipped acquisitions and resumes on the nominal schedule. It uses elapsed-time checks with unsigned subtraction to handle timer rollover. The USB record `DIAG,MISSED,count,OLED,0|1` reports skipped sample periods and OLED availability. A value of `0` means display work is disabled.

Three fixed 64-byte outgoing slots bound response memory. Excess responses are dropped on overflow, and the firmware emits a LINK error when a slot becomes available. Motor timeout events are coalesced by finger outside the FIFO and emitted with the latest output mask.

The OLED uses AVR Wire's 2500 µs timeout. A failed initialization or transfer disables display updates while sensor acquisition and control continue. The OLED RX indicator tracks recently received serial bytes.

## Memory and persistence

Firmware uses fixed arrays and fixed-width arithmetic. Protocol formats, long responses and OLED glyphs and initialization data are stored in AVR flash. USB debug strings use `F()`.

Calibration saves use a two-slot EEPROM journal. For the record layout and recovery rules, see [calibration persistence](CALIBRATION_GUIDE.md#persistence).

## App connection and protocol lifecycle

`GloveConnection` gives both clients the same byte-stream and write interface.

| Client | Transport and lifecycle |
|---|---|
| Android | The app starts at the connection screen and uses `flutter_classic_bluetooth`. With **Auto Reconnect** enabled, the provider retries a dropped link up to three times, two seconds apart. |
| Web | The dashboard opens immediately. Web Serial reads and writes through the browser-selected RFCOMM port. Each connection starts with a user gesture. |

`GloveDataProvider` assembles lines from incoming chunks and routes sensor rows and control responses separately. It sends `STATUS` on connection and polls once per second while the command slot is idle. A pending command is confirmed by an ACK that matches its request ID and expected fields. The haptic panel shows requested and firmware-reported outputs separately and announces safety messages through accessible live regions.

An unavailable initial `STATUS` leaves the live view and assigned patient capture available. The timed exercise and upgraded haptic controls depend on confirmed firmware state. [Retries, write deadlines and legacy operation](PROTOCOL.md)

## Patient capture and reanalysis

Patient intake collects the details and report email before the transport connects. The prepared profile stays in memory until connection. With patient recording enabled, connection then saves the profile and creates the recording in one database transaction. Returning patients use the same case-sensitive ID and the saved profile revision. A failed save reopens intake with the prepared details. The provider handles firmware replies during intake and starts accepting patient readings after the transaction succeeds. A partial line that began before assignment is dropped. [Enable patient recording on Android](SETUP_GUIDE.md#enable-patient-recording-on-android)

Every upload includes the assigned patient ID and recording ID. The app uploads batches of up to 100 validated readings with consecutive sample numbers. The API checks that the recording belongs to that patient and treats an identical retry as already saved. The queue stays in memory and retries while the app is open. It holds up to 10,000 pending readings across recordings. Reaching that limit ends the current Bluetooth connection and leaves the buffered readings queued for retry.

When the app detects link loss or a manual disconnect, it stops capture and releases the patient assignment. The API closes the recording after processing its remaining batches. When snapshots are configured, a closed recording with readings gets a [SQL snapshot](SETUP_GUIDE.md#sql-files). Forcing the app to close can lose readings still in memory and leave the database recording marked open. This happened in the Chrome test. The rows already committed to the database remained available.

MySQL and TiDB use the same schema for visits, recordings and patient relationships. [Database schema](../database/schema.sql)

| Table | What it stores |
|---|---|
| `patients`, `patient_profiles` | Patient ID, report email, contact and location details, care contacts, previous doctor name and profile revision |
| `patient_recordings`, `recording_intakes` | Visit ownership, start and end times, next sample number and intake information used to recognize retries |
| `glove_readings` | Capture time, five normalized finger values, filtered grip ADC and the calibration flag for each sample |
| `exercise_sessions` | Summaries of timed exercises during the visit |

Reanalysis uses SQL to recompute grip statistics and elapsed sample time from the saved frames. Finger and movement averages use frames marked calibrated by the app. The comparison uses the prior completed recording with readings for the same ID and skips visits still marked open. Visits are ordered by start time, with the recording number breaking ties. This keeps the order consistent across TiDB nodes.

## Live data and timed exercises

- A valid sensor frame is fresh for 1.5 seconds. The watchdog checks freshness every 500 ms. Only valid sensor frames refresh the live readings or contribute to exercise metrics.
- Recent readings are exposed as a read-only view of up to 3,000 readings from the last five minutes. Disconnect clears the live signal, recent readings and partial frame buffer.
- With 3.0 firmware, starting a timed exercise requires a fresh sample received after the app confirms valid calibration in `IDLE`. Wait for any previous exercise save to finish before starting another. Stale telemetry, a calibration state that prevents exercise, or disconnect ends the timed exercise at its last accepted reading. Start a new exercise after recovery. The visit continues capturing any valid frames while the glove remains connected and assigned to that patient.
- The provider keeps the exercise timer across navigation. Only readings accepted during the exercise contribute. Maximum grip is the highest filtered ADC reading. Average movement is the integer mean across all five fingers and all accepted readings. The app discards an exercise with zero readings.

The live hand animates each finger toward its own latest value. Grip changes leave the drawing still, and selecting a finger changes which reading is displayed in the detail panel. When reduced motion is enabled, the drawing updates directly to the new pose. When the signal expires, it returns to the no-signal display.

By default, Android skips patient intake and `StorageService` saves timed exercise summaries in SharedPreferences on the phone. **Progress → Sessions** shows this history. With patient recording enabled, new exercise summaries are stored in the API's database under the visit and **Settings → Earlier local sessions** shows summaries from local storage. Each summary contains the exercise ID, start time, duration in whole seconds, maximum grip, average movement and reading count.

## Automated coverage

Host firmware tests exercise the real core and sketch with doubles for electrical and runtime boundaries. AddressSanitizer and UndefinedBehaviorSanitizer cover the exercised memory and arithmetic paths. Tests include malformed traffic, timer rollover, GPIO mapping, OLED failure and interrupted EEPROM saves.

Flutter tests cover interleaved frames, request matching, command timeouts, calibration and freshness gates, patient capture, hand rendering and large-text layouts. The MySQL integration test exercises separate patient IDs, retried writes, reanalysis and the manual CSV. [Development checks](SETUP_GUIDE.md#development-checks)
