// Versioned, local-only backup encryption. The password never leaves this process.
(() => {
  'use strict';
  const MAX_ENCRYPTED_BACKUP_BYTES = 8 * 1024 * 1024;
  const MAX_PLAINTEXT_BYTES = 5 * 1024 * 1024;
  const ITERATIONS = 600000;
  const FORMAT = 'locked-in-encrypted-backup';
  const encoder = new TextEncoder();
  const aad = encoder.encode('LOCKED IN encrypted backup v1');
  const fail = (message) => { throw new Error(message); };
  const toBase64 = (bytes) => {
    let binary = '';
    for (let start = 0; start < bytes.length; start += 32768) binary += String.fromCharCode(...bytes.subarray(start, start + 32768));
    return btoa(binary);
  };
  function fromBase64(value, name) {
    if (typeof value !== 'string' || !value.length || value.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) fail(`Invalid encrypted backup ${name}.`);
    let binary;
    try { binary = atob(value); } catch { fail(`Invalid encrypted backup ${name}.`); }
    const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
    if (toBase64(bytes) !== value) fail(`Invalid encrypted backup ${name}.`);
    return bytes;
  }
  function validateEnvelope(value) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('Invalid encrypted backup.');
    const keys = ['format', 'version', 'kdf', 'iterations', 'salt', 'iv', 'ciphertext'];
    if (Object.keys(value).length !== keys.length || keys.some((key) => !Object.hasOwn(value, key))) fail('Invalid encrypted backup fields.');
    if (value.format !== FORMAT || value.version !== 1 || value.kdf !== 'PBKDF2-SHA256' || value.iterations !== ITERATIONS) fail('Unsupported encrypted backup format or security settings.');
    if (typeof value.ciphertext !== 'string' || value.ciphertext.length > MAX_ENCRYPTED_BACKUP_BYTES) fail('Encrypted backup is too large.');
    if (typeof value.salt !== 'string' || value.salt.length !== 24 || typeof value.iv !== 'string' || value.iv.length !== 16) fail('Invalid encrypted backup salt or nonce length.');
    const salt = fromBase64(value.salt, 'salt'), iv = fromBase64(value.iv, 'nonce');
    if (salt.length !== 16 || iv.length !== 12) fail('Invalid encrypted backup salt or nonce length.');
    const ciphertext = fromBase64(value.ciphertext, 'ciphertext');
    if (ciphertext.length < 16 || ciphertext.length > MAX_PLAINTEXT_BYTES + 16) fail('Encrypted backup content is too large or incomplete.');
    return { salt, iv, ciphertext };
  }
  function parseEncryptedBackup(text) {
    if (typeof text !== 'string' || text.length > MAX_ENCRYPTED_BACKUP_BYTES || encoder.encode(text).length > MAX_ENCRYPTED_BACKUP_BYTES) fail('Encrypted backup files must be 8 MB or smaller.');
    let value;
    try { value = JSON.parse(text); } catch { fail('Invalid encrypted backup JSON.'); }
    validateEnvelope(value);
    return value;
  }
  function passwordBytes(password, creating) {
    if (typeof password !== 'string' || !password.length) fail('Enter your backup password.');
    if (creating && !password.trim()) fail('Choose a password containing more than spaces.');
    const bytes = encoder.encode(password);
    if (bytes.length > 1024) fail('Use a password within 1,024 UTF-8 bytes.');
    if (creating && [...password].length < 12) fail('Choose a password with at least 12 characters.');
    return bytes;
  }
  async function keyFor(password, salt, creating) {
    if (!globalThis.crypto?.subtle) fail('Backup encryption requires Web Crypto. Use the desktop app, HTTPS, or localhost.');
    const bytes = passwordBytes(password, creating);
    try {
      const material = await crypto.subtle.importKey('raw', bytes, 'PBKDF2', false, ['deriveKey']);
      return await crypto.subtle.deriveKey({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: ITERATIONS }, material, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
    } finally { bytes.fill(0); }
  }
  async function encryptBackup(plaintext, password) {
    if (typeof plaintext !== 'string') fail('Backup content must be text.');
    const bytes = encoder.encode(plaintext);
    if (bytes.length > MAX_PLAINTEXT_BYTES) fail('This backup exceeds the 5 MB encrypted-content limit. Use the explicit plaintext recovery option to preserve a larger copy.');
    passwordBytes(password, true).fill(0);
    if (!globalThis.crypto?.subtle) fail('Backup encryption requires Web Crypto. Use the desktop app, HTTPS, or localhost.');
    const salt = crypto.getRandomValues(new Uint8Array(16)), iv = crypto.getRandomValues(new Uint8Array(12));
    try {
      const key = await keyFor(password, salt, true);
      const ciphertext = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad, tagLength: 128 }, key, bytes);
      return { format: FORMAT, version: 1, kdf: 'PBKDF2-SHA256', iterations: ITERATIONS, salt: toBase64(salt), iv: toBase64(iv), ciphertext: toBase64(new Uint8Array(ciphertext)) };
    } finally { bytes.fill(0); }
  }
  async function decryptBackup(envelope, password) {
    const { salt, iv, ciphertext } = validateEnvelope(envelope);
    const key = await keyFor(password, salt, false);
    let plaintext;
    try { plaintext = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv, additionalData: aad, tagLength: 128 }, key, ciphertext)); }
    catch { fail('Could not unlock this backup. Check the password; the file may also have changed. Nothing was imported.'); }
    try { return new TextDecoder('utf-8', { fatal: true }).decode(plaintext); }
    catch { fail('The unlocked backup does not contain valid text.'); }
    finally { plaintext.fill(0); }
  }
  globalThis.LockedInBackupCrypto = Object.freeze({ MAX_ENCRYPTED_BACKUP_BYTES, parseEncryptedBackup, encryptBackup, decryptBackup });
})();
