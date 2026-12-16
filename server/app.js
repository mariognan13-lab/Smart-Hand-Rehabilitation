import { createHash } from 'node:crypto';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import express from 'express';
import { isMailAddressValid, parseProfile, readProfile, saveProfile } from './patient_profile.js';
import { recordingExporter, recordingReadingPages } from './recording_export.js';

class RequestError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
  }
}

const patientPattern = /^[A-Za-z0-9_.-]{1,64}$/;
const recordingPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const maxSequence = 4_294_967_294;

function requireField(valid) {
  if (!valid) throw new RequestError(400, 'invalid_input');
}

function patientIdFrom(body) {
  const { patientId } = body ?? {};
  requireField(typeof patientId === 'string' && patientId === patientId.trim() &&
    patientPattern.test(patientId));
  return patientId;
}

function recordingIdFrom(params) {
  const { recordingId } = params;
  requireField(recordingPattern.test(recordingId) && recordingId === recordingId.trim());
  return recordingId;
}

function integer(value, low, high) {
  return Number.isInteger(value) && value >= low && value <= high;
}

function sqlTime(iso) {
  requireField(typeof iso === 'string' &&
    /^[1-9]\d{3}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(iso));
  const time = new Date(iso);
  requireField(Number.isFinite(time.getTime()) && time.toISOString() === iso);
  return iso.slice(0, -1).replace('T', ' ');
}

function isoTime(datetime) {
  return new Date(datetime.replace(' ', 'T') + 'Z').toISOString();
}

async function transaction(pool, action) {
  const connection = await pool.getConnection();
  try {
    await connection.beginTransaction();
    const result = await action(connection);
    await connection.commit();
    return result;
  } catch (error) {
    await connection.rollback();
    throw error;
  } finally {
    connection.release();
  }
}

async function ownedRecording(connection, patientId, recordingId, lock = false) {
  const [rows] = await connection.execute(
    `SELECT recording_id, recording_number, started_at, ended_at, next_sequence
      FROM patient_recordings
      WHERE recording_id = ? AND patient_id = ?${lock ? ' FOR UPDATE' : ''}`,
    [recordingId, patientId],
  );
  if (rows.length === 0) throw new RequestError(404, 'recording_not_found');
  return rows[0];
}

async function claimRecording(connection, patientId, recordingId, closed) {
  await connection.execute(
    'INSERT INTO patients (patient_id) VALUES (?) ON DUPLICATE KEY UPDATE patient_id = patients.patient_id',
    [patientId],
  );
  await connection.execute(
    `INSERT INTO patient_recordings (recording_id, patient_id, started_at, ended_at)
     VALUES (?, ?, UTC_TIMESTAMP(3), ${closed ? 'UTC_TIMESTAMP(3)' : 'NULL'})
     ON DUPLICATE KEY UPDATE recording_id = patient_recordings.recording_id`,
    [recordingId, patientId],
  );
  return ownedRecording(connection, patientId, recordingId, true);
}

async function startRecording(pool, patientId, recordingId, profile) {
  const fingerprint = createHash('sha256').update(JSON.stringify(profile)).digest();
  await transaction(pool, async connection => {
    const row = await claimRecording(connection, patientId, recordingId, false);
    if (row.ended_at !== null) throw new RequestError(409, 'recording_closed');
    const [[intake]] = await connection.execute(
      'SELECT profile_fingerprint FROM recording_intakes WHERE recording_id = ?',
      [recordingId],
    );
    if (intake) {
      if (!fingerprint.equals(intake.profile_fingerprint)) {
        throw new RequestError(409, 'intake_conflict');
      }
      return;
    }
    if (!await saveProfile(connection, patientId, profile)) {
      throw new RequestError(409, 'profile_conflict');
    }
    await connection.execute(
      'INSERT INTO recording_intakes (recording_id, profile_fingerprint) VALUES (?, ?)',
      [recordingId, fingerprint],
    );
  });
}

async function endRecording(pool, patientId, recordingId) {
  await transaction(pool, async connection => {
    // A close can seal an ID before its in-flight start reaches the database.
    await claimRecording(connection, patientId, recordingId, true);
    await connection.execute(
      'UPDATE patient_recordings SET ended_at = COALESCE(ended_at, UTC_TIMESTAMP(3)) WHERE recording_id = ?',
      [recordingId],
    );
  });
}

