import dgram, { type RemoteInfo, type Socket } from 'node:dgram';
import type { BridgeInjectionPipeline } from '../pipeline/BridgeInjectionPipeline.js';

export interface DirectUdpTransportOptions {
  readonly host?: string;
  readonly port?: number;
  readonly pipeline: BridgeInjectionPipeline;
}

/**
 * Optional low-latency encrypted Direct UDP listener for LAN or direct P2P testing.
 * Forwards opaque binary datagrams directly into `BridgeInjectionPipeline` and
 * replies (KEY_EXCHANGE_ACK, PONG, RUMBLE_FEEDBACK) to the most recent peer endpoint.
 */
export class DirectUdpTransport {
  private readonly host: string;
  private readonly port: number;
  private readonly pipeline: BridgeInjectionPipeline;

  private socket: Socket | null = null;
  private lastPeer: { address: string; port: number } | null = null;
  private boundPort = 0;

  public constructor(options: DirectUdpTransportOptions) {
    this.host = options.host ?? '0.0.0.0';
    this.port = options.port ?? 0;
    this.pipeline = options.pipeline;
  }

  public async start(): Promise<{ host: string; port: number }> {
    if (this.socket) {
      return { host: this.host, port: this.boundPort };
    }
    const socket = dgram.createSocket('udp4');
    this.socket = socket;

    this.pipeline.setOutboundSender((datagram) => this.sendBinary(datagram));

    socket.on('message', (msg: Buffer, rinfo: RemoteInfo) => {
      this.lastPeer = { address: rinfo.address, port: rinfo.port };
      const bytes = new Uint8Array(msg.buffer, msg.byteOffset, msg.byteLength);
      this.pipeline.handleIncomingDatagram(bytes);
    });

    await new Promise<void>((resolve, reject) => {
      socket.once('error', reject);
      socket.bind(this.port, this.host, () => {
        socket.removeListener('error', reject);
        const addr = socket.address();
        this.boundPort = typeof addr === 'string' ? this.port : addr.port;
        resolve();
      });
    });

    return { host: this.host, port: this.boundPort };
  }

  public sendBinary(datagram: Uint8Array): boolean {
    if (!this.socket || !this.lastPeer) {
      return false;
    }
    this.socket.send(datagram, this.lastPeer.port, this.lastPeer.address);
    return true;
  }

  public getBoundPort(): number {
    return this.boundPort;
  }

  public async stop(): Promise<void> {
    const socket = this.socket;
    this.socket = null;
    this.lastPeer = null;
    if (socket) {
      await new Promise<void>((resolve) => socket.close(() => resolve()));
    }
  }
}
