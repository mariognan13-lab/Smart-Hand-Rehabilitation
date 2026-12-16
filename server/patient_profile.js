const fields = [
  { key: 'name', column: 'patient_name', required: true },
  { key: 'phone', column: 'patient_phone', required: true, phone: true },
  { key: 'area', column: 'area', required: true },
  { key: 'city', column: 'city', required: true },
  { key: 'state', column: 'state', required: true },
  { key: 'mailAddress', column: 'mail_address', mail: true },
  { key: 'familyMemberName', column: 'family_member_name' },
  { key: 'familyMemberPhone', column: 'family_member_phone', phone: true },
  { key: 'physiotherapistName', column: 'physiotherapist_name' },
  { key: 'physiotherapistPhone', column: 'physiotherapist_phone', phone: true },
  { key: 'previousDoctorName', column: 'previous_doctor_name' },
];
const columns = fields.map(field => field.column);
const controlCharacter = /[\x00-\x1f\x7f]/;
const phonePattern = /^\+?[0-9 ().-]+$/;

export function isMailAddressValid(value) {
  return typeof value === 'string' && value.length <= 254 &&
    !controlCharacter.test(value) && value.split('@')[0].length <= 64 &&
    !value.startsWith('.') && !value.includes('..') && !value.includes('.@') &&
    /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?)+$/.test(value);
}

export function parseProfile(input) {
  if (input === null || typeof input !== 'object' || Array.isArray(input)) return null;
  const revision = input.revision ?? null;
  if (revision !== null && (!Number.isInteger(revision) || revision < 1 || revision >= 0xffffffff)) {
    return null;
  }
  const profile = { revision };
  for (const { key, required, phone, mail } of fields) {
    const value = input[key];
    if (value == null && !required) {
      profile[key] = null;
      continue;
    }
    if (typeof value !== 'string' || controlCharacter.test(value)) return null;
    const trimmed = value.trim();
    if ((!trimmed && required) || trimmed.length > (mail ? 254 : phone ? 32 : 120)) return null;
    if (trimmed && mail && !isMailAddressValid(trimmed)) return null;
    if (trimmed && phone) {
      const digitCount = trimmed.replace(/[^0-9]/g, '').length;
      if (!phonePattern.test(trimmed) || digitCount < 7 || digitCount > 15) return null;
    }
    profile[key] = trimmed || null;
  }
  if ((profile.familyMemberPhone && !profile.familyMemberName) ||
      (profile.physiotherapistPhone && !profile.physiotherapistName)) return null;
  return profile;
}

export async function readProfile(connection, patientId) {
  const [[row]] = await connection.execute(
    'SELECT ' + columns.join(', ') + ', revision FROM patient_profiles WHERE patient_id = ?',
    [patientId],
  );
  if (!row) return null;
  return {
    revision: row.revision,
    ...Object.fromEntries(fields.map(({ key, column }) => [key, row[column]])),
  };
}

// The caller holds the patient row lock for the entire intake transaction.
export async function saveProfile(connection, patientId, profile) {
  const previous = await readProfile(connection, patientId);
  if ((previous?.revision ?? null) !== profile.revision) return false;
  if (previous && fields.every(({ key }) => previous[key] === profile[key])) return true;

  const values = fields.map(({ key }) => profile[key]);
  if (previous) {
    await connection.execute(
      'UPDATE patient_profiles SET ' + columns.map(column => column + ' = ?').join(', ') +
        ', revision = revision + 1, updated_at = UTC_TIMESTAMP(3) WHERE patient_id = ?',
      [...values, patientId],
    );
  } else {
    await connection.execute(
      'INSERT INTO patient_profiles (patient_id, ' + columns.join(', ') + ', updated_at)' +
        ' VALUES (' + Array(columns.length + 1).fill('?').join(', ') + ', UTC_TIMESTAMP(3))',
      [patientId, ...values],
    );
  }
  return true;
}
