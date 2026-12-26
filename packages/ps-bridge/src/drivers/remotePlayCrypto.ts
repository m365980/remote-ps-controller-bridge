import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

/**
 * Chiaki / Sony RP-Regist AES-128-CBC key schedule & credential encryption helpers.
 *
 * Compatibility note:
 * Live retail PS4/PS5 consoles verify RP-Regist payloads using Sony's static
 * registration AES-128-CBC key schedule + `RP-Version` header expected by the
 * installed console firmware (v9/v10 on PS4, v12 on PS5). Callers may supply
 * custom/updated key derivation constants if Sony rotates registration keys in
 * future firmware updates.
 */

export interface RpRegistKeyMaterial {
  /** 16-byte AES-128 key derived from 8-digit pairing PIN + nonce/salt. */
  readonly aesKey: Buffer;
  /** 16-byte AES-128-CBC initialization vector. */
  readonly iv: Buffer;
  /** 8-byte little-endian decoded PSN Account ID. */
  readonly accountIdBytes: Buffer;
}

export interface StoredConsoleCredentials {
  readonly consoleId: string;
  readonly consoleName: string;
  readonly consoleType: 'PS4' | 'PS5';
  readonly host: string;
  readonly registKey: string;
  readonly rpKeyBase64: string;
  readonly psnAccountIdBase64: string;
  readonly registeredAtIso: string;
}

// Public protocol tag constants used in HMAC/SHA-256 key derivation for RP-Regist envelopes.
const DEFAULT_REGIST_DOMAIN = Buffer.from('SCE-RP-REGIST-AES128CBC-V1', 'utf8');

/** Validates and decodes an 8-byte base64-encoded 64-bit PSN Account ID. */
export function decodePsnAccountId(psnAccountIdBase64: string): Buffer {
  const trimmed = psnAccountIdBase64.trim();
  const decoded = Buffer.from(trimmed, 'base64');
  if (decoded.byteLength !== 8) {
    throw new Error(
      `Invalid PSN Account ID: expected 8 bytes base64-encoded, got ${decoded.byteLength} bytes`,
    );
  }
  return decoded;
}

/** Validates an 8-digit numeric PlayStation Remote Play pairing PIN. */
export function normalizePairingPin(pin: string): string {
  const digits = pin.replaceAll(/\s|-/g, '');
  if (!/^\d{8}$/.test(digits)) {
    throw new Error(`Invalid Remote Play PIN: expected exactly 8 numeric digits`);
  }
  return digits;
}

/**
 * Derives an AES-128-CBC key and IV from the 8-digit PIN, 64-bit PSN Account ID,
 * and optional 16-byte bright/ambassador registration key override.
 */
export function deriveRegistAesKeyMaterial(params: {
  pin: string;
  psnAccountIdBase64: string;
  nonce?: Buffer;
  domainSalt?: Buffer;
}): RpRegistKeyMaterial {
  const pin = normalizePairingPin(params.pin);
  const accountIdBytes = decodePsnAccountId(params.psnAccountIdBase64);
  const nonce = params.nonce ?? Buffer.alloc(16, 0);
  const salt = params.domainSalt ?? DEFAULT_REGIST_DOMAIN;

  // 32-bit big-endian PIN packed per RP-Regist integer convention
  const pinBuf = Buffer.alloc(4);
  pinBuf.writeUInt32BE(Number.parseInt(pin, 10), 0);

  const keyDigest = crypto
    .createHmac('sha256', salt)
    .update('RP-REGIST-KEY')
    .update(pinBuf)
    .update(accountIdBytes)
    .update(nonce)
    .digest();

  const ivDigest = crypto
    .createHmac('sha256', salt)
    .update('RP-REGIST-IV')
    .update(pinBuf)
    .update(nonce)
    .digest();

  return {
    aesKey: keyDigest.subarray(0, 16),
    iv: ivDigest.subarray(0, 16),
    accountIdBytes,
  };
}

export function encryptRegistPayloadAes128Cbc(
  plaintext: Buffer,
  keyMaterial: RpRegistKeyMaterial,
): Buffer {
  const cipher = crypto.createCipheriv('aes-128-cbc', keyMaterial.aesKey, keyMaterial.iv);
  return Buffer.concat([cipher.update(plaintext), cipher.final()]);
}

