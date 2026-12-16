import nodemailer from 'nodemailer';

// Credentials stay on the API server. The app supplies only the patient ID.
export function createReportMailer(env = process.env) {
  if (!env.SMTP_HOST || !env.SMTP_FROM) return null;
  const port = Number(env.SMTP_PORT || 587);
  const transport = nodemailer.createTransport({
    host: env.SMTP_HOST,
    port,
    secure: env.SMTP_SECURE === 'true' || port === 465,
    requireTLS: port !== 465 && env.SMTP_SECURE !== 'true',
    auth: env.SMTP_USER ? { user: env.SMTP_USER, pass: env.SMTP_PASSWORD } : undefined,
    connectionTimeout: 10000,
    greetingTimeout: 10000,
    socketTimeout: 45000,
  });
  return async ({ patientId, mailAddress, contents }) => {
    const result = await transport.sendMail({
      from: env.SMTP_FROM,
      to: { address: mailAddress },
      subject: 'Hand rehabilitation readings for patient ' + patientId,
      text: 'The attached CSV contains the saved hand rehabilitation readings for patient ' +
        patientId + '. Timestamps are in UTC.',
      attachments: [{
        filename: 'patient-' + patientId + '-hand-readings.csv',
        content: contents,
        contentType: 'text/csv; charset=utf-8',
      }],
    });
    if (!result.accepted?.length) throw new Error('Mail recipient was not accepted');
  };
}
