# Smart Glove App setup guide

Use this guide to run the Android or web app, upload the Arduino firmware and set up MySQL patient recording.

## Install the development tools

- Install Git and Flutter 3.50.1 with Dart 3.14.0, the versions used by the Validation workflow. Add `flutter/bin` to your `PATH`.
- For Android, install Android Studio, Android SDK Platform Tools and JDK 17. Add the Android platform-tools directory to your `PATH`. Use a physical phone running Android API 24 or newer.
- For the web connection, use desktop Chrome 117 or later, or desktop Edge with Web Serial support.
- For the web app and optional Android patient recording, install Node.js 22.9 or later on the API host. Use MySQL 8.0.16 or later for local storage. [TiDB Cloud setup](TIDB_CLOUD_GUIDE.md)
- For the firmware, install Arduino IDE or Arduino CLI. Use a Classic Nano with an ATmega328P and exposed A6/A7 inputs.

Check Flutter and, for Android builds, accept the SDK licenses.

```bash
flutter doctor -v
flutter doctor --android-licenses
```

## Prepare the project

```bash
git clone https://github.com/phanikumar122/Smart-Hand-Rehabilitation.git
cd Smart-Hand-Rehabilitation
flutter pub get --enforce-lockfile
```

Run the commands below from the repository root.

## Set up MySQL

