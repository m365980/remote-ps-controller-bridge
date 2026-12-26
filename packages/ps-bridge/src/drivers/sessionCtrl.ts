import crypto from 'node:crypto';
import http from 'node:http';

/**
 * Remote Play `/sce/rp/session/ctrl` HTTP/TCP 9295 request/response builders,
 * `RP-Version` negotiation helpers (PS4 vs PS5), and ECDH P-256 ephemeral
 * key-share / nonce framing.
 *
 * Firmware verification boundary note:
 * Live retail PS4/PS5 consoles verify `RP-Auth` HMAC tags using the console-issued
 * `rpKey` and firmware-matched `RP-Version` (`10.0` on PS4 FW 8.0+, `12.0` on PS5)
 * before completing ECDH session establishment. This module implements genuine
 * RFC/Web-standard `prime256v1` (secp256r1) ECDH key generation and header framing
 * without fabricating PSN authentication success.
 */

export const RP_SESSION_CTRL_PATH = '/sce/rp/session/ctrl';
export const RP_VERSION_PS4_DEFAULT = '10.0';
export const RP_VERSION_PS5_DEFAULT = '12.0';

export interface NegotiatedRpVersion {
  readonly consoleType: 'PS4' | 'PS5';
  readonly rpVersion: string;
  readonly takionVersion: 9 | 10 | 12;
  readonly supportsAdaptiveTriggers: boolean;
}

export interface SessionCtrlKeyShare {
  readonly ecdhPublicKeyBase64: string;
  readonly clientNonceBase64: string;
  readonly computeSharedSecret: (peerPublicKeyBase64: string) => Buffer;
}

export interface SessionCtrlRequestHeaders {
  readonly 'Host': string;
  readonly 'User-Agent': string;
  readonly 'RP-Version': string;
  readonly 'RP-RegistKey': string;
  readonly 'RP-Auth': string;
  readonly 'RP-ClientType': string;
  readonly 'RP-Ecdh-Pub'?: string;
  readonly 'RP-Nonce'?: string;
}

export interface SessionCtrlResponse {
  readonly statusCode: number;
  readonly rpVersion: string | null;
  readonly sessionId: string | null;
  readonly serverNonceBase64: string | null;
  readonly serverEcdhPubBase64: string | null;
  readonly applicationReason: string | null;
  readonly headers: Record<string, string>;
}

/** Negotiates `RP-Version` and Takion version for PS4 vs PS5 targets. */
export function negotiateRpVersion(
  consoleType: 'PS4' | 'PS5',
  requestedVersion?: string,
): NegotiatedRpVersion {
  if (consoleType === 'PS5') {
    const rpVersion = requestedVersion ?? RP_VERSION_PS5_DEFAULT;
    return {
      consoleType: 'PS5',
      rpVersion,
      takionVersion: 12,
      supportsAdaptiveTriggers: true,
    };
  }
  const rpVersion = requestedVersion ?? RP_VERSION_PS4_DEFAULT;
  const major = Number.parseInt(rpVersion.split('.')[0] ?? '10', 10);
  return {
    consoleType: 'PS4',
    rpVersion,
    takionVersion: major <= 9 ? 9 : 10,
    supportsAdaptiveTriggers: false,
  };
}

/** Generates an ephemeral ECDH `prime256v1` (secp256r1) key share + 16-byte nonce. */
export function createSessionCtrlKeyShare(): SessionCtrlKeyShare {
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.generateKeys();
  const clientNonce = crypto.randomBytes(16);

  return {
    ecdhPublicKeyBase64: ecdh.getPublicKey('base64'),
    clientNonceBase64: clientNonce.toString('base64'),
    computeSharedSecret(peerPublicKeyBase64: string): Buffer {
      const peerPub = Buffer.from(peerPublicKeyBase64.trim(), 'base64');
      return ecdh.computeSecret(peerPub);
    },
  };
}

