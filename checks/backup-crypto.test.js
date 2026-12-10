import test from 'node:test';
import assert from 'node:assert/strict';
import { pbkdf2Sync, createCipheriv, createDecipheriv } from 'node:crypto';
import '../backup-crypto.js';

const { encryptBackup, decryptBackup, parseEncryptedBackup, MAX_ENCRYPTED_BACKUP_BYTES } = globalThis.LockedInBackupCrypto;
const password = ' exact 🔐 password e\u0301 ';
const text = '{"private":"A lesson finished. 📝"}';
const aad = Buffer.from('LOCKED IN encrypted backup v1', 'utf8');
function independentEnvelope() {
  const salt = Buffer.from('000102030405060708090a0b0c0d0e0f', 'hex');
  const iv = Buffer.from('101112131415161718191a1b', 'hex');
  const key = pbkdf2Sync(Buffer.from(password, 'utf8'), salt, 600000, 32, 'sha256');
  const cipher = createCipheriv('aes-256-gcm', key, iv); cipher.setAAD(aad);
  const ciphertext = Buffer.concat([cipher.update(text, 'utf8'), cipher.final(), cipher.getAuthTag()]);
  return { format: 'locked-in-encrypted-backup', version: 1, kdf: 'PBKDF2-SHA256', iterations: 600000, salt: salt.toString('base64'), iv: iv.toString('base64'), ciphertext: ciphertext.toString('base64') };
}

test('Web Crypto decrypts an independent AES-GCM envelope with exact UTF-8 password and AAD', async () => {
  const envelope = independentEnvelope();
  assert.equal(await decryptBackup(parseEncryptedBackup(JSON.stringify(envelope)), password), text);
  await assert.rejects(decryptBackup(envelope, password.trim()), /Could not unlock/);
  const corrupted = { ...envelope, ciphertext: Buffer.from(envelope.ciphertext, 'base64').map((byte, index) => index === 0 ? byte ^ 1 : byte).toString('base64') };
  await assert.rejects(decryptBackup(corrupted, password), /Could not unlock/);
});

test('encrypted exports use fresh salt/nonce and interoperate with an independent decryptor', async () => {
  const envelope = await encryptBackup(text, password), another = await encryptBackup(text, password);
  assert.deepEqual(Object.keys(envelope), ['format', 'version', 'kdf', 'iterations', 'salt', 'iv', 'ciphertext']);
  assert.equal(envelope.iterations, 600000);
  assert.equal(Buffer.from(envelope.salt, 'base64').length, 16); assert.equal(Buffer.from(envelope.iv, 'base64').length, 12);
  assert.notEqual(envelope.salt, another.salt); assert.notEqual(envelope.iv, another.iv);
  const key = pbkdf2Sync(Buffer.from(password), Buffer.from(envelope.salt, 'base64'), 600000, 32, 'sha256');
  const payload = Buffer.from(envelope.ciphertext, 'base64');
  const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(envelope.iv, 'base64'));
  decipher.setAAD(aad); decipher.setAuthTag(payload.subarray(-16));
  assert.equal(Buffer.concat([decipher.update(payload.subarray(0, -16)), decipher.final()]).toString('utf8'), text);
  assert.equal(JSON.stringify(envelope).includes('A lesson finished'), false);
});

test('security settings, lengths, encoding and password/file bounds reject malformed inputs', async () => {
  const envelope = independentEnvelope();
  for (const changed of [
    { ...envelope, iterations: 1 }, { ...envelope, iterations: 999999999 }, { ...envelope, version: 2 },
    { ...envelope, salt: 'AAAA' }, { ...envelope, iv: 'AAAAAAAAAAAAAA==' }, { ...envelope, ciphertext: '@@@@' },
    { ...envelope, ciphertext: 'AA==' }, { ...envelope, extra: true }, { ...envelope, kdf: 'SHA1' },
  ]) await assert.rejects(decryptBackup(changed, password));
  await assert.rejects(encryptBackup(text, 'too short'), /12 characters/);
  await assert.rejects(encryptBackup(text, ' '.repeat(12)), /more than spaces/);
  await assert.rejects(encryptBackup(text, '🔐'.repeat(257)), /1,024/);
  await assert.rejects(encryptBackup('x'.repeat(5 * 1024 * 1024 + 1), password), /5 MB/);
  assert.throws(() => parseEncryptedBackup(' '.repeat(MAX_ENCRYPTED_BACKUP_BYTES + 1)), /8 MB/);
});
