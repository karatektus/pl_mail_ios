// Makes PGPKit's interop fixtures with openpgp.js, the library plMail's web uses.
// Copy assets/vendor/openpgp/openpgp.index.js from pl_mail beside this file as
// openpgp.mjs, then: node vectors.mjs ../../Tests/PGPKitTests/Fixtures
import * as openpgp from './openpgp.mjs';
import { writeFileSync } from 'fs';
const out = process.argv[2];
const gen = (o) => openpgp.generateKey({ userIDs: [{ email: o.email }], passphrase: 'tok', format: 'object', ...o.extra });
const A = await gen({ email: 'a@example.org' });
const B = await gen({ email: 'b@example.org', extra: { type: 'ecc', curve: 'nistP256' } });
const R = await gen({ email: 'r@example.org', extra: { type: 'rsa', rsaBits: 2048 } });
const unlock = async (k) => openpgp.decryptKey({ privateKey: k.privateKey, passphrase: 'tok' });
const [a, b, r] = [await unlock(A), await unlock(B), await unlock(R)];
const text = 'Content-Type: text/plain; charset=utf-8\r\n\r\nHällo from openpgp.js\r\n';
const msg = await openpgp.createMessage({ binary: new TextEncoder().encode(text) });
const enc = (o) => openpgp.encrypt({ message: msg, ...o });
const files = {
  'a.private.asc': A.privateKey.armor(), 'a.public.asc': A.publicKey.armor(),
  'b.private.asc': B.privateKey.armor(), 'b.public.asc': B.publicKey.armor(),
  'r.private.asc': R.privateKey.armor(), 'r.public.asc': R.publicKey.armor(),
  'to-a-signed-a.asc': await enc({ encryptionKeys: A.publicKey, signingKeys: a }),
  'to-a-signed-b-zlib.asc': await enc({ encryptionKeys: A.publicKey, signingKeys: b, config: { preferredCompressionAlgorithm: openpgp.enums.compression.zlib } }),
  'to-b-signed-r-zip.asc': await enc({ encryptionKeys: B.publicKey, signingKeys: r, config: { preferredCompressionAlgorithm: openpgp.enums.compression.zip } }),
  'to-a-hidden.asc': await enc({ encryptionKeys: A.publicKey, wildcard: true }),
  'to-r-only.asc': await enc({ encryptionKeys: R.publicKey }),
  'plaintext.txt': text,
};
for (const [n, v] of Object.entries(files)) writeFileSync(`${out}/${n}`, v);
console.log(Object.keys(files).length, 'files');
