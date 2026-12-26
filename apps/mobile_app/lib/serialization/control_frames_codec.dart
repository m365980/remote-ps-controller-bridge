import 'dart:typed_data';

import 'constants.dart';
import 'input_frame_codec.dart' show readUint64Le, writeUint64Le;
import 'models.dart';

({ByteData view, int msgType}) _assertHeader(
  Uint8List bytes,
  int expectedSize,
  List<int> expectedTypes,
  String frameName,
) {
  if (bytes.lengthInBytes != expectedSize) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidSize,
      '$frameName must be exactly $expectedSize bytes',
      'got ${bytes.lengthInBytes}',
    );
  }
  final view = ByteData.sublistView(bytes);
  final magic = view.getUint16(0, Endian.little);
  if (magic != kMagicInput) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidMagic,
      'Invalid $frameName magic',
      'expected 0x${kMagicInput.toRadixString(16)}, got 0x${magic.toRadixString(16)}',
    );
  }
  final version = view.getUint8(2);
  if (version != kProtocolVersion) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedVersion,
      'Unsupported protocol version in $frameName',
      'got $version',
    );
  }
  final msgType = view.getUint8(3);
  if (!expectedTypes.contains(msgType)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnknownMsgType,
      'Unexpected msgType in $frameName',
      'got 0x${msgType.toRadixString(16)}',
    );
  }
  return (view: view, msgType: msgType);
}

void _assertLength(Uint8List value, int expected, String fieldName) {
  if (value.lengthInBytes != expected) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidSize,
      '$fieldName must be $expected bytes',
      'got ${value.lengthInBytes}',
    );
  }
}

Uint8List encodePingPongFrame(PingPongFrame frame, [Uint8List? out]) {
  if (frame.msgType != MsgType.ping && frame.msgType != MsgType.pong) {
    throw const ProtocolValidationError(
      ProtocolErrorCode.errUnknownMsgType,
      'PingPongFrame msgType must be PING (0x10) or PONG (0x11)',
    );
  }
  final target = out != null
      ? (out.lengthInBytes >= kPingPongFrameSize
            ? Uint8List.sublistView(out, 0, kPingPongFrameSize)
            : throw ProtocolValidationError(
                ProtocolErrorCode.errInvalidSize,
                'Output buffer must be at least $kPingPongFrameSize bytes',
              ))
      : Uint8List(kPingPongFrameSize);

  final view = ByteData.sublistView(target);
  view.setUint16(0, kMagicInput, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, frame.msgType);
  view.setUint32(4, frame.pingSeq & 0xffffffff, Endian.little);
  writeUint64Le(view, 8, frame.originSendUs);
  writeUint64Le(view, 16, frame.peerProcessDeltaUs);
  return target;
}

PingPongFrame decodePingPongFrame(Uint8List bytes) {
  final (:view, :msgType) = _assertHeader(
    bytes,
    kPingPongFrameSize,
    const [MsgType.ping, MsgType.pong],
    'PingPongFrame',
  );
  return PingPongFrame(
    msgType: msgType,
    pingSeq: view.getUint32(4, Endian.little),
    originSendUs: readUint64Le(view, 8),
    peerProcessDeltaUs: readUint64Le(view, 16),
  );
}

Uint8List encodeKeyExchangeInit(KeyExchangeInitFrame frame) {
  if (!CipherSuite.valid.contains(frame.preferredCipher)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Unsupported preferred cipher suite',
      'got 0x${frame.preferredCipher.toRadixString(16)}',
    );
  }
  _assertLength(frame.nonceB, 16, 'nonceB');
  _assertLength(frame.publicKeyB, 32, 'publicKeyB');
  _assertLength(frame.sessionIdHash, 16, 'sessionIdHash');

  final out = Uint8List(kKeyExchangeInitSize);
  final view = ByteData.sublistView(out);
  view.setUint16(0, kMagicInput, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, MsgType.keyExchangeInit);
  view.setUint8(4, frame.cipherCapabilities & 0xff);
  view.setUint8(5, frame.preferredCipher);
  view.setUint16(6, frame.keyEpoch & 0xffff, Endian.little);
  out.setRange(8, 24, frame.nonceB);
  out.setRange(24, 56, frame.publicKeyB);
  out.setRange(56, 72, frame.sessionIdHash);
  return out;
}

KeyExchangeInitFrame decodeKeyExchangeInit(Uint8List bytes) {
  final (:view, msgType: _) = _assertHeader(
    bytes,
    kKeyExchangeInitSize,
    const [MsgType.keyExchangeInit],
    'KeyExchangeInit',
  );
  final preferredCipher = view.getUint8(5);
  if (!CipherSuite.valid.contains(preferredCipher)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Unsupported preferred cipher in KeyExchangeInit',
      'got 0x${preferredCipher.toRadixString(16)}',
    );
  }
  return KeyExchangeInitFrame(
    cipherCapabilities: view.getUint8(4),
    preferredCipher: preferredCipher,
    keyEpoch: view.getUint16(6, Endian.little),
    nonceB: Uint8List.fromList(bytes.sublist(8, 24)),
    publicKeyB: Uint8List.fromList(bytes.sublist(24, 56)),
    sessionIdHash: Uint8List.fromList(bytes.sublist(56, 72)),
  );
}