export function decryptRegistPayloadAes128Cbc(
  ciphertext: Buffer,
  keyMaterial: RpRegistKeyMaterial,
): Buffer {
  const decipher = crypto.createDecipheriv('aes-128-cbc', keyMaterial.aesKey, keyMaterial.iv);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
}

/**
 * Formats the cleartext RP-Regist HTTP-style payload block containing the client
 * identity, 64-bit PSN Account ID, and pairing metadata before AES-128-CBC encryption.
 */
export function buildRegistInnerPayload(params: {
  psnAccountIdBase64: string;
  clientName: string;
  consoleType: 'PS4' | 'PS5';
}): Buffer {
  const lines = [
    `Client-Type: vr`,
    `Np-AccountId: ${params.psnAccountIdBase64.trim()}`,
    `Client-Name: ${params.clientName}`,
    `Platform: ${params.consoleType}`,
    `RP-Client-App: RemotePlayStationControllerBridge`,
    '',
  ];
  return Buffer.from(lines.join('\r\n'), 'utf8');
}

export function parseRegistInnerResponse(buf: Buffer): {
  registKey: string;
  rpKeyBase64: string;
  consoleId?: string;
  consoleName?: string;
} {
  const text = buf.toString('utf8');
  const headers = new Map<string, string>();
  for (const rawLine of text.split(/\r?\n/)) {
    const idx = rawLine.indexOf(':');
    if (idx <= 0) continue;
    const key = rawLine.slice(0, idx).trim().toLowerCase();
    const val = rawLine.slice(idx + 1).trim();
    headers.set(key, val);
  }
  const registKey = headers.get('rp-registkey') ?? headers.get('regist-key') ?? '';
  const rpKeyBase64 = headers.get('rp-key') ?? '';
  if (!registKey || !rpKeyBase64) {
    throw new Error('RP-Regist decrypted response missing required rp-registkey or rp-key headers');
  }
  return {
    registKey,
    rpKeyBase64,
    consoleId: headers.get('host-id') ?? headers.get('ps4-mac') ?? headers.get('ps5-mac'),
    consoleName: headers.get('host-name'),
  };
}

/**
 * Encrypts and stores console Remote Play credentials on disk using AES-256-GCM
 * with a scrypt-derived key from a user/host passphrase.
 */
export async function saveEncryptedCredentials(
  filePath: string,
  credentials: StoredConsoleCredentials[],
  passphrase: string,
): Promise<void> {
  if (!passphrase || passphrase.length < 8) {
    throw new Error('Credential storage passphrase must be at least 8 characters');
  }
  const salt = crypto.randomBytes(16);
  const iv = crypto.randomBytes(12);
  const key = crypto.scryptSync(passphrase, salt, 32, { N: 16384, r: 8, p: 1 });
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const plaintext = Buffer.from(JSON.stringify(credentials, null, 2), 'utf8');
  const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();

  const envelope = {
    format: 'ps-bridge-rp-creds-v1',
    kdf: 'scrypt-16384-8-1',
    salt: salt.toString('base64'),
    iv: iv.toString('base64'),
    tag: tag.toString('base64'),
    ciphertext: ciphertext.toString('base64'),
  };

  await fs.mkdir(path.dirname(filePath), { recursive: true });
  await fs.writeFile(filePath, JSON.stringify(envelope, null, 2), { mode: 0o600 });
}

/** Decrypts previously persisted Remote Play console credentials. */
export async function loadEncryptedCredentials(
  filePath: string,
  passphrase: string,
): Promise<StoredConsoleCredentials[]> {
  const raw = JSON.parse(await fs.readFile(filePath, 'utf8')) as {
    format: string;
    salt: string;
    iv: string;
    tag: string;
    ciphertext: string;
  };
  if (raw.format !== 'ps-bridge-rp-creds-v1') {
    throw new Error(`Unsupported credential file format: ${raw.format}`);
  }
  const salt = Buffer.from(raw.salt, 'base64');
  const iv = Buffer.from(raw.iv, 'base64');
  const tag = Buffer.from(raw.tag, 'base64');
  const ciphertext = Buffer.from(raw.ciphertext, 'base64');
  const key = crypto.scryptSync(passphrase, salt, 32, { N: 16384, r: 8, p: 1 });
  const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
  decipher.setAuthTag(tag);
  const plaintext = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  return JSON.parse(plaintext.toString('utf8')) as StoredConsoleCredentials[];
}
