import type { RoomRole, TransportMode } from '../types.js';

export type ClientControlMessage =
  | {
      type: 'join_room';
      sessionId: string;
      ticket?: string;
    }
  | {
      type: 'leave_room';
      sessionId?: string;
    }
  | {
      type: 'webrtc_offer';
      sessionId: string;
      sdp: unknown;
    }
  | {
      type: 'webrtc_answer';
      sessionId: string;
      sdp: unknown;
    }
  | {
      type: 'ice_candidate';
      sessionId: string;
      candidate: unknown;
    }
  | {
      type: 'transport_mode';
      sessionId: string;
      mode: TransportMode;
    }
  | {
      type: 'session_invite_ack';
      sessionId: string;
      accepted: boolean;
    }
  | {
      type: 'presence_ping';
      clientTs?: number;
    };

export interface ServerErrorMessage {
  type: 'error';
  code: string;
  message: string;
  requestType?: string;
}

export interface RelayStats {
  activeRooms: number;
  connectedSockets: number;
  onlineUsers: number;
  binaryRelayed: number;
  binaryDroppedInvalid: number;
  binaryDroppedRateLimit: number;
  bytesRelayed: number;
}

export interface PeerSocketMetadata {
  connectionId: string;
  userId: string;
  username: string;
  roomId: string | null;
  role: RoomRole | null;
}
