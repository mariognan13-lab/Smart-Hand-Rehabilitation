CREATE DATABASE IF NOT EXISTS smart_glove
  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE smart_glove;

CREATE TABLE IF NOT EXISTS patients (
  patient_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS patient_profiles (
  patient_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  patient_name VARCHAR(120) NOT NULL,
  patient_phone VARCHAR(32) NOT NULL,
  area VARCHAR(120) NOT NULL,
  city VARCHAR(120) NOT NULL,
  state VARCHAR(120) NOT NULL,
  mail_address VARCHAR(254) NULL,
  family_member_name VARCHAR(120) NULL,
  family_member_phone VARCHAR(32) NULL,
  physiotherapist_name VARCHAR(120) NULL,
  physiotherapist_phone VARCHAR(32) NULL,
  previous_doctor_name VARCHAR(120) NULL,
  revision INT UNSIGNED NOT NULL DEFAULT 1,
  updated_at DATETIME(3) NOT NULL,
  FOREIGN KEY (patient_id) REFERENCES patients(patient_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS patient_recordings (
  recording_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  recording_number BIGINT UNSIGNED NOT NULL AUTO_INCREMENT UNIQUE,
  patient_id VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  started_at DATETIME(3) NOT NULL,
  ended_at DATETIME(3) NULL,
  next_sequence INT UNSIGNED NOT NULL DEFAULT 1,
  FOREIGN KEY (patient_id) REFERENCES patients(patient_id),
  INDEX (patient_id, started_at, recording_number)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS recording_intakes (
  recording_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  profile_fingerprint BINARY(32) NOT NULL,
  FOREIGN KEY (recording_id) REFERENCES patient_recordings(recording_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS glove_readings (
  recording_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  sample_sequence INT UNSIGNED NOT NULL,
  captured_at DATETIME(3) NOT NULL,
  thumb TINYINT UNSIGNED NOT NULL CHECK (thumb <= 90),
  index_finger TINYINT UNSIGNED NOT NULL CHECK (index_finger <= 90),
  middle TINYINT UNSIGNED NOT NULL CHECK (middle <= 90),
  ring TINYINT UNSIGNED NOT NULL CHECK (ring <= 90),
  pinky TINYINT UNSIGNED NOT NULL CHECK (pinky <= 90),
  grip SMALLINT UNSIGNED NOT NULL CHECK (grip <= 1023),
  calibrated BOOLEAN NOT NULL CHECK (calibrated IN (0, 1)),
  PRIMARY KEY (recording_id, sample_sequence),
  FOREIGN KEY (recording_id) REFERENCES patient_recordings(recording_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS exercise_sessions (
  recording_id CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  exercise_id VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  started_at DATETIME(3) NOT NULL,
  duration_seconds INT UNSIGNED NOT NULL,
  max_grip SMALLINT UNSIGNED NOT NULL CHECK (max_grip <= 1023),
  average_movement TINYINT UNSIGNED NOT NULL CHECK (average_movement <= 90),
  reading_count INT UNSIGNED NOT NULL CHECK (reading_count > 0),
  PRIMARY KEY (recording_id, exercise_id),
  FOREIGN KEY (recording_id) REFERENCES patient_recordings(recording_id)
) ENGINE=InnoDB;
