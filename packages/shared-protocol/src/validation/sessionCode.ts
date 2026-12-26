import { randomBytes } from 'node:crypto';
import { ProtocolErrorCode, ProtocolValidationError } from './errors.js';

/**
 * Crockford Base32 alphabet excluding ambiguous characters I, L, O, U.
 */
export const CROCKFORD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
export const SESSION_CODE_LENGTH = 6;

const STRICT_CODE_REGEX = /^[0-9A-HJKMNP-TV-Z]+$/;

/**
 * Generate a cryptographically random Crockford Base32 session code.
 * Because alphabet length is 32 (divides 256 evenly), `byte & 0x1F` is strictly unbiased.
 */
export function generateSessionCode(length = SESSION_CODE_LENGTH): string {
  if (!Number.isInteger(length) || length < 1 || length > 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SESSION_CODE,
      'Session code length must be in [1, 32]',
      `got ${length}`,
    );
  }
  const bytes = randomBytes(length);
  let code = '';
  for (let i = 0; i < length; i++) {
    const idx = (bytes[i] ?? 0) & 0x1f;
    code += CROCKFORD_ALPHABET[idx] ?? '0';
  }
  return code;
}

/**
 * Normalize a user-entered Crockford Base32 session code:
 * - Strips whitespace and hyphens
 * - Converts to uppercase
 * - Optionally maps Crockford ambiguous inputs (O -> 0, I/L -> 1)
 */
export function normalizeSessionCode(
  raw: string,
  options?: { mapAmbiguous?: boolean },
): string {
  const cleaned = raw.replace(/[\s-]+/g, '').toUpperCase();
  if (options?.mapAmbiguous === false) {
    return cleaned;
  }
  return cleaned.replace(/O/g, '0').replace(/[IL]/g, '1');
}

/**
 * Strictly validate that a session code matches length and contains only
 * canonical Crockford Base32 characters (excludes I, L, O, U).
 */
export function isValidSessionCode(
  code: string,
  length = SESSION_CODE_LENGTH,
): boolean {
  return code.length === length && STRICT_CODE_REGEX.test(code);
}

/**
 * Normalize and validate a session code, throwing ProtocolValidationError if invalid.
 */
export function assertValidSessionCode(
  raw: string,
  length = SESSION_CODE_LENGTH,
  options?: { mapAmbiguous?: boolean },
): string {
  const normalized = normalizeSessionCode(raw, options);
  if (!isValidSessionCode(normalized, length)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SESSION_CODE,
      `Session code must be ${length} valid Crockford Base32 characters (excluding I, L, O, U)`,
      `got "${raw}"`,
    );
  }
  return normalized;
}