/** Computes the HMAC-SHA256 `RP-Auth` challenge header using `rpKey` + nonce. */
export function computeRpAuthHeader(params: {
  rpKeyBase64: string;
  registKey: string;
  nonceBase64: string;
  rpVersion: string;
}): string {
  const rpKey = Buffer.from(params.rpKeyBase64.trim(), 'base64');
  const nonce = Buffer.from(params.nonceBase64.trim(), 'base64');
  return crypto
    .createHmac('sha256', rpKey)
    .update(params.registKey)
    .update(params.rpVersion)
    .update(nonce)
    .digest('base64');
}

/** Builds HTTP headers for `GET /sce/rp/session/ctrl` over TCP 9295. */
export function buildSessionCtrlHeaders(params: {
  host: string;
  port?: number;
  consoleType: 'PS4' | 'PS5';
  registKey: string;
  rpKeyBase64: string;
  rpVersion?: string;
  keyShare?: SessionCtrlKeyShare;
  nonceBase64?: string;
}): SessionCtrlRequestHeaders {
  const port = params.port ?? 9295;
  const negotiated = negotiateRpVersion(params.consoleType, params.rpVersion);
  const nonceBase64 =
    params.nonceBase64 ??
    params.keyShare?.clientNonceBase64 ??
    crypto.randomBytes(16).toString('base64');
  const rpAuth = computeRpAuthHeader({
    rpKeyBase64: params.rpKeyBase64,
    registKey: params.registKey,
    nonceBase64,
    rpVersion: negotiated.rpVersion,
  });

  const base: SessionCtrlRequestHeaders = {
    'Host': `${params.host}:${port}`,
    'User-Agent': 'remoteplay Windows',
    'RP-Version': negotiated.rpVersion,
    'RP-RegistKey': params.registKey,
    'RP-Auth': rpAuth,
    'RP-ClientType': 'vr',
    'RP-Nonce': nonceBase64,
    ...(params.keyShare ? { 'RP-Ecdh-Pub': params.keyShare.ecdhPublicKeyBase64 } : {}),
  };
  return base;
}

/** Parses `/sce/rp/session/ctrl` HTTP response headers into a typed summary. */
export function parseSessionCtrlResponse(
  statusCode: number,
  rawHeaders: http.IncomingHttpHeaders,
): SessionCtrlResponse {
  const headers: Record<string, string> = {};
  for (const [k, v] of Object.entries(rawHeaders)) {
    if (typeof v === 'string') headers[k.toLowerCase()] = v;
    else if (Array.isArray(v) && v.length > 0) headers[k.toLowerCase()] = v.join(', ');
  }

  return {
    statusCode,
    rpVersion: headers['rp-version'] ?? null,
    sessionId: headers['rp-session-id'] ?? headers['rp-streamingtype'] ?? null,
    serverNonceBase64: headers['rp-nonce'] ?? null,
    serverEcdhPubBase64: headers['rp-ecdh-pub'] ?? null,
    applicationReason: headers['rp-application-reason'] ?? null,
    headers,
  };
}

/** Sends a real `GET /sce/rp/session/ctrl` request over TCP 9295. */
export async function requestSessionCtrl(params: {
  host: string;
  port?: number;
  consoleType: 'PS4' | 'PS5';
  registKey: string;
  rpKeyBase64: string;
  rpVersion?: string;
  keyShare?: SessionCtrlKeyShare;
  timeoutMs?: number;
}): Promise<SessionCtrlResponse> {
  const port = params.port ?? 9295;
  const headers = buildSessionCtrlHeaders(params);

  return new Promise<SessionCtrlResponse>((resolve, reject) => {
    const req = http.request(
      {
        hostname: params.host,
        port,
        path: RP_SESSION_CTRL_PATH,
        method: 'GET',
        timeout: params.timeoutMs ?? 4000,
        headers: { ...headers },
      },
      (res) => {
        res.resume();
        res.on('end', () => {
          resolve(parseSessionCtrlResponse(res.statusCode ?? 0, res.headers));
        });
      },
    );

    req.on('timeout', () => {
      req.destroy(new Error(`session/ctrl timed out after ${params.timeoutMs ?? 4000}ms`));
    });
    req.on('error', reject);
    req.end();
  });
}