Use this section for the web app or when enabling patient recording on Android. For Bluetooth testing with the default Android build, continue to the [Android steps](#run-on-android).

For a shared online database and private HTTPS access from both clients, follow the [TiDB Cloud guide](TIDB_CLOUD_GUIDE.md).

Start MySQL and open the MySQL client as an administrator from the repository root. Apply the schema and create the API user. Replace the example password with your own.

```sql
SOURCE database/schema.sql;
CREATE USER 'smart_glove_app'@'127.0.0.1' IDENTIFIED BY 'YOUR_DATABASE_PASSWORD';
GRANT SELECT, INSERT, UPDATE ON smart_glove.* TO 'smart_glove_app'@'127.0.0.1';
```

On an existing installation, rerun `SOURCE database/schema.sql;` with the administrator account before restarting the API. This adds the intake tables to the database alongside existing recordings.

Copy `server/.env.example` to `server/.env`. Set `MYSQL_PASSWORD` and confirm `MYSQL_HOST`, `MYSQL_PORT`, `MYSQL_USER` and `MYSQL_DATABASE` match the database and account you created. For a TLS connection, set `MYSQL_TLS_CA` to the absolute path of the CA certificate. Git ignores the local configuration file.

```bash
npm --prefix server ci
npm --prefix server start
```

The API listens on loopback. With the default port, open [the health endpoint](http://127.0.0.1:8420/api/health) and confirm that it returns `{"ok":true}`. The API uses the MySQL credentials from the server configuration.

If you already initialized a separate Windows MySQL instance in `database/.local/data`, set `MYSQL_PORT=3307` in `server/.env` and start that instance in a separate terminal.

```powershell
$gloveDataDir = (Resolve-Path 'database/.local/data').Path
mysqld --no-defaults "--datadir=$gloveDataDir" --port=3307 --bind-address=127.0.0.1 --mysqlx=OFF --console
```

## Run on Android

The default Android app uses Bluetooth and local storage. After connecting the glove, open **Live** for sensor readings or **Session** for a timed exercise. Find saved summaries under **Progress → Sessions**.

1. On the phone, open **Settings → About phone** and tap **Build number** seven times.
2. In **Developer options**, turn on **USB debugging**.
3. Connect a USB data cable. Select **File transfer** if prompted, then unlock the phone and accept the debugging request.
4. List devices and start the app. Replace `ABC123` with the phone’s device ID.

```bash
flutter devices
flutter run -d ABC123
```

During `flutter run`, enter `r` to hot reload, `R` to restart, or `q` to quit.

### Build and install a debug APK

```bash
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

To install manually, copy `build/app/outputs/flutter-apk/app-debug.apk` to the phone’s Downloads folder, open it in Files, allow installation from that source if prompted, then open **Smart Glove App**.

### Enable patient recording on Android

Start MySQL and the API on your workstation. Forward the API port over USB and compile the app with `SMART_GLOVE_API_URL` set. Keep USB connected during patient recording when using this setup. [MySQL setup](#set-up-mysql)

```bash
adb -s ABC123 reverse tcp:8420 tcp:8420
flutter run -d ABC123 --dart-define=SMART_GLOVE_API_URL=http://127.0.0.1:8420
```

To build a patient-recording APK, pass the same `--dart-define` to `flutter build apk --debug`.

## Run in a browser

Build the web app. The running API serves `build/web` at `http://127.0.0.1:8420/`.

```bash
flutter build web --no-web-resources-cdn
```

For Flutter hot reload, start the app at the development origin in `server/.env` and point it to the same running API.

```bash
flutter run -d chrome --web-hostname localhost --web-port 8421 --dart-define=SMART_GLOVE_API_URL=http://127.0.0.1:8420
```

Web Serial requires HTTPS or a loopback address for development. [Chrome’s Web Serial documentation](https://developer.chrome.com/blog/serial-over-bluetooth)

## Use a Jetson Nano

Use builds of Node.js and Arduino CLI that support the Jetson’s Linux image and CPU architecture. Check the architecture with `uname -m` and the tools with `node --version` and `arduino-cli version`.

### Serve the web app from the Jetson

1. Clone the project on the Jetson. Build the web bundle on a machine with the [development tools](#install-the-development-tools), using the same project revision. Copy the resulting `build/web` directory to the same location in the Jetson checkout.
2. Configure MySQL, install the server dependencies and start the API. Then confirm the health endpoint on the Jetson. [MySQL setup](#set-up-mysql)
3. Open `http://127.0.0.1:8420/` in a browser on the Jetson. For a headless Jetson, run the SSH command below on the workstation and open that same loopback URL there. The glove pairs with the computer running the browser. Check that its browser and Bluetooth adapter support the serial picker. [Desktop browser pairing](#desktop-browser)

```bash
ssh -N -L 8420:127.0.0.1:8420 jetson-user@jetson-host
```

### Upload the Arduino sketch from the Jetson

Connect the Arduino Nano to the Jetson over USB with motor power disabled. Install the AVR core and compile for the correct bootloader using the [firmware upload instructions](#upload-the-glove-firmware). Run `arduino-cli board list` and use the reported port. The example below assumes the standard bootloader and a Nano listed at `/dev/ttyUSB0`.

```bash
arduino-cli upload --fqbn arduino:avr:nano:cpu=atmega328 --port /dev/ttyUSB0 arduino/smart_glove
```

If Linux denies access to the port, check which group owns that device and grant your login access through the serial-port group for your Linux image. Sign out and back in before retrying the upload.

## Upload the glove firmware

Open the complete `arduino/smart_glove` sketch folder. It contains `smart_glove.ino`, `glove_core.h` and `text_oled.h`. Use Arduino AVR core **1.8.6**. The sketch uses the core’s EEPROM, SoftwareSerial and Wire libraries. Follow the wiring and first power-on checks in the [hardware guide](HARDWARE_GUIDE.md).

In Arduino IDE, choose **Arduino Nano**, select the processor option that matches the installed bootloader, and choose the actual board port. Disable motor power for the first upload and electrical check.

With Arduino CLI, compile for the standard ATmega328P bootloader. Replace `COM5` in the upload command with the port listed for your Nano.

```powershell
arduino-cli core update-index
arduino-cli core install arduino:avr@1.8.6
arduino-cli board list
arduino-cli compile --fqbn arduino:avr:nano:cpu=atmega328 --warnings all arduino/smart_glove
arduino-cli upload --fqbn arduino:avr:nano:cpu=atmega328 --port COM5 arduino/smart_glove
```

For a board with the old bootloader, select **ATmega328P (Old Bootloader)** in Arduino IDE or use `arduino:avr:nano:cpu=atmega328old` in both CLI commands. If you upload from WSL, attach the USB device to WSL and use the serial device reported there. Windows Arduino IDE or CLI can use the Windows COM port directly.

## Pair and connect the glove

Power on the glove and release any active connection from the other client before switching between Android and the browser. Pair the HC-05 or HC-06 in the operating system’s Bluetooth settings. If asked for a PIN, enter the module’s configured PIN. Common factory defaults are `1234` and `0000`.

### Android

Open **Smart Glove App** and grant Bluetooth or Nearby devices permission. Select the paired device, or use **Scan** or **Refresh paired devices**, then tap **Connect**. Scanning on Android 11 and earlier can require Location permission and Location services.

### Desktop browser

Open **Today** or the connection section in **Settings**. Select **Patient intake**, enter the details and a report mail address, and select **Continue to glove**. Then click **Choose a glove**, select the paired module in Chrome or Edge’s serial picker, and click **Connect**. The separate click opens the browser picker with the required user gesture. You can edit the patient details before choosing a glove.

#### No compatible devices found on Windows

1. Close the browser’s picker. In **Settings → Bluetooth & devices → Add device → Bluetooth**, look for the powered HC-05, HC-06, or the name configured on your module.
2. If it stays missing on Windows 11, go to **Bluetooth & devices → Devices → Bluetooth devices discovery**, select **Advanced**, and search again.
3. Once Windows lists the glove as paired, reopen **Choose a glove**. If the picker remains empty, check whether the module exposes the standard Bluetooth Classic Serial Port Profile (`0x1101`). The app filters the picker to that profile.

### Assign the patient and start recording

This workflow applies to the web app and [Android builds with patient recording enabled](#enable-patient-recording-on-android).

1. Before connecting, enter the patient ID, full name, phone number, mail address, area, city and state. The mail address can belong to the patient or doctor and receives reports when **Send to mail** is selected. Add the helping family member’s name and phone, the physiotherapist’s name and phone, and the name of the previous supervising doctor when available. An ID can use 1–64 ASCII letters, digits, periods, underscores and hyphens. Changing the ID clears the details on the form. Use the exact ID and capitalization on repeat visits. Select **Load saved details** to review or update that patient’s profile. Older profiles require a mail address to continue.
2. Select **Continue to glove** and connect. The database saves the profile in `patient_profiles` and opens the recording in the same transaction. If saving fails, the intake screen keeps the entered details for correction or retry. Complete first-use calibration to include movement averages in reanalysis. [First-use calibration](CALIBRATION_GUIDE.md#first-use)
3. Use **Disconnect Glove** in Settings to finish. Capture also stops when the app detects link loss. Keep the app open while it saves buffered readings and closes the visit. To change patients, reconnect and complete intake for the next ID. [What happens if the app closes unexpectedly](DATA_FLOW.md#patient-capture-and-reanalysis)

For older firmware, the conditions for **Use legacy firmware** are in the [protocol guide](PROTOCOL.md#timing-limitations-and-legacy-use).

### Reanalyze a patient

Open **Progress → Patient history**, or use **Patient history** on the Android connection screen. When a patient is connected, the list opens for that ID. When disconnected, enter the ID and select **Load recordings**. Select **Reanalyze** on a recording to recompute its results and compare it with the patient’s previous completed recording. Reconnecting under the same ID starts a separate recording.

The **Session** tab can time an exercise within a patient recording. Starting or stopping that timer leaves the automatic patient capture running until disconnect. Previously saved local exercise summaries are available under **Settings → Earlier local sessions**.

### Export a patient’s hand readings

In **Patient history**, load the patient ID and select **Export CSV**. The app saves `patient-<patient-id>-hand-readings.csv`. It contains all readings committed for that ID when the export starts, ordered by recording and sample sequence. The browser downloads the CSV. On Android, choose where to save it.

The adjacent **Send to mail** button sends the same CSV as an attachment to the mail address saved during intake. The app shows the recipient when the mail server accepts the message. It shows an error if SMTP is unavailable or the saved address is missing. Email sends only when the button is pressed.

For an existing MySQL or TiDB database, apply `database/migrations/20261216_patient_mail.sql` once before starting the updated API. New databases use the updated `database/schema.sql`. The new nullable column preserves existing profiles. Enter an address during their next intake.

Configure `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASSWORD` and `SMTP_FROM` in the API environment, following `server/.env.example`. Use the SMTP provider’s credentials or an app password where required. Port 587 uses STARTTLS. Port 465 uses TLS from connection start. Restart the API after changing these settings. Credentials stay on the server. Android requires the existing API-enabled build for CSV and email reporting.

The current file uses this column order. Timestamps use UTC with milliseconds. The recording end time is blank while a recording is open. The `calibrated` column is `1` for readings marked calibrated and `0` otherwise. Names and contact details stay in MySQL.

```csv
patient_id,recording_id,recording_started_at_utc,recording_ended_at_utc,sample_sequence,captured_at_utc,thumb,index,middle,ring,pinky,grip_adc,calibrated
```

See [verification status](../README.md#verification-status) for weekly reporting and its format requirements.

### SQL files

`database/schema.sql` initializes the tables. With local MySQL, the API writes a restorable snapshot at `database/exports/<recording-id>.sql` when a recording with readings finishes. It contains the patient ID, recording and captured glove rows. These files are ignored by Git. [TiDB Cloud snapshots and backups](TIDB_CLOUD_GUIDE.md#backups-and-exports)

Apply a snapshot to a newly initialized database with the MySQL client and its `SOURCE` command. A full backup includes patient profiles and timed exercise summaries. For that backup, create the destination directory and run `mysqldump` for the project database with `--single-transaction --no-tablespaces --result-file=database/exports/smart_glove.sql`.

## Development checks

```bash
dart format --output=none --set-exit-if-changed lib test
dart analyze --fatal-infos lib test
flutter test --no-pub
```

Run `npm --prefix server ci` followed by `npm --prefix server test`. To include the MySQL integration test, apply a copy of `database/schema.sql` with both schema references changed to `smart_glove_test`. Set `MYSQL_DATABASE=smart_glove_test` and configure the test account, password, host and port in `server/.env.test`. The suite skips the MySQL integration test when the test database name or credentials are missing.

For host firmware tests, install Python 3 and a GNU-compatible C++ compiler.

```bash
python3 arduino/tests/run_tests.py
```

On Windows with Python and g++ installed in the Ubuntu WSL distribution, run from the repository root.

```powershell
wsl -d Ubuntu -- python3 arduino/tests/run_tests.py
```

On pushes and pull requests, the Validation workflow runs these checks, verifies generated localizations, builds the debug APK and web site, compiles both Nano bootloader variants, and checks firmware UART acknowledgements in an AVR simulator. For physical acceptance, use the [bench and soak procedure](BENCH_TEST_GUIDE.md).

## Prepare an Android release

1. Choose a permanent application ID and set the version in `pubspec.yaml`.
2. Create a private upload keystore outside the repository. Use the existing key when updating an app that already uses it.
3. Add the signing configuration to the ignored `android/key.properties` file.

   ```properties
   storeFile=C:/private-signing/smart-glove-upload.jks
   storePassword=YOUR_KEYSTORE_PASSWORD
   keyAlias=YOUR_UPLOAD_KEY_ALIAS
   keyPassword=YOUR_KEY_PASSWORD
   ```

   Supply your actual private credentials. Resolve `storeFile` from the `android` directory or use an absolute path. Keep signing files, credentials and local SDK paths outside version control.

4. Build the signed bundle. Release builds require a complete signing configuration.

   ```bash
   flutter build appbundle --release
   ```

## Android troubleshooting

| Symptom | What to check |
|---|---|
| Phone missing from `adb devices` | Try a USB data cable and another port, then restart ADB with `adb kill-server` and `adb start-server`. On Windows, install the manufacturer’s USB driver if needed. |
| ADB lists the phone as `unauthorized` | Unlock the phone and accept the debugging prompt. |
| Gradle or SDK path error | Check `flutter doctor -v`. Flutter generates the ignored `android/local.properties` using the SDK paths on the current machine. |
| APK installation blocked | Check the phone meets the minimum API level and that Files can install the APK. An in-place update requires the same signing key as the installed app. Uninstalling the app clears its saved sessions. |
| Bluetooth permission denied | Enable Nearby devices under **Settings → Apps → Smart Glove App → Permissions**, then reopen the app. |
