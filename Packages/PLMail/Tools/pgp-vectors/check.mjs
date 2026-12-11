// Opens with openpgp.js what PGPKit encrypted: run the interop suite with
// PGP_EXPORT_DIR=<dir>, then: node check.mjs ../../Tests/PGPKitTests/Fixtures <dir>
import * as openpgp from './openpgp.mjs';
import { readFileSync } from 'fs';
const F = process.argv[2], E = process.argv[3];
const key = async (n) => openpgp.decryptKey({ privateKey: await openpgp.readPrivateKey({ armoredKey: readFileSync(`${F}/${n}.private.asc`, 'utf8') }), passphrase: 'tok' });
const apub = await openpgp.readKey({ armoredKey: readFileSync(`${F}/a.public.asc`, 'utf8') });
const plain = readFileSync(`${F}/plaintext.txt`, 'utf8');
for (const n of ['a', 'b', 'r']) {
  const message = await openpgp.readMessage({ armoredMessage: readFileSync(`${E}/from-swift.asc`, 'utf8') });
  const { data, signatures } = await openpgp.decrypt({ message, decryptionKeys: await key(n), verificationKeys: apub, format: 'binary' });
  await signatures[0].verified;
  console.log(n, new TextDecoder().decode(data) === plain ? 'text ok' : 'TEXT MISMATCH', 'signature ok');
}
const hm = await openpgp.readMessage({ armoredMessage: readFileSync(`${E}/from-swift-hidden.asc`, 'utf8') });
const h = await openpgp.decrypt({ message: hm, decryptionKeys: await key('a'), format: 'binary' });
console.log('hidden', new TextDecoder().decode(h.data) === plain ? 'text ok' : 'TEXT MISMATCH');
