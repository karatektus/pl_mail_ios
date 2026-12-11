// Builds a PGP/MIME message the way plMail's web does (mime.js + openpgp.js),
// signed with the seeded user's own address key, encrypted to it.
import * as openpgp from './openpgp.mjs';
import { buildEntity, normalise } from './mime.mjs';
import { readFileSync, writeFileSync } from 'fs';
const [keyringPath, password, subject, text, out] = process.argv.slice(2);
const ring = JSON.parse(readFileSync(keyringPath, 'utf8'));
const k = ring.addressKeys[0];
const b64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const subtle = crypto.subtle;
const pw = await subtle.importKey('raw', new TextEncoder().encode(password.normalize('NFC')), 'PBKDF2', false, ['deriveBits']);
const master = await subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: b64(ring.rootKdf.salt), iterations: ring.rootKdf.iterations }, pw, 256);
const hk = await subtle.importKey('raw', master, 'HKDF', false, ['deriveBits']);
const wrapKey = await subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(), info: new TextEncoder().encode('plmail/user-key-wrap') }, hk, 256);
const open = async (key, wrapped, purpose) => {
  const [, iv, ct] = wrapped.split('.');
  const ck = await subtle.importKey('raw', key, 'AES-GCM', false, ['decrypt']);
  return new Uint8Array(await subtle.decrypt({ name: 'AES-GCM', iv: b64(iv), additionalData: new TextEncoder().encode(purpose) }, ck, b64(ct)));
};
const userKey = await open(wrapKey, ring.userKeys.find((u) => u.id === k.userKeyId).wrapped, 'plmail/user-key');
const token = new TextDecoder().decode(await open(userKey, k.token, 'plmail/address-key-token'));
const priv = await openpgp.decryptKey({ privateKey: await openpgp.readPrivateKey({ armoredKey: k.privateKey }), passphrase: token });
const pub = await openpgp.readKey({ armoredKey: k.publicKey });
const address = k.addresses[0].email;
const withFiles = process.argv.includes('--files');
const png = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='), (c) => c.charCodeAt(0));
const inner = buildEntity({
  text, html: withFiles ? `<p>${text}</p><img src="cid:dot@plmail" alt="dot">` : `<p>${text}</p>`,
  attachments: withFiles ? [{ filename: 'plan.pdf', contentType: 'application/pdf', bytes: new TextEncoder().encode('%PDF-1.4\n%secret plan\n') }] : [],
  related: withFiles ? [{ contentId: 'dot@plmail', contentType: 'image/png', bytes: png }] : [],
  protectedHeaders: { Subject: subject, From: `E2E Mailbox <${address}>`, To: address },
});
const armored = await openpgp.encrypt({ message: await openpgp.createMessage({ text: normalise(inner) + '\r\n', format: 'binary' }), encryptionKeys: pub, signingKeys: priv });
const marker = '----=_plmail_' + crypto.randomUUID().replaceAll('-', '');
const mail = [
  `From: E2E Mailbox <${address}>`, `To: ${address}`, 'Subject: ...', `Date: ${new Date().toUTCString()}`,
  `Message-ID: <${crypto.randomUUID()}@plmail.test>`, 'MIME-Version: 1.0',
  `Content-Type: multipart/encrypted; protocol="application/pgp-encrypted"; boundary="${marker}"`, '',
  'This is an OpenPGP/MIME encrypted message (RFC 4880 and 3156)', `--${marker}`,
  'Content-Type: application/pgp-encrypted', 'Content-Description: PGP/MIME version identification', '', 'Version: 1', '',
  `--${marker}`, 'Content-Type: application/octet-stream; name="encrypted.asc"', 'Content-Description: OpenPGP encrypted message',
  'Content-Disposition: inline; filename="encrypted.asc"', '', armored.replaceAll(/\r?\n/g, '\r\n'), `--${marker}--`, '',
].join('\r\n');
writeFileSync(out, mail);
console.log('made', out, mail.length, 'bytes; fingerprint', priv.getFingerprint());
