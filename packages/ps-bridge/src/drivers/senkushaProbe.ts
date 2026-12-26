import dgram, { type Socket } from 'node:dgram';
import { performance } from 'node:perf_hooks';

/**
 * Senkusha UDP 9297 RTT & MTU probe framing (mirroring Chiaki senkusha.c).
 *
 * Packet header (8 bytes):
 *   [0..1] uint16 BE magic = 0x534B ("SK")
 *   [2]    uint8  version = 0x01
 *   [3]    uint8  packetType (0x01 HELLO, 0x02 PING, 0x03 PONG, 0x04 MTU_PROBE, 0x05 MTU_ACK, 0x0F DISCONNECT)
 *   [4..7] uint32 BE sequenceOrSize
 */

export const SENKUSHA_MAGIC = 0x534b;
export const SENKUSHA_VERSION = 0x01;
export const SENKUSHA_HEADER_SIZE = 8;

export const SenkushaPacketType = {
  HELLO: 0x01,
  PING: 0x02,
  PONG: 0x03,
  MTU_PROBE: 0x04,
  MTU_ACK: 0x05,
  DISCONNECT: 0x0f,
} as const;
export type SenkushaPacketTypeValue =
  (typeof SenkushaPacketType)[keyof typeof SenkushaPacketType];

export interface SenkushaHeader {
  readonly packetType: SenkushaPacketTypeValue;
  readonly sequence: number;
  readonly payloadLength: number;
}

export interface SenkushaProbeResult {
  readonly reachable: boolean;
  readonly rttMs: number | null;
  readonly minRttMs: number | null;
  readonly maxRttMs: number | null;
  readonly probedMtuBytes: number;
  readonly pingResponses: number;
  readonly pingAttempts: number;
}

export function encodeSenkushaPacket(
  packetType: SenkushaPacketTypeValue,
  sequence: number,
  payload?: Uint8Array,
): Buffer {
  const payloadLen = payload?.byteLength ?? 0;
  const buf = Buffer.allocUnsafe(SENKUSHA_HEADER_SIZE + payloadLen);
  buf.writeUInt16BE(SENKUSHA_MAGIC, 0);
  buf[2] = SENKUSHA_VERSION;
  buf[3] = packetType;
  buf.writeUInt32BE(sequence >>> 0, 4);
  if (payload && payloadLen > 0) {
    buf.set(payload, SENKUSHA_HEADER_SIZE);
  }
  return buf;
}

export function decodeSenkushaPacket(buf: Uint8Array): SenkushaHeader | null {
  if (buf.byteLength < SENKUSHA_HEADER_SIZE) return null;
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  if (view.getUint16(0, false) !== SENKUSHA_MAGIC) return null;
  if (buf[2] !== SENKUSHA_VERSION) return null;
  return {
    packetType: buf[3]! as SenkushaPacketTypeValue,
    sequence: view.getUint32(4, false),
    payloadLength: buf.byteLength - SENKUSHA_HEADER_SIZE,
  };
}

export function buildSenkushaHello(clientVersion = 1): Buffer {
  const payload = Buffer.alloc(4);
  payload.writeUInt32BE(clientVersion >>> 0, 0);
  return encodeSenkushaPacket(SenkushaPacketType.HELLO, 0, payload);
}

export function buildSenkushaPing(seq: number, sentAtUs = BigInt(Math.round(performance.now() * 1000))): Buffer {
  const payload = Buffer.alloc(8);
  payload.writeBigUInt64BE(sentAtUs, 0);
  return encodeSenkushaPacket(SenkushaPacketType.PING, seq, payload);
}

export function buildSenkushaPong(seq: number, echoedTimestamp?: Uint8Array): Buffer {
  return encodeSenkushaPacket(SenkushaPacketType.PONG, seq, echoedTimestamp);
}

export function buildSenkushaMtuProbe(seq: number, targetPayloadBytes: number): Buffer {
  const size = Math.max(0, Math.min(1460, Math.trunc(targetPayloadBytes)));
  const payload = Buffer.alloc(size, 0xa5);
  return encodeSenkushaPacket(SenkushaPacketType.MTU_PROBE, seq, payload);
}

