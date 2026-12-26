// Canonical wire protocol constants matching docs/02-system-architecture-and-mvp.md §3
// and packages/shared-protocol/src/frames/constants.ts.

const int kMagicInput = 0x5053; // "PS" in little-endian
const int kMagicEnvelope = 0x4550; // "PE" in little-endian
const int kProtocolVersion = 0x01;

abstract final class MsgType {
  static const int inputFrame = 0x01;
  static const int inputKeepalive = 0x02;
  static const int ping = 0x10;
  static const int pong = 0x11;
  static const int keyExchangeInit = 0x20;
  static const int keyExchangeAck = 0x21;
  static const int rumbleFeedback = 0x30;
  static const int sessionClose = 0x3f;

  static const Set<int> valid = {
    inputFrame,
    inputKeepalive,
    ping,
    pong,
    keyExchangeInit,
    keyExchangeAck,
    rumbleFeedback,
    sessionClose,
  };
}

abstract final class CipherSuite {
  static const int chacha20Poly1305 = 0x01;
  static const int aes256Gcm = 0x02;

  static const Set<int> valid = {chacha20Poly1305, aes256Gcm};

  static String displayName(int suite) => switch (suite) {
    chacha20Poly1305 => 'ChaCha20-Poly1305',
    aes256Gcm => 'AES-256-GCM',
    _ => 'Unknown (0x${suite.toRadixString(16)})',
  };
}

abstract final class CipherCapability {
  static const int chacha20Poly1305 = 0x01;
  static const int aes256Gcm = 0x02;
  static const int all = chacha20Poly1305 | aes256Gcm;
}

abstract final class ControllerType {
  static const int ds4V1 = 0x01;
  static const int ds4V2 = 0x02;
  static const int dualSense = 0x03;
  static const int dualSenseEdge = 0x04;
  static const int genericTest = 0x0f;

  static const Set<int> valid = {
    ds4V1,
    ds4V2,
    dualSense,
    dualSenseEdge,
    genericTest,
  };

  static String displayName(int type) => switch (type) {
    ds4V1 => 'DualShock 4 v1',
    ds4V2 => 'DualShock 4 v2',
    dualSense => 'DualSense',
    dualSenseEdge => 'DualSense Edge',
    genericTest => 'Virtual Test Pad',
    _ => 'Unknown',
  };
}

abstract final class PsButtons {
  static const int dpadUp = 0x00000001;
  static const int dpadDown = 0x00000002;
  static const int dpadLeft = 0x00000004;
  static const int dpadRight = 0x00000008;
  static const int cross = 0x00000010;
  static const int circle = 0x00000020;
  static const int square = 0x00000040;
  static const int triangle = 0x00000080;
  static const int l1 = 0x00000100;
  static const int r1 = 0x00000200;
  static const int l2Digital = 0x00000400;
  static const int r2Digital = 0x00000800;
  static const int l3 = 0x00001000;
  static const int r3 = 0x00002000;
  static const int options = 0x00004000;
  static const int shareCreate = 0x00008000;
  static const int psHome = 0x00010000;
  static const int touchpadClick = 0x00020000;
  static const int micMute = 0x00040000;
  static const int edgeFnL = 0x00080000;
  static const int edgeFnR = 0x00100000;
  static const int edgePaddleL = 0x00200000;
  static const int edgePaddleR = 0x00400000;
}

const int kReservedButtonMask = 0xff800000;
const int kActiveButtonMask = 0x007fffff;

const int kTouchpadMaxX = 1919;
const int kTouchpadMaxYDs4 = 941;
const int kTouchpadMaxYDualSense = 1079;
const int kTouchpadActiveBit = 0x80;
const int kTouchpadIdMask = 0x7f;

const int kStickMin = -32767;
const int kStickMax = 32767;
const int kStickForbidden = -32768;

const int kBatteryChargingBit = 0x80;
const int kBatteryLevelMask = 0x7f;
const int kBatteryUnknown = 0x7f;

const double kGyroFullScaleDps = 2000.0;
const double kAccelFullScaleG = 8.0;
const int kAccelOneGRaw = 4096;

// Fixed binary sizes (bytes)
const int kInputFrameSize = 52;
const int kPingPongFrameSize = 24;
const int kKeyExchangeInitSize = 72;
const int kKeyExchangeAckSize = 104;
const int kRumbleFeedbackFrameSize = 12;
const int kSessionCloseFrameSize = 8;

const int kEnvelopeHeaderSize = 12;
const int kEnvelopeTagSize = 16;
const int kEnvelopeOverheadSize = kEnvelopeHeaderSize + kEnvelopeTagSize; // 28
const int kEncryptedInputFrameSize = kInputFrameSize + kEnvelopeOverheadSize; // 80
const int kEncryptedPingPongSize = kPingPongFrameSize + kEnvelopeOverheadSize; // 52
const int kEncryptedRumbleSize = kRumbleFeedbackFrameSize + kEnvelopeOverheadSize; // 40
const int kEncryptedCloseSize = kSessionCloseFrameSize + kEnvelopeOverheadSize; // 36

const int kMinEnvelopeWireSize = kEncryptedCloseSize; // 36
const int kMaxEnvelopeWireSize = 140;

const int kAntiReplayWindowSize = 64;
const int kKeyRotationCounterThreshold = 0x01000000; // 2^24
const int kMaxPacketCounter = 0xffffffff;

const List<int> kDirectionPrefixBToA = [0x42, 0x32, 0x41, 0x00]; // "B2A\0"
const List<int> kDirectionPrefixAToB = [0x41, 0x32, 0x42, 0x00]; // "A2B\0"

const int kDefaultRateLimitPps = 300;
const int kDefaultRateLimitBurst = 32;

const int kTelemetryLossWindowSize = 256;
const int kWatchdogTimeoutMs = 120;
const int kKeepaliveIntervalMs = 50;
const int kPingIntervalMs = 250;
const double kEwmaAlpha = 0.125;

// Sony USB/BT identifiers
const int kSonyVendorId = 0x054c;
const int kPidDs4V1 = 0x05c4;
const int kPidDs4V2 = 0x09cc;
const int kPidDualSense = 0x0ce6;
const int kPidDualSenseEdge = 0x0df2;

// Crockford Base32 alphabet (32 unambiguous characters)
const String kCrockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const int kRoomCodeLength = 6;

abstract final class SessionCloseReason {
  static const int normal = 0x00;
  static const int hostEnded = 0x01;
  static const int peerLeft = 0x02;
  static const int watchdogTimeout = 0x03;
  static const int protocolError = 0x04;
  static const int keyRotationExhausted = 0x05;
  static const int authRevoked = 0x06;

  static const Set<int> valid = {
    normal,
    hostEnded,
    peerLeft,
    watchdogTimeout,
    protocolError,
    keyRotationExhausted,
    authRevoked,
  };
}
