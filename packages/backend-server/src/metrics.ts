import type { RelayStats } from './signaling-relay/types.js';

export interface MetricsSnapshotInput {
  uptimeMs: number;
  dbDriver: 'sqlite' | 'postgres';
  dbHealthy: boolean;
  relay: RelayStats;
}

function escapeLabelValue(value: string): string {
  return value.replace(/\\/g, '\\\\').replace(/\n/g, '\\n').replace(/"/g, '\\"');
}

/**
 * Lightweight zero-dependency Prometheus v0.0.4 metrics registry.
 * Records ONLY aggregate operational counters/gauges (zero PII, tokens, or session IDs).
 */
export class MetricsRegistry {
  private readonly httpRequests = new Map<string, number>();

  public recordHttpRequest(method: string, statusCode: number): void {
    const safeMethod = method.toUpperCase();
    const safeStatus = String(statusCode);
    const key = `${safeMethod}|${safeStatus}`;
    this.httpRequests.set(key, (this.httpRequests.get(key) ?? 0) + 1);
  }

  public renderPrometheus(input: MetricsSnapshotInput): string {
    const lines: string[] = [];
    const { relay } = input;
    const totalDrops = relay.binaryDroppedInvalid + relay.binaryDroppedRateLimit;

    lines.push('# HELP ps_bridge_uptime_seconds Process uptime in seconds.');
    lines.push('# TYPE ps_bridge_uptime_seconds gauge');
    lines.push(`ps_bridge_uptime_seconds ${(input.uptimeMs / 1000).toFixed(3)}`);

    lines.push('# HELP ps_bridge_db_healthy Whether the configured database responds cleanly (1=yes, 0=no).');
    lines.push('# TYPE ps_bridge_db_healthy gauge');
    lines.push(`ps_bridge_db_healthy{driver="${escapeLabelValue(input.dbDriver)}"} ${input.dbHealthy ? 1 : 0}`);

    lines.push('# HELP ps_bridge_http_requests_total Total HTTP requests handled by method and status code.');
    lines.push('# TYPE ps_bridge_http_requests_total counter');
    const sortedKeys = Array.from(this.httpRequests.keys()).sort();
    for (const key of sortedKeys) {
      const [method, status] = key.split('|') as [string, string];
      const count = this.httpRequests.get(key) ?? 0;
      lines.push(
        `ps_bridge_http_requests_total{method="${escapeLabelValue(method)}",status="${escapeLabelValue(status)}"} ${count}`,
      );
    }

    lines.push('# HELP ps_bridge_ws_connections_active Current active WebSocket connections.');
    lines.push('# TYPE ps_bridge_ws_connections_active gauge');
    lines.push(`ps_bridge_ws_connections_active ${relay.connectedSockets}`);

    lines.push('# HELP ps_bridge_online_users Current distinct authenticated users connected via WebSocket.');
    lines.push('# TYPE ps_bridge_online_users gauge');
    lines.push(`ps_bridge_online_users ${relay.onlineUsers}`);

    lines.push('# HELP ps_bridge_sessions_active Current active signaling/relay session rooms.');
    lines.push('# TYPE ps_bridge_sessions_active gauge');
    lines.push(`ps_bridge_sessions_active ${relay.activeRooms}`);

    lines.push('# HELP ps_bridge_relay_binary_frames_forwarded_total Total opaque binary frames relayed between peers.');
    lines.push('# TYPE ps_bridge_relay_binary_frames_forwarded_total counter');
    lines.push(`ps_bridge_relay_binary_frames_forwarded_total ${relay.binaryRelayed}`);

    lines.push('# HELP ps_bridge_relay_binary_bytes_forwarded_total Total opaque binary bytes relayed between peers.');
    lines.push('# TYPE ps_bridge_relay_binary_bytes_forwarded_total counter');
    lines.push(`ps_bridge_relay_binary_bytes_forwarded_total ${relay.bytesRelayed}`);

    lines.push('# HELP ps_bridge_relay_binary_frames_dropped_total Total binary frames dropped by the relay.');
    lines.push('# TYPE ps_bridge_relay_binary_frames_dropped_total counter');
    lines.push(`ps_bridge_relay_binary_frames_dropped_total ${totalDrops}`);

    lines.push('# HELP ps_bridge_relay_invalid_frames_dropped_total Total malformed or out-of-bounds binary frames dropped.');
    lines.push('# TYPE ps_bridge_relay_invalid_frames_dropped_total counter');
    lines.push(`ps_bridge_relay_invalid_frames_dropped_total ${relay.binaryDroppedInvalid}`);

    lines.push('# HELP ps_bridge_relay_rate_limited_frames_dropped_total Total binary frames dropped by per-session rate limiter.');
    lines.push('# TYPE ps_bridge_relay_rate_limited_frames_dropped_total counter');
    lines.push(`ps_bridge_relay_rate_limited_frames_dropped_total ${relay.binaryDroppedRateLimit}`);

    return `${lines.join('\n')}\n`;
  }
}
