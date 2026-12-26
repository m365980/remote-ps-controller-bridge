import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { WebSocket, type RawData } from 'ws';
import { createBackendServer, type BackendServerInstance } from '../src/server.js';
import type { BackendServerConfig } from '../src/config.js';

export interface TestServerContext {
  instance: BackendServerInstance;
  httpUrl: string;
  wsUrl: string;
  tempDir: string;
  sqlitePath: string;
  cleanup(): Promise<void>;
}

export async function startTestServer(
  overrides: Partial<BackendServerConfig> = {},
): Promise<TestServerContext> {
  const tempDir = mkdtempSync(join(tmpdir(), 'ps-bridge-backend-test-'));
  const sqlitePath = join(tempDir, 'test.sqlite');
  const instance = createBackendServer({
    host: '127.0.0.1',
    port: 0,
    sqlitePath,
    jwtSecret: 'test-jwt-secret-key-at-least-32-chars-long!',
    logger: () => {},
    ...overrides,
  });
  const info = await instance.listen();
  return {
    instance,
    httpUrl: info.httpUrl,
    wsUrl: info.wsUrl,
    tempDir,
    sqlitePath,
    cleanup: async () => {
      await instance.close();
      rmSync(tempDir, { recursive: true, force: true });
    },
  };
}

export interface HttpJsonResponse<T = any> {
  status: number;
  headers: Headers;
  body: T;
}

export async function httpJson<T = any>(
  baseUrl: string,
  path: string,
  options: {
    method?: string;
    token?: string;
    body?: unknown;
    headers?: Record<string, string>;
  } = {},
): Promise<HttpJsonResponse<T>> {
  const headers: Record<string, string> = {
    ...(options.headers ?? {}),
  };
  if (options.token) {
    headers['Authorization'] = `Bearer ${options.token}`;
  }
  let body: string | undefined;
  if (options.body !== undefined) {
    headers['Content-Type'] = 'application/json';
    body = JSON.stringify(options.body);
  }
  const res = await fetch(`${baseUrl}${path}`, {
    method: options.method ?? 'GET',
    headers,
    body,
  });
  const text = await res.text();
  const parsed = text.length > 0 ? (JSON.parse(text) as T) : (null as T);
  return {
    status: res.status,
    headers: res.headers,
    body: parsed,
  };
}

export async function registerUser(
  baseUrl: string,
  username: string,
  email: string,
  password = 'StrongPassword123!',
  displayName?: string,
): Promise<{
  user: { id: string; username: string; email: string; displayName: string };
  accessToken: string;
  refreshToken: string;
}> {
  const res = await httpJson(baseUrl, '/api/v1/auth/register', {
    method: 'POST',
    body: { username, email, password, displayName },
  });
  if (res.status !== 201) {
    throw new Error(`registerUser(${username}) failed with ${res.status}: ${JSON.stringify(res.body)}`);
  }
  return {
    user: res.body.user,
    accessToken: res.body.tokens.accessToken,
    refreshToken: res.body.tokens.refreshToken,
  };
}

export class TestWsClient {
  public readonly ws: WebSocket;
  private readonly jsonQueue: Array<Record<string, unknown>> = [];
  private readonly binaryQueue: Buffer[] = [];
  private readonly jsonWaiters: Array<{
    predicate: (msg: Record<string, unknown>) => boolean;
    resolve: (msg: Record<string, unknown>) => void;
    reject: (err: Error) => void;
    timer: NodeJS.Timeout;
  }> = [];
  private readonly binaryWaiters: Array<{
    resolve: (buf: Buffer) => void;
    reject: (err: Error) => void;
    timer: NodeJS.Timeout;
  }> = [];

  private constructor(ws: WebSocket) {
    this.ws = ws;
    ws.on('message', (data: RawData, isBinary: boolean) => {
      const buf = Buffer.isBuffer(data)
        ? data
        : Array.isArray(data)
          ? Buffer.concat(data)
          : Buffer.from(data);
      if (isBinary) {
        const waiter = this.binaryWaiters.shift();
        if (waiter) {
          clearTimeout(waiter.timer);
          waiter.resolve(buf);
        } else {
          this.binaryQueue.push(buf);
        }
      } else {
        const msg = JSON.parse(buf.toString('utf8')) as Record<string, unknown>;
        const idx = this.jsonWaiters.findIndex((w) => w.predicate(msg));
        if (idx >= 0) {
          const waiter = this.jsonWaiters.splice(idx, 1)[0]!;
          clearTimeout(waiter.timer);
          waiter.resolve(msg);
        } else {
          this.jsonQueue.push(msg);
        }
      }
    });
  }

  public static connect(wsUrl: string, token: string): Promise<TestWsClient> {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(`${wsUrl}?token=${encodeURIComponent(token)}`, {
        perMessageDeflate: false,
      });
      const onError = (err: Error): void => {
        ws.removeListener('open', onOpen);
        reject(err);
      };
      const onOpen = (): void => {
        ws.removeListener('error', onError);
        resolve(new TestWsClient(ws));
      };
      ws.once('error', onError);
      ws.once('open', onOpen);
    });
  }

  public sendJson(payload: Record<string, unknown>): void {
    this.ws.send(JSON.stringify(payload), { binary: false });
  }

  public sendBinary(buf: Buffer | Uint8Array): void {
    this.ws.send(buf, { binary: true, compress: false });
  }

  public waitForJson(
    predicate: (msg: Record<string, unknown>) => boolean,
    timeoutMs = 2000,
  ): Promise<Record<string, unknown>> {
    const idx = this.jsonQueue.findIndex(predicate);
    if (idx >= 0) {
      return Promise.resolve(this.jsonQueue.splice(idx, 1)[0]!);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const pos = this.jsonWaiters.findIndex((w) => w.timer === timer);
        if (pos >= 0) this.jsonWaiters.splice(pos, 1);
        reject(new Error(`Timed out after ${timeoutMs}ms waiting for matching JSON WS message`));
      }, timeoutMs);
      this.jsonWaiters.push({ predicate, resolve, reject, timer });
    });
  }

  public waitForBinary(timeoutMs = 2000): Promise<Buffer> {
    const existing = this.binaryQueue.shift();
    if (existing) {
      return Promise.resolve(existing);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const pos = this.binaryWaiters.findIndex((w) => w.timer === timer);
        if (pos >= 0) this.binaryWaiters.splice(pos, 1);
        reject(new Error(`Timed out after ${timeoutMs}ms waiting for binary WS frame`));
      }, timeoutMs);
      this.binaryWaiters.push({ resolve, reject, timer });
    });
  }

  public close(): Promise<void> {
    return new Promise((resolve) => {
      if (this.ws.readyState === WebSocket.CLOSED) {
        resolve();
        return;
      }
      this.ws.once('close', () => resolve());
      this.ws.close();
    });
  }
}