function readBatch(body) {
  const { readings } = body ?? {};
  requireField(Array.isArray(readings) && readings.length >= 1 && readings.length <= 100);
  return readings.map((reading, index) => {
    const { sequence, capturedAt, fingers, grip, calibrated } = reading ?? {};
    requireField(integer(sequence, 1, maxSequence) &&
      (index === 0 || sequence === readings[index - 1].sequence + 1) &&
      Array.isArray(fingers) && fingers.length === 5 &&
      fingers.every(finger => integer(finger, 0, 90)) &&
      integer(grip, 0, 1023) && typeof calibrated === 'boolean');
    return [sequence, sqlTime(capturedAt), ...fingers, grip, Number(calibrated)];
  });
}

async function appendReadings(pool, patientId, recordingId, batch) {
  await transaction(pool, async connection => {
    const row = await ownedRecording(connection, patientId, recordingId, true);
    const first = batch[0][0];
    const last = batch.at(-1)[0];
    const next = row.next_sequence;
    if (first > next) throw new RequestError(409, 'missing_readings');
    if (row.ended_at !== null && last >= next) {
      throw new RequestError(409, 'recording_closed');
    }

    if (first < next) {
      const [saved] = await connection.execute(
        `SELECT sample_sequence, captured_at, thumb, index_finger, middle, ring, pinky, grip, calibrated
         FROM glove_readings
         WHERE recording_id = ? AND sample_sequence BETWEEN ? AND ?
         ORDER BY sample_sequence`,
        [recordingId, first, Math.min(last, next - 1)],
      );
      const repeated = Math.min(batch.length, next - first);
      if (saved.length !== repeated || !saved.every((sample, index) => {
        const actual = [sample.sample_sequence, sqlTime(isoTime(sample.captured_at)),
          sample.thumb, sample.index_finger, sample.middle, sample.ring, sample.pinky,
          sample.grip, sample.calibrated];
        return actual.every((value, column) => value === batch[index][column]);
      })) throw new RequestError(409, 'reading_conflict');
    }

    if (last < next) return;
    const pending = batch.slice(next - first);
    const placeholders = pending.map(() => '(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)').join(', ');
    await connection.execute(
      `INSERT INTO glove_readings
        (recording_id, sample_sequence, captured_at, thumb, index_finger, middle, ring, pinky, grip, calibrated)
       VALUES ${placeholders}`,
      pending.flatMap(reading => [recordingId, ...reading]),
    );
    await connection.execute(
      'UPDATE patient_recordings SET next_sequence = ? WHERE recording_id = ?',
      [last + 1, recordingId],
    );
  });
}

async function saveExercise(pool, patientId, recordingId, exerciseId, body) {
  requireField(/^\d{1,32}$/.test(exerciseId) && exerciseId === exerciseId.trim() && body);
  const { startedAt, durationSeconds, maxGrip, averageMovement, readingCount } = body;
  requireField(integer(durationSeconds, 0, maxSequence) && integer(maxGrip, 0, 1023) &&
    integer(averageMovement, 0, 90) && integer(readingCount, 1, maxSequence));
  const started = sqlTime(startedAt);
  await transaction(pool, async connection => {
    await ownedRecording(connection, patientId, recordingId, true);
    await connection.execute(
      `INSERT INTO exercise_sessions
        (recording_id, exercise_id, started_at, duration_seconds, max_grip, average_movement, reading_count)
       VALUES (?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE exercise_id = exercise_sessions.exercise_id`,
      [recordingId, exerciseId, started, durationSeconds, maxGrip, averageMovement, readingCount],
    );
  });
}

function recordingSummary(row) {
  return {
    id: row.recording_id,
    startedAt: isoTime(row.started_at),
    endedAt: row.ended_at === null ? null : isoTime(row.ended_at),
    readingCount: row.next_sequence - 1,
  };
}

async function patientHistory(pool, patientId) {
  const [rows] = await pool.execute(
    `SELECT recording_id, started_at, ended_at, next_sequence
     FROM patient_recordings WHERE patient_id = ? AND next_sequence > 1
     ORDER BY started_at DESC, recording_number DESC`,
    [patientId],
  );
  return rows.map(recordingSummary);
}

async function* patientCsv(pool, patientId, recordings) {
  yield 'patient_id,recording_id,recording_started_at_utc,recording_ended_at_utc,' +
    'sample_sequence,captured_at_utc,thumb,index,middle,ring,pinky,grip_adc,calibrated\r\n';
  for (const recording of recordings) {
    for await (const readings of recordingReadingPages(pool, recording.id, recording.readingCount)) {
      // IDs, ISO timestamps and numeric fields contain no CSV delimiters.
      yield readings.map(row => [
        patientId, recording.id, recording.startedAt, recording.endedAt ?? '',
        row.sample_sequence, isoTime(row.captured_at),
        row.thumb, row.index_finger, row.middle, row.ring, row.pinky, row.grip, row.calibrated,
      ].join(',')).join('\r\n') + '\r\n';
    }
  }
}

