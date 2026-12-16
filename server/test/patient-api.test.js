import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { createApp } from '../app.js';
import { openDatabase } from '../database.js';

async function startApp(pool, context, options) {
  const server = createApp(pool, options).listen(0, '127.0.0.1');
  await once(server, 'listening');
  context.after(() => new Promise(resolve => server.close(resolve)));
  const base = 'http://127.0.0.1:' + server.address().port + '/api/';
  return (method, path, body, headers = {}) => fetch(base + path, {
    method,
    headers: { 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify(body),
  });
}

test('rejects foreign origins and invalid IDs before querying MySQL', async context => {
  const api = await startApp(null, context);
  const path = 'recordings/' + randomUUID();
  const foreign = await api('PUT', path, { patientId: 'PAT-001' }, { Origin: 'https://example.test' });
  assert.equal(foreign.status, 403);
  assert.equal((await api('PUT', path, { patientId: "PAT'001" })).status, 400);
  assert.equal((await api('PUT', path, { patientId: 'PAT-001' })).status, 400);
  assert.equal((await api('POST', 'patient-export', { patientId: 'PAT 001' })).status, 400);
});

test('requires an approved Tailscale identity for the private website and API', async context => {
  const origin = 'https://glove.clinic.test.ts.net';
  const operators = 'operator@example.test';
  assert.throws(() => createApp(null, { tailnetOrigin: origin }), /set TAILSCALE_ORIGIN/i);
  assert.throws(() => createApp(null, { tailnetOperators: operators }), /set TAILSCALE_ORIGIN/i);
  assert.throws(() => createApp(null, {
    tailnetOrigin: 'http://glove.clinic.test.ts.net', tailnetOperators: operators,
  }), /HTTPS/);
  const api = await startApp(null, context, {
    tailnetOrigin: origin, tailnetOperators: operators, devOrigin: 'http://localhost:8421',
  });
  const allowed = { 'Tailscale-User-Login': 'Operator@Example.Test' };
  const path = 'recordings/' + randomUUID();
  assert.equal((await api('GET', '../')).status, 403);
  assert.equal((await api('GET', 'health')).status, 403);
  assert.equal((await api('PUT', path, {}, {
    ...allowed, Origin: 'http://localhost:8421',
  })).status, 403);
  assert.equal((await api('PUT', path, {}, {
    'Tailscale-User-Login': 'another@example.test', Origin: origin,
  })).status, 403);

  // A malformed request reaches validation only after access is allowed.
  const browser = await api('PUT', path, {}, { ...allowed, Origin: origin });
  assert.equal(browser.status, 400);
  assert.equal(browser.headers.get('access-control-allow-origin'), origin);
  assert.equal((await api('PUT', path, {}, allowed)).status, 400);
});

test('requires verified TLS for a remote database', async context => {
  const pool = openDatabase({ MYSQL_HOST: 'tidb.example.test', MYSQL_PORT: '4000' });
  context.after(() => pool.end());
  const config = pool.pool.config.connectionConfig;
  assert.equal(config.port, 4000);
  assert.equal(config.ssl.minVersion, 'TLSv1.2');
  assert.equal(config.ssl.rejectUnauthorized, true);
  assert.equal(config.ssl.verifyIdentity, true);
  assert.equal(config.allowPublicKeyRetrieval, false);
});

const runMySqlTests = process.env.MYSQL_DATABASE === 'smart_glove_test' &&
  Boolean(process.env.MYSQL_USER && process.env.MYSQL_PASSWORD);

test('the database isolates patient history, recalculates results and exports only the chosen patient', {
  skip: runMySqlTests ? false : 'Set test credentials for the smart_glove_test schema',
}, async context => {
  const pool = openDatabase();
  context.after(() => pool.end());
  const exportDirectory = await mkdtemp(join(tmpdir(), 'smart-glove-sql-'));
  context.after(() => rm(exportDirectory, { recursive: true, force: true }));
  const api = await startApp(pool, context, { exportDirectory });
  const patientId = 'PAT-' + randomUUID();
  const otherPatient = patientId.toLowerCase();
  const first = 'recordings/' + randomUUID();
  const repeat = 'recordings/' + randomUUID();
  const other = 'recordings/' + randomUUID();
  const date = '2026-01-01T12:00:00.125Z';
  const check = async (expected, ...args) => {
    const response = await api(...args);
    assert.equal(response.status, expected, await response.clone().text());
    return response;
  };
  const sample = (sequence, fingers, grip, calibrated = true, capturedAt = date) =>
    ({ sequence, capturedAt, fingers, grip, calibrated });

  const profile = {
    name: 'Intake fixture – రోగి',
    phone: '01234567890',
    area: 'Test locality',
    city: 'Test city',
    state: 'Test state',
    mailAddress: 'doctor@example.test',
    familyMemberName: 'Family fixture',
    familyMemberPhone: '09876543210',
    physiotherapistName: 'Physiotherapist fixture',
    physiotherapistPhone: '+91 90000 00000',
    previousDoctorName: 'Doctor fixture',
  };
  const lookup = async id => (await (await check(200, 'POST', 'patient-profile', { patientId: id })).json()).profile;
  assert.equal(await lookup(patientId), null);
  await check(404, 'POST', 'patient-export', { patientId });
  await check(400, 'PUT', first, { patientId, profile: { ...profile, phone: 'invalid' } });
  assert.equal(await lookup(patientId), null);
  await check(404, 'POST', first + '/readings', { patientId, readings: [sample(1, [0, 0, 0, 0, 0], 300)] });
  await check(204, 'PUT', first, { patientId, profile });
  await check(204, 'PUT', first, { patientId, profile });
  assert.deepEqual(await lookup(patientId), { ...profile, revision: 1 });
  assert.equal(await lookup(otherPatient), null);
  assert.equal((await (await check(409, 'PUT', first, {
    patientId, profile: { ...profile, city: 'Different city' },
  })).json()).error, 'intake_conflict');
  await check(404, 'PUT', first, { patientId: otherPatient, profile });
  const initial = [
    sample(1, [0, 0, 0, 0, 0], 300, false),
    sample(2, [20, 30, 40, 50, 60], 420, true, '2026-01-01T12:00:02.125Z'),
  ];
  await check(409, 'POST', first + '/readings', { patientId, readings: [initial[1]] });
  await check(204, 'POST', first + '/readings', { patientId, readings: initial });
  await check(204, 'POST', first + '/readings', { patientId, readings: initial });
  await check(409, 'POST', first + '/readings', { patientId, readings: [{ ...initial[0], grip: 999 }] });
  await check(204, 'PUT', first + '/end', { patientId });
  await check(204, 'PUT', first + '/end', { patientId });
  const snapshot = await readFile(join(exportDirectory, first.split('/')[1] + '.sql'), 'utf8');
  assert.ok(snapshot.includes(patientId));
  assert.ok(snapshot.includes('INSERT INTO glove_readings'));
  assert.ok(snapshot.includes(', 420, 1)'));
  assert.ok(!snapshot.includes(profile.phone));
  assert.ok(!snapshot.includes(profile.familyMemberName));
  assert.ok(snapshot.endsWith('COMMIT;\n'));
  await check(409, 'POST', first + '/readings', {
    patientId, readings: [sample(3, [1, 2, 3, 4, 5], 600)],
  });
  await check(204, 'POST', first + '/readings', { patientId, readings: initial });
  await check(204, 'PUT', first + '/exercises/123', {
    patientId, startedAt: date, durationSeconds: 2, maxGrip: 420, averageMovement: 40, readingCount: 1,
  });

  await check(204, 'PUT', other, { patientId: otherPatient, profile: { ...profile, name: 'Other patient fixture' } });
  await check(204, 'POST', other + '/readings', {
    patientId: otherPatient, readings: [sample(1, [90, 90, 90, 90, 90], 999)],
  });
  await check(204, 'PUT', other + '/end', { patientId: otherPatient });
  await check(404, 'POST', other + '/analysis', { patientId });
  await check(404, 'POST', first + '/readings', { patientId: otherPatient, readings: initial });

  assert.equal((await (await check(409, 'PUT', repeat, { patientId, profile })).json()).error, 'profile_conflict');
  const updated = { ...profile, revision: 1, area: 'Updated locality' };
  await check(204, 'PUT', repeat, { patientId, profile: updated });
  await check(204, 'PUT', repeat, { patientId, profile: updated });
  assert.deepEqual(await lookup(patientId), { ...updated, revision: 2 });
  assert.equal((await lookup(otherPatient)).area, profile.area);
  const repeatReadings = Array.from({ length: 503 }, (_, index) => sample(index + 1, [1, 2, 3, 4, 5], 160));
  for (let start = 0; start < repeatReadings.length; start += 100) {
    await check(204, 'POST', repeat + '/readings', {
      patientId, readings: repeatReadings.slice(start, start + 100),
    });
  }
  const exported = await check(200, 'POST', 'patient-export', { patientId });
  assert.match(exported.headers.get('content-type'), /^text\/csv/);
  assert.equal(exported.headers.get('cache-control'), 'no-store');
  assert.equal(exported.headers.get('content-disposition').replaceAll('"', ''),
    'attachment; filename=patient-' + patientId + '-hand-readings.csv');
  const [columns, ...rows] = (await exported.text()).trimEnd().split('\r\n');
  assert.equal(columns, 'patient_id,recording_id,recording_started_at_utc,recording_ended_at_utc,' +
    'sample_sequence,captured_at_utc,thumb,index,middle,ring,pinky,grip_adc,calibrated');
  assert.equal(rows.length, initial.length + repeatReadings.length);
  const cells = rows.map(row => row.split(','));
  assert.ok(cells.every(row => row.length === 13 && row[0] === patientId));
  for (const [index, row] of cells.slice(0, initial.length).entries()) {
    const reading = initial[index];
    assert.equal(row[1], first.split('/')[1]);
    assert.ok(row[3]);
    assert.deepEqual(row.slice(4), [
      String(reading.sequence), reading.capturedAt, ...reading.fingers.map(String),
      String(reading.grip), reading.calibrated ? '1' : '0',
    ]);
  }
  for (const [index, row] of cells.slice(initial.length).entries()) {
    assert.equal(row[1], repeat.split('/')[1]);
    assert.equal(row[3], '');
    assert.deepEqual(row.slice(4), [String(index + 1), date, '1', '2', '3', '4', '5', '160', '1']);
  }
  await check(204, 'PUT', repeat + '/end', { patientId });
  const list = await (await check(200, 'POST', 'patient-history', { patientId })).json();
  assert.deepEqual(list.recordings.map(row => row.id), [repeat.split('/')[1], first.split('/')[1]]);

  const firstAnalysis = await (await check(200, 'POST', first + '/analysis', { patientId })).json();
  assert.equal(firstAnalysis.current.readingCount, 2);
  assert.equal(firstAnalysis.current.calibratedReadingCount, 1);
  assert.equal(firstAnalysis.current.durationMs, 2000);
  assert.equal(firstAnalysis.current.maxGrip, 420);
  assert.equal(firstAnalysis.current.averageGrip, 360);
  assert.equal(firstAnalysis.current.averageMovement, 40);
  assert.deepEqual(firstAnalysis.current.fingerAverages, [20, 30, 40, 50, 60]);
  assert.equal(firstAnalysis.exercises[0].maxGrip, 420);
  const analysis = await (await check(200, 'POST', repeat + '/analysis', { patientId })).json();
  assert.equal(analysis.current.averageMovement, 3);
  assert.equal(analysis.previous.id, firstAnalysis.current.id);

  const abandoned = 'recordings/' + randomUUID();
  await check(204, 'PUT', abandoned + '/end', { patientId });
  await check(409, 'PUT', abandoned, { patientId, profile: { ...profile, revision: 2 } });
  assert.deepEqual(await lookup(patientId), { ...updated, revision: 2 });
  const rechecked = await (await check(200, 'POST', 'patient-history', { patientId })).json();
  assert.deepEqual(rechecked, list);

  // TiDB can allocate a higher recording number for an earlier visit.
  const earlierStart = new Date(Date.parse(firstAnalysis.current.startedAt) - 1000)
    .toISOString().slice(0, -1).replace('T', ' ');
  await pool.execute('UPDATE patient_recordings SET started_at = ? WHERE recording_id = ?',
    [earlierStart, repeat.split('/')[1]]);
  const reordered = await (await check(200, 'POST', 'patient-history', { patientId })).json();
  assert.deepEqual(reordered.recordings.map(row => row.id), [first.split('/')[1], repeat.split('/')[1]]);
  const compared = await (await check(200, 'POST', first + '/analysis', { patientId })).json();
  assert.equal(compared.previous.id, repeat.split('/')[1]);
});
