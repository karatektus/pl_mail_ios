// Encrypts a mail to the first shared mailbox key in a member's Keyring/get
// answer, unsigned, as somebody outside would send it (#45).
//
//     node seal-for-mailbox.mjs <keyring.json> <text> <out.eml>
import * as openpgp from './openpgp.mjs';
import { readFileSync, writeFileSync } from 'fs';
const [keyringPath, text, out] = process.argv.slice(2);
const key = JSON.parse(readFileSync(keyringPath, 'utf8')).mailboxKeys[0];
const inner = `Content-Type: text/plain; charset=utf-8\r\n\r\n${text}\r\n`;
const armored = await openpgp.encrypt({
  message: await openpgp.createMessage({ text: inner, format: 'binary' }),
  encryptionKeys: await openpgp.readKey({ armoredKey: key.publicKey }),
});
const marker = '----=_plmail_' + crypto.randomUUID().replaceAll('-', '');
writeFileSync(out, [
  'From: E2E Sender <sender@e2e.test>', `To: ${key.address}`, 'Subject: Sealed for the desk',
  `Date: ${new Date().toUTCString()}`, `Message-ID: <${crypto.randomUUID()}@e2e.test>`, 'MIME-Version: 1.0',
  `Content-Type: multipart/encrypted; protocol="application/pgp-encrypted"; boundary="${marker}"`, '',
  `--${marker}`, 'Content-Type: application/pgp-encrypted', '', 'Version: 1', '',
  `--${marker}`, 'Content-Type: application/octet-stream; name="encrypted.asc"', '',
  armored.replaceAll(/\r?\n/g, '\r\n'), `--${marker}--`, '',
].join('\r\n'));