async function analyze(connection, row) {
  const [[totals]] = await connection.execute(
    `SELECT COUNT(*) AS readings, COALESCE(SUM(calibrated), 0) AS calibrated,
      TIMESTAMPDIFF(MICROSECOND, MIN(captured_at), MAX(captured_at)) AS duration,
      MAX(grip) AS max_grip, AVG(grip) AS mean_grip,
      AVG(IF(calibrated, thumb, NULL)) AS thumb,
      AVG(IF(calibrated, index_finger, NULL)) AS index_finger,
      AVG(IF(calibrated, middle, NULL)) AS middle,
      AVG(IF(calibrated, ring, NULL)) AS ring,
      AVG(IF(calibrated, pinky, NULL)) AS pinky
     FROM glove_readings WHERE recording_id = ?`,
    [row.recording_id],
  );
  const fingerAverages = Number(totals.calibrated) === 0 ? null :
    [totals.thumb, totals.index_finger, totals.middle, totals.ring, totals.pinky].map(Number);
  return {
    ...recordingSummary(row),
    readingCount: Number(totals.readings),
    calibratedReadingCount: Number(totals.calibrated),
    durationMs: Math.floor(Number(totals.duration) / 1000),
    maxGrip: totals.max_grip,
    averageGrip: totals.mean_grip === null ? null : Number(totals.mean_grip),
    averageMovement: fingerAverages === null ? null :
      fingerAverages.reduce((sum, value) => sum + value, 0) / fingerAverages.length,
    fingerAverages,
  };
}

async function reanalyze(pool, patientId, recordingId) {
  return transaction(pool, async connection => {
    const row = await ownedRecording(connection, patientId, recordingId);
    const [earlier] = await connection.execute(
      `SELECT recording_id, started_at, ended_at, next_sequence
       FROM patient_recordings
       WHERE patient_id = ? AND next_sequence > 1 AND ended_at IS NOT NULL
         AND (started_at < ? OR (started_at = ? AND recording_number < ?))
       ORDER BY started_at DESC, recording_number DESC LIMIT 1`,
      [patientId, row.started_at, row.started_at, row.recording_number],
    );
    const current = await analyze(connection, row);
    const previous = earlier.length === 0 ? null : await analyze(connection, earlier[0]);
    const [exercises] = await connection.execute(
      `SELECT exercise_id, started_at, duration_seconds, max_grip, average_movement, reading_count
       FROM exercise_sessions WHERE recording_id = ? ORDER BY started_at DESC, exercise_id DESC`,
      [recordingId],
    );
    return { current, previous, exercises: exercises.map(exercise => ({
      id: exercise.exercise_id,
      startTime: isoTime(exercise.started_at),
      duration: exercise.duration_seconds,
      maxGrip: exercise.max_grip,
      averageMovement: exercise.average_movement,
      readingCount: exercise.reading_count,
    })) };
  });
}