export function buildSenkushaDisconnect(seq: number): Buffer {
  return encodeSenkushaPacket(SenkushaPacketType.DISCONNECT, seq);
}

/**
 * Executes a Senkusha UDP 9297 HELLO -> PING/PONG RTT -> MTU_PROBE -> DISCONNECT
 * measurement exchange against a target console or loopback responder.
 */
export async function runSenkushaProbe(params: {
  host: string;
  port?: number;
  pingCount?: number;
  mtuCandidates?: readonly number[];
  timeoutMs?: number;
}): Promise<SenkushaProbeResult> {
  const port = params.port ?? 9297;
  const pingCount = Math.max(1, params.pingCount ?? 3);
  const timeoutMs = params.timeoutMs ?? 600;
  const mtuCandidates = params.mtuCandidates ?? [1400, 1200, 1024];

  const socket: Socket = dgram.createSocket('udp4');
  await new Promise<void>((resolve, reject) => {
    socket.once('error', reject);
    socket.bind(0, () => {
      socket.removeListener('error', reject);
      resolve();
    });
  });

  const waitFor = (
    expectedType: SenkushaPacketTypeValue,
    expectedSeq: number,
    waitMs: number,
  ): Promise<{ header: SenkushaHeader; raw: Buffer } | null> =>
    new Promise((resolve) => {
      const timer = setTimeout(() => {
        socket.removeListener('message', onMsg);
        resolve(null);
      }, waitMs);

      const onMsg = (msg: Buffer): void => {
        const hdr = decodeSenkushaPacket(msg);
        if (hdr && hdr.packetType === expectedType && hdr.sequence === expectedSeq) {
          clearTimeout(timer);
          socket.removeListener('message', onMsg);
          resolve({ header: hdr, raw: msg });
        }
      };

      socket.on('message', onMsg);
    });

  try {
    let seq = 1;
    const helloPkt = buildSenkushaHello(1);
    const helloWait = waitFor(SenkushaPacketType.HELLO, 0, timeoutMs);
    socket.send(helloPkt, port, params.host);
    const helloResp = await helloWait;
    if (!helloResp) {
      return {
        reachable: false,
        rttMs: null,
        minRttMs: null,
        maxRttMs: null,
        probedMtuBytes: 0,
        pingResponses: 0,
        pingAttempts: pingCount,
      };
    }

    const rtts: number[] = [];
    for (let i = 0; i < pingCount; i += 1) {
      const currentSeq = seq++;
      const t0 = performance.now();
      const pongWait = waitFor(SenkushaPacketType.PONG, currentSeq, timeoutMs);
      socket.send(buildSenkushaPing(currentSeq), port, params.host);
      const pong = await pongWait;
      if (pong) {
        rtts.push(performance.now() - t0);
      }
    }

    let probedMtuBytes = 576; // IPv4 safe minimum fallback
    const sortedCandidates = [...mtuCandidates].sort((a, b) => b - a);
    for (const candidate of sortedCandidates) {
      const currentSeq = seq++;
      const ackWait = waitFor(SenkushaPacketType.MTU_ACK, currentSeq, Math.min(timeoutMs, 300));
      socket.send(buildSenkushaMtuProbe(currentSeq, candidate), port, params.host);
      const ack = await ackWait;
      if (ack) {
        probedMtuBytes = candidate + SENKUSHA_HEADER_SIZE;
        break;
      }
    }

    // Flush clean disconnect before closing UDP socket
    await new Promise<void>((resolve) => {
      socket.send(buildSenkushaDisconnect(seq), port, params.host, () => resolve());
    });

    const avgRtt = rtts.length > 0 ? rtts.reduce((a, b) => a + b, 0) / rtts.length : null;
    const minRtt = rtts.length > 0 ? Math.min(...rtts) : null;
    const maxRtt = rtts.length > 0 ? Math.max(...rtts) : null;

    return {
      reachable: true,
      rttMs: avgRtt,
      minRttMs: minRtt,
      maxRttMs: maxRtt,
      probedMtuBytes,
      pingResponses: rtts.length,
      pingAttempts: pingCount,
    };
  } finally {
    await new Promise<void>((resolve) => socket.close(() => resolve()));
  }
}
