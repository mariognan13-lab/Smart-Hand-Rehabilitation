-- Apply once to an existing database before starting the updated API.
ALTER TABLE patient_profiles ADD COLUMN mail_address VARCHAR(254) NULL AFTER state;