export function createApp(pool, {
  port, webDirectory, devOrigin, exportDirectory, tailnetOrigin = '', tailnetOperators = '',
  sendReport = null,
} = {}) {
  const operators = new Set(tailnetOperators
    .split(',')
    .map(value => value.trim().toLowerCase())
    .filter(Boolean));
  const configuredOrigin = tailnetOrigin.trim();
  const site = configuredOrigin ? URL.parse(configuredOrigin) : null;
  if (configuredOrigin && (site?.protocol !== 'https:' || !site.hostname.endsWith('.ts.net') ||
      site.port || site.username || site.password || site.pathname !== '/' || site.search || site.hash)) {
    throw new Error('TAILSCALE_ORIGIN must be the HTTPS .ts.net origin from Tailscale Serve.');
  }
  if (Boolean(site) !== (operators.size > 0)) {
    throw new Error('Set TAILSCALE_ORIGIN and TAILSCALE_OPERATORS together.');
  }
  const app = express();
  const exportRecording = exportDirectory ? recordingExporter(pool, exportDirectory) : null;
  app.disable('x-powered-by');
  const hosts = new Set(['127.0.0.1', 'localhost', '[::1]']);
  const allowedOrigins = site ? new Set([site.origin]) :
    new Set([...hosts].map(host => 'http://' + host + ':' + port));
  if (!site && devOrigin) allowedOrigins.add(devOrigin);
  if (site) hosts.add(site.hostname);
  app.use((req, res, next) => {
    if (!hosts.has(req.hostname)) return res.status(403).end();
    // The server binds to loopback. Tailscale Serve replaces this identity header.
    if (site && !operators.has(req.get('Tailscale-User-Login')?.toLowerCase())) {
      return res.set('Cache-Control', 'no-store').status(403).type('text/plain')
        .send('Smart Glove access requires an approved Tailscale account.');
    }
    next();
  });
  app.use('/api', (req, res, next) => {
    const origin = req.get('origin');
    if (origin && !allowedOrigins.has(origin)) {
      return res.status(403).json({ error: 'origin_not_allowed' });
    }
    if (origin) {
      res.vary('Origin');
      res.set('Access-Control-Allow-Origin', origin);
    }
    res.set('Cache-Control', 'no-store');
    if (req.method === 'OPTIONS') {
      res.set('Access-Control-Allow-Methods', 'GET, POST, PUT, OPTIONS');
      res.set('Access-Control-Allow-Headers', 'Content-Type');
      return res.status(204).end();
    }
    next();
  }, express.json({ limit: '64kb' }));

  app.get('/api/health', async (req, res) => {
    await pool.query(
      'SELECT 1 FROM patients, patient_profiles, patient_recordings, recording_intakes, glove_readings, exercise_sessions LIMIT 0',
    );
    res.json({ ok: true });
  });
  app.post('/api/patient-profile', async (req, res) => {
    res.json({ profile: await readProfile(pool, patientIdFrom(req.body)) });
  });
  app.put('/api/recordings/:recordingId', async (req, res) => {
    const patientId = patientIdFrom(req.body);
    const profile = parseProfile(req.body.profile);
    requireField(profile !== null);
    await startRecording(pool, patientId, recordingIdFrom(req.params), profile);
    res.status(204).end();
  });
  app.post('/api/recordings/:recordingId/readings', async (req, res) => {
    await appendReadings(pool, patientIdFrom(req.body), recordingIdFrom(req.params), readBatch(req.body));
    res.status(204).end();
  });
  app.put('/api/recordings/:recordingId/end', async (req, res) => {
    const recordingId = recordingIdFrom(req.params);
    await endRecording(pool, patientIdFrom(req.body), recordingId);
    if (exportRecording) await exportRecording(recordingId);
    res.status(204).end();
  });
  app.put('/api/recordings/:recordingId/exercises/:exerciseId', async (req, res) => {
    await saveExercise(pool, patientIdFrom(req.body), recordingIdFrom(req.params), req.params.exerciseId, req.body);
    res.status(204).end();
  });
  app.post('/api/patient-history', async (req, res) => {
    res.json({ recordings: await patientHistory(pool, patientIdFrom(req.body)) });
  });
  app.post('/api/patient-export', async (req, res) => {
    const patientId = patientIdFrom(req.body);
    // Freeze each recording's committed sample count before streaming its rows.
    const recordings = (await patientHistory(pool, patientId)).reverse();
    if (recordings.length === 0) throw new RequestError(404, 'no_patient_readings');
    res.attachment('patient-' + patientId + '-hand-readings.csv');
    res.set('Content-Type', 'text/csv; charset=utf-8');
    await pipeline(Readable.from(patientCsv(pool, patientId, recordings)), res);
  });
  app.post('/api/patient-mail', async (req, res) => {
    const patientId = patientIdFrom(req.body);
    if (!sendReport) throw new RequestError(503, 'mail_not_configured');
    const profile = await readProfile(pool, patientId);
    if (!isMailAddressValid(profile?.mailAddress)) {
      throw new RequestError(422, 'mail_address_missing');
    }
    const recordings = (await patientHistory(pool, patientId)).reverse();
    if (recordings.length === 0) throw new RequestError(404, 'no_patient_readings');
    const contents = Readable.from(patientCsv(pool, patientId, recordings));
    try {
      await sendReport({ patientId, mailAddress: profile.mailAddress, contents });
    } catch {
      throw new RequestError(502, 'mail_delivery_failed');
    } finally {
      contents.destroy();
    }
    res.json({ mailAddress: profile.mailAddress });
  });
  app.post('/api/recordings/:recordingId/analysis', async (req, res) => {
    res.json(await reanalyze(pool, patientIdFrom(req.body), recordingIdFrom(req.params)));
  });
  app.use('/api', (req, res) => res.status(404).json({ error: 'not_found' }));
  if (webDirectory) app.use(express.static(webDirectory));

  app.use((error, req, res, next) => {
    if (res.headersSent) return next(error);
    if (error instanceof RequestError) return res.status(error.status).json({ error: error.message });
    if (error.status === 400 || error.status === 413) {
      return res.status(error.status).json({ error: 'invalid_input' });
    }
    // MySQL errors can contain patient IDs or SQL parameters in their messages.
    console.error('Patient API storage operation failed:', error.code ?? error.name);
    res.status(503).json({ error: 'database_unavailable' });
  });
  return app;
}