Uint8List encodeKeyExchangeAck(KeyExchangeAckFrame frame) {
  if (!CipherSuite.valid.contains(frame.selectedCipher)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Unsupported selected cipher suite',
      'got 0x${frame.selectedCipher.toRadixString(16)}',
    );
  }
  _assertLength(frame.nonceA, 16, 'nonceA');
  _assertLength(frame.publicKeyA, 32, 'publicKeyA');
  _assertLength(frame.sessionIdHash, 16, 'sessionIdHash');
  _assertLength(frame.transcriptMac, 32, 'transcriptMac');

  final out = Uint8List(kKeyExchangeAckSize);
  final view = ByteData.sublistView(out);
  view.setUint16(0, kMagicInput, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, MsgType.keyExchangeAck);
  view.setUint8(4, frame.selectedCipher);
  view.setUint8(5, 0x00);
  view.setUint16(6, frame.keyEpoch & 0xffff, Endian.little);
  out.setRange(8, 24, frame.nonceA);
  out.setRange(24, 56, frame.publicKeyA);
  out.setRange(56, 72, frame.sessionIdHash);
  out.setRange(72, 104, frame.transcriptMac);
  return out;
}

KeyExchangeAckFrame decodeKeyExchangeAck(Uint8List bytes) {
  final (:view, msgType: _) = _assertHeader(
    bytes,
    kKeyExchangeAckSize,
    const [MsgType.keyExchangeAck],
    'KeyExchangeAck',
  );
  final selectedCipher = view.getUint8(4);
  if (!CipherSuite.valid.contains(selectedCipher)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Unsupported selected cipher in KeyExchangeAck',
      'got 0x${selectedCipher.toRadixString(16)}',
    );
  }
  final reserved = view.getUint8(5);
  if (reserved != 0x00) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errReservedBitsSet,
      'Reserved byte in KeyExchangeAck must be zero',
      'got 0x${reserved.toRadixString(16)}',
    );
  }
  return KeyExchangeAckFrame(
    selectedCipher: selectedCipher,
    keyEpoch: view.getUint16(6, Endian.little),
    nonceA: Uint8List.fromList(bytes.sublist(8, 24)),
    publicKeyA: Uint8List.fromList(bytes.sublist(24, 56)),
    sessionIdHash: Uint8List.fromList(bytes.sublist(56, 72)),
    transcriptMac: Uint8List.fromList(bytes.sublist(72, 104)),
  );
}

Uint8List encodeRumbleFeedbackFrame(RumbleFeedbackFrame frame) {
  final out = Uint8List(kRumbleFeedbackFrameSize);
  final view = ByteData.sublistView(out);
  view.setUint16(0, kMagicInput, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, MsgType.rumbleFeedback);
  view.setUint32(4, frame.sequenceNumber & 0xffffffff, Endian.little);
  view.setUint8(8, frame.lowFreqMotor.clamp(0, 255));
  view.setUint8(9, frame.highFreqMotor.clamp(0, 255));
  view.setUint16(10, frame.durationMs.clamp(0, 65535), Endian.little);
  return out;
}

RumbleFeedbackFrame decodeRumbleFeedbackFrame(Uint8List bytes) {
  final (:view, msgType: _) = _assertHeader(
    bytes,
    kRumbleFeedbackFrameSize,
    const [MsgType.rumbleFeedback],
    'RumbleFeedbackFrame',
  );
  return RumbleFeedbackFrame(
    sequenceNumber: view.getUint32(4, Endian.little),
    lowFreqMotor: view.getUint8(8),
    highFreqMotor: view.getUint8(9),
    durationMs: view.getUint16(10, Endian.little),
  );
}

Uint8List encodeSessionCloseFrame(SessionCloseFrame frame) {
  final out = Uint8List(kSessionCloseFrameSize);
  final view = ByteData.sublistView(out);
  view.setUint16(0, kMagicInput, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, MsgType.sessionClose);
  view.setUint8(4, frame.reasonCode & 0xff);
  view.setUint8(5, 0x00);
  view.setUint16(6, frame.errorDetailCode & 0xffff, Endian.little);
  return out;
}

SessionCloseFrame decodeSessionCloseFrame(Uint8List bytes) {
  final (:view, msgType: _) = _assertHeader(
    bytes,
    kSessionCloseFrameSize,
    const [MsgType.sessionClose],
    'SessionCloseFrame',
  );
  final reasonCode = view.getUint8(4);
  if (!SessionCloseReason.valid.contains(reasonCode)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidField,
      'Unknown SessionClose reasonCode',
      'got 0x${reasonCode.toRadixString(16)}',
    );
  }
  final reserved = view.getUint8(5);
  if (reserved != 0x00) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errReservedBitsSet,
      'Reserved byte in SessionCloseFrame must be zero',
      'got 0x${reserved.toRadixString(16)}',
    );
  }
  return SessionCloseFrame(
    reasonCode: reasonCode,
    errorDetailCode: view.getUint16(6, Endian.little),
  );
}
