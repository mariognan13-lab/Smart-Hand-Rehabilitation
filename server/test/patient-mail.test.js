import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';

import { createApp } from '../app.js';
import { isMailAddressValid, parseProfile } from '../patient_profile.js';
import { createReportMailer } from '../report_mailer.js';

const profile = {
  name: 'Test patient', phone: '01234567890', area: 'Test area',
  city: 'Test city', state: 'Test state', mailAddress: 'doctor+reports@example.test',
};

function database({ address = profile.mailAddress, readings = true } = {}) {
  return {
    async execute(sql, values) {
      if (sql.includes('FROM patient_profiles')) {
        assert.deepEqual(values, ['PAT-001']);
        return [[{ mail_address: address, revision: 1 }]];
      }
      if (sql.includes('FROM patient_recordings')) {
        assert.deepEqual(values, ['PAT-001']);
        return [readings ? [{ recording_id: 'visit-1', started_at: '2026-12-16 12:00:00.000',
          ended_at: null, next_sequence: 2 }] : []];
      }
      assert.ok(sql.includes('FROM glove_readings'));
      assert.deepEqual(values, ['visit-1', 0, 1]);
      return [[{ sample_sequence: 1, captured_at: '2026-12-16 12:00:01.000',
        thumb: 10, index_finger: 20, middle: 30, ring: 40, pinky: 50, grip: 400, calibrated: 1 }]];
    },
  };
}

async function start(context, pool, options) {
  const server = createApp(pool, options).listen(0, '127.0.0.1');
  await once(server, 'listening');
  context.after(() => new Promise(resolve => server.close(resolve)));
  return async (path, body) => fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
}

test('email validation rejects header injection and round-trips a report address', () => {
  assert.equal(parseProfile(profile).mailAddress, profile.mailAddress);
  for (const address of ['bad', 'a@b', 'a b@example.test', 'a@example.test\r\nBcc: other@example.test',
    'Name <a@example.test>', 'a@-example.test', 'a@example..test', 'a@example.test\n',
    '.a@example.test', 'a.@example.test', 'a..b@example.test', 'x'.repeat(65) + '@example.test']) {
    assert.equal(isMailAddressValid(address), false, address);
    assert.equal(parseProfile({ ...profile, mailAddress: address }), null);
  }
  assert.equal(parseProfile({ ...profile, mailAddress: null }).mailAddress, null);
  assert.equal(createReportMailer({}), null);
});

test('mail sends the same CSV as export to the saved address for the loaded patient', async context => {
  const sent = [];
  const api = await start(context, database(), {
    sendReport: async ({ patientId, mailAddress, contents }) => {
      let csv = '';
      for await (const chunk of contents) csv += chunk;
      sent.push({ patientId, mailAddress, csv });
    },
  });
  const body = { patientId: 'PAT-001', mailAddress: 'ignored@example.test' };
  const response = await api('patient-mail', body);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { mailAddress: profile.mailAddress });
  const csv = await (await api('patient-export', body)).text();
  assert.deepEqual(sent, [{ patientId: 'PAT-001', mailAddress: profile.mailAddress, csv }]);
  assert.ok(csv.includes('10,20,30,40,50,400,1'));
});

test('mail reports missing setup, address, readings and SMTP failure without success', async context => {
  const unconfigured = await start(context, null);
  let response = await unconfigured('patient-mail', { patientId: 'PAT-001' });
  assert.equal(response.status, 503);
  assert.equal((await response.json()).error, 'mail_not_configured');
  assert.equal((await unconfigured('patient-mail', { patientId: 'bad id' })).status, 400);

  for (const [pool, sendReport, status, error] of [
    [database({ address: null }), async () => assert.fail('No recipient'), 422, 'mail_address_missing'],
    [database({ readings: false }), async () => assert.fail('No readings'), 404, 'no_patient_readings'],
    [database(), async () => { throw new Error('SMTP unavailable'); }, 502, 'mail_delivery_failed'],
  ]) {
    const api = await start(context, pool, { sendReport });
    response = await api('patient-mail', { patientId: 'PAT-001' });
    assert.equal(response.status, status);
    assert.equal((await response.json()).error, error);
  }
});
