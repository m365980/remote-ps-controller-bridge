import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'anti_replay.dart';
import 'constants.dart';
import 'control_frames_codec.dart';
import 'models.dart';

abstract interface class ISessionE2eeCipher {
  int get cipherSuite;
  int get keyEpoch;
  Future<Uint8List> seal(Uint8List plaintext);
  Future<Uint8List> open(Uint8List envelope);
}

class DerivedSessionKeys {
  const DerivedSessionKeys({
    required this.keyBToA,
    required this.keyAToB,
    required this.transcriptMacKey,
    required this.sasCode,
  });

  final Uint8List keyBToA;
  final Uint8List keyAToB;
  final Uint8List transcriptMacKey;
  final String sasCode;
}

class CompletedHandshake {
  const CompletedHandshake({
    required this.sessionId,
    required this.cipherSuite,
    required this.keyEpoch,
    required this.keys,
  });

  final String sessionId;
  final int cipherSuite;
  final int keyEpoch;
  final DerivedSessionKeys keys;
}

class KeyExchangeInitiatorState {
  const KeyExchangeInitiatorState({
    required this.sessionId,
    required this.sessionIdHash,
    required this.keyEpoch,
    required this.keyPair,
    required this.nonceB,
    required this.initFrameBytes,
  });

  final String sessionId;
  final Uint8List sessionIdHash;
  final int keyEpoch;
  final SimpleKeyPair keyPair;
  final Uint8List nonceB;
  final Uint8List initFrameBytes;
}

final Uint8List _saltDomain = Uint8List.fromList(utf8.encode('PSBridge-E2EE-v1'));
final Uint8List _infoBToA = Uint8List.fromList(utf8.encode('B->A-key'));
final Uint8List _infoAToB = Uint8List.fromList(utf8.encode('A->B-key'));
final Uint8List _infoTranscriptMac = Uint8List.fromList(utf8.encode('transcript-mac'));
final Uint8List _infoSas = Uint8List.fromList(utf8.encode('SAS-verify'));

final X25519 _x25519 = X25519();
final Sha256 _sha256 = Sha256();
final Hmac _hmacSha256 = Hmac.sha256();
final Chacha20 _chacha20Poly1305 = Chacha20.poly1305Aead();
final AesGcm _aes256Gcm = AesGcm.with256bits();

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

bool _isAllZero(List<int> bytes) {
  var acc = 0;
  for (final b in bytes) {
    acc |= b;
  }
  return acc == 0;
}

Uint8List _randomBytes(int length) {
  final rng = Random.secure();
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = rng.nextInt(256);
  }
  return out;
}

/// Deterministic 96-bit AEAD nonce per docs/02 §3.3.
Uint8List buildEnvelopeNonce(
  TrafficDirection direction,
  int keyEpoch,
  int packetCounter,
) {
  final nonce = Uint8List(12);
  final prefix =
      direction == TrafficDirection.bToA ? kDirectionPrefixBToA : kDirectionPrefixAToB;
  nonce.setRange(0, 4, prefix);
  final view = ByteData.sublistView(nonce);
  view.setUint16(4, keyEpoch & 0xffff, Endian.little);
  view.setUint16(6, 0x0000, Endian.little);
  view.setUint32(8, packetCounter & 0xffffffff, Endian.little);
  return nonce;
}

/// Parse & validate 12-byte cleartext AAD envelope header (Gate 1).
EnvelopeHeader parseEnvelopeHeader(Uint8List bytes) {
  if (bytes.lengthInBytes < kMinEnvelopeWireSize ||
      bytes.lengthInBytes > kMaxEnvelopeWireSize) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidSize,
      'Envelope size must be in [$kMinEnvelopeWireSize, $kMaxEnvelopeWireSize] bytes',
      'got ${bytes.lengthInBytes}',
    );
  }
  final view = ByteData.sublistView(bytes);
  final magic = view.getUint16(0, Endian.little);
  if (magic != kMagicEnvelope) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidMagic,
      'Invalid envelope magic',
      'expected 0x${kMagicEnvelope.toRadixString(16)}, got 0x${magic.toRadixString(16)}',
    );
  }
  final version = view.getUint8(2);
  if (version != kProtocolVersion) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedVersion,
      'Unsupported envelope version',
      'expected $kProtocolVersion, got $version',
    );
  }
  final cipherSuite = view.getUint8(3);
  if (!CipherSuite.valid.contains(cipherSuite)) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Unsupported envelope cipher suite',
      'got 0x${cipherSuite.toRadixString(16)}',
    );
  }
  final keyEpoch = view.getUint16(4, Endian.little);
  final payloadLength = view.getUint16(6, Endian.little);
  final packetCounter = view.getUint32(8, Endian.little);

  if (bytes.lengthInBytes != kEnvelopeOverheadSize + payloadLength) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errLengthMismatch,
      'Envelope length does not match 28 + payloadLength',
      'wire=${bytes.lengthInBytes}, expected=${kEnvelopeOverheadSize + payloadLength}',
    );
  }

  return EnvelopeHeader(
    magic: magic,
    version: version,
    cipherSuite: cipherSuite,
    keyEpoch: keyEpoch,
    payloadLength: payloadLength,
    packetCounter: packetCounter,
  );
}

Cipher _resolveCipher(int cipherSuite) => switch (cipherSuite) {
  CipherSuite.chacha20Poly1305 => _chacha20Poly1305,
  CipherSuite.aes256Gcm => _aes256Gcm,
  _ => throw ProtocolValidationError(
    ProtocolErrorCode.errUnsupportedCipher,
    'Unsupported cipher suite',
    'got 0x${cipherSuite.toRadixString(16)}',
  ),
};

/// Stateless AEAD envelope seal matching TS `sealEnvelope`.
Future<Uint8List> sealEnvelope({
  required Uint8List key,
  required TrafficDirection direction,
  required int cipherSuite,
  required int keyEpoch,
  required int packetCounter,
  required Uint8List plaintext,
}) async {
  if (key.lengthInBytes != 32) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidKeyLength,
      'AEAD key must be 32 bytes',
      'got ${key.lengthInBytes}',
    );
  }
  if (packetCounter <= 0 || packetCounter > kMaxPacketCounter) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidCounter,
      'packetCounter must be in [1, 0xFFFFFFFF]',
      'got $packetCounter',
    );
  }

  final payloadLength = plaintext.lengthInBytes;
  final wireLength = kEnvelopeOverheadSize + payloadLength;
  if (wireLength < kMinEnvelopeWireSize || wireLength > kMaxEnvelopeWireSize) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidSize,
      'Resulting envelope size $wireLength out of bounds [$kMinEnvelopeWireSize, $kMaxEnvelopeWireSize]',
    );
  }

  final out = Uint8List(wireLength);
  final view = ByteData.sublistView(out);
  view.setUint16(0, kMagicEnvelope, Endian.little);
  view.setUint8(2, kProtocolVersion);
  view.setUint8(3, cipherSuite);
  view.setUint16(4, keyEpoch & 0xffff, Endian.little);
  view.setUint16(6, payloadLength, Endian.little);
  view.setUint32(8, packetCounter & 0xffffffff, Endian.little);

  final aad = out.sublist(0, kEnvelopeHeaderSize);
  final nonce = buildEnvelopeNonce(direction, keyEpoch, packetCounter);
  final cipher = _resolveCipher(cipherSuite);
  final secretBox = await cipher.encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: aad,
  );

  out.setRange(kEnvelopeHeaderSize, kEnvelopeHeaderSize + payloadLength, secretBox.cipherText);
  out.setRange(kEnvelopeHeaderSize + payloadLength, wireLength, secretBox.mac.bytes);
  return out;
}

/// Stateless AEAD envelope open matching TS `openEnvelope`.
Future<({EnvelopeHeader header, Uint8List plaintext})> openEnvelope({
  required Uint8List key,
  required TrafficDirection direction,
  int? expectedCipherSuite,
  int? expectedKeyEpoch,
  required Uint8List envelope,
}) async {
  if (key.lengthInBytes != 32) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errInvalidKeyLength,
      'AEAD key must be 32 bytes',
      'got ${key.lengthInBytes}',
    );
  }
  final header = parseEnvelopeHeader(envelope);
  if (expectedCipherSuite != null && header.cipherSuite != expectedCipherSuite) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errUnsupportedCipher,
      'Envelope cipher suite does not match negotiated suite',
      'expected 0x${expectedCipherSuite.toRadixString(16)}, got 0x${header.cipherSuite.toRadixString(16)}',
    );
  }
  if (expectedKeyEpoch != null && header.keyEpoch != expectedKeyEpoch) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errKeyEpochMismatch,
      'Envelope keyEpoch mismatch',
      'expected $expectedKeyEpoch, got ${header.keyEpoch}',
    );
  }

  final aad = envelope.sublist(0, kEnvelopeHeaderSize);
  final ciphertext = envelope.sublist(
    kEnvelopeHeaderSize,
    kEnvelopeHeaderSize + header.payloadLength,
  );
  final tag = envelope.sublist(
    kEnvelopeHeaderSize + header.payloadLength,
    kEnvelopeOverheadSize + header.payloadLength,
  );
  final nonce = buildEnvelopeNonce(direction, header.keyEpoch, header.packetCounter);
  final cipher = _resolveCipher(header.cipherSuite);

  try {
    final decrypted = await cipher.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(tag)),
      secretKey: SecretKey(key),
      aad: aad,
    );
    return (header: header, plaintext: Uint8List.fromList(decrypted));
  } catch (_) {
    throw const ProtocolValidationError(
      ProtocolErrorCode.errAeadAuthFailed,
      'AEAD authentication tag verification failed',
    );
  }
}

/// Stateful E2EE session cipher with monotonic send counter & RFC 6479 anti-replay.
class SessionE2eeCipher implements ISessionE2eeCipher {
  SessionE2eeCipher({
    required Uint8List encryptKey,
    required Uint8List decryptKey,
    required this.sendDirection,
    required this.recvDirection,
    this.cipherSuite = CipherSuite.chacha20Poly1305,
    int keyEpoch = 0,
    int initialSendCounter = 1,
    AntiReplayWindow? antiReplayWindow,
  })  : _encryptKey = Uint8List.fromList(encryptKey),
        _decryptKey = Uint8List.fromList(decryptKey),
        keyEpoch = keyEpoch & 0xffff,
        _nextSendCounter = initialSendCounter,
        antiReplayWindow = antiReplayWindow ?? AntiReplayWindow() {
    if (encryptKey.lengthInBytes != 32 || decryptKey.lengthInBytes != 32) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errInvalidKeyLength,
        'Session E2EE keys must be 32 bytes each',
      );
    }
  }

  final Uint8List _encryptKey;
  final Uint8List _decryptKey;
  final TrafficDirection sendDirection;
  final TrafficDirection recvDirection;
  @override
  final int cipherSuite;
  @override
  final int keyEpoch;
  final AntiReplayWindow antiReplayWindow;
  int _nextSendCounter;

  int get currentSendCounter => _nextSendCounter - 1;
  bool get needsKeyRotation => _nextSendCounter >= kKeyRotationCounterThreshold;

  @override
  Future<Uint8List> seal(Uint8List plaintext) async {
    if (_nextSendCounter > kMaxPacketCounter) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errCounterExhausted,
        'AEAD packetCounter exhausted; keyEpoch rotation required',
      );
    }
    final counter = _nextSendCounter++;
    return sealEnvelope(
      key: _encryptKey,
      direction: sendDirection,
      cipherSuite: cipherSuite,
      keyEpoch: keyEpoch,
      packetCounter: counter,
      plaintext: plaintext,
    );
  }

  @override
  Future<Uint8List> open(Uint8List envelope) async {
    return (await openWithHeader(envelope)).plaintext;
  }

  Future<({EnvelopeHeader header, Uint8List plaintext})> openWithHeader(
    Uint8List envelope,
  ) async {
    // Gate 1
    final header = parseEnvelopeHeader(envelope);
    if (header.cipherSuite != cipherSuite) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errUnsupportedCipher,
        'Envelope cipher suite does not match session cipher suite',
      );
    }
    if (header.keyEpoch != keyEpoch) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errKeyEpochMismatch,
        'Envelope keyEpoch does not match active session epoch',
      );
    }
    // Gate 2 (non-mutating pre-crypto replay check)
    final replayCheck = antiReplayWindow.check(header.packetCounter);
    if (!replayCheck.ok) {
      throw ProtocolValidationError(replayCheck.code!, replayCheck.reason!);
    }
    // Gate 3 (AEAD decrypt & tag verify)
    final result = await openEnvelope(
      key: _decryptKey,
      direction: recvDirection,
      expectedCipherSuite: cipherSuite,
      expectedKeyEpoch: keyEpoch,
      envelope: envelope,
    );
    // Commit ONLY after authentication succeeds
    antiReplayWindow.commit(header.packetCounter);
    return result;
  }
}

/// Compute 16-byte SHA-256 prefix of utf8(sessionId).
Future<Uint8List> hashSessionId(String sessionId) async {
  final digest = await _sha256.hash(utf8.encode(sessionId));
  return Uint8List.fromList(digest.bytes.sublist(0, 16));
}

Future<Uint8List> _hkdfExpand(Uint8List prk, Uint8List info, int length) async {
  final blocks = (length + 31) ~/ 32;
  final out = Uint8List(length);
  var prev = Uint8List(0);
  var offset = 0;
  final secretKey = SecretKey(prk);

  for (var i = 1; i <= blocks; i++) {
    final msg = Uint8List(prev.length + info.length + 1)
      ..setRange(0, prev.length, prev)
      ..setRange(prev.length, prev.length + info.length, info);
    msg[msg.length - 1] = i;
    final mac = await _hmacSha256.calculateMac(msg, secretKey: secretKey);
    prev = Uint8List.fromList(mac.bytes);
    final toCopy = min(32, length - offset);
    out.setRange(offset, offset + toCopy, prev);
    offset += toCopy;
  }
  return out;
}

Future<Uint8List> _hkdfExtract(Uint8List salt, Uint8List ikm) async {
  final effectiveSalt = salt.isEmpty ? Uint8List(32) : salt;
  final mac = await _hmacSha256.calculateMac(
    ikm,
    secretKey: SecretKey(effectiveSalt),
  );
  return Uint8List.fromList(mac.bytes);
}

Future<Uint8List> computeX25519SharedSecret(
  SimpleKeyPair localKeyPair,
  Uint8List peerPublicKeyBytes,
) async {
  if (peerPublicKeyBytes.lengthInBytes != 32) {
    throw const ProtocolValidationError(
      ProtocolErrorCode.errInvalidKeyLength,
      'X25519 public key must be 32 bytes',
    );
  }
  final remotePub = SimplePublicKey(peerPublicKeyBytes, type: KeyPairType.x25519);
  final secretKey = await _x25519.sharedSecretKey(
    keyPair: localKeyPair,
    remotePublicKey: remotePub,
  );
  final raw = Uint8List.fromList(await secretKey.extractBytes());
  if (raw.length != 32 || _isAllZero(raw)) {
    throw const ProtocolValidationError(
      ProtocolErrorCode.errLowOrderPublicKey,
      'X25519 shared secret is all-zero (low-order peer public key rejected)',
    );
  }
  return raw;
}

/// Derive directional keys + transcript MAC key + 6-digit SAS code matching TS.
Future<DerivedSessionKeys> deriveSessionKeys({
  required Uint8List sharedSecret,
  required String sessionId,
  required Uint8List nonceB,
  required Uint8List nonceA,
  required int keyEpoch,
}) async {
  if (sharedSecret.length != 32 || _isAllZero(sharedSecret)) {
    throw const ProtocolValidationError(
      ProtocolErrorCode.errLowOrderPublicKey,
      'Invalid X25519 shared secret',
    );
  }

  final sessionBytes = utf8.encode(sessionId);
  final saltInput = BytesBuilder(copy: false)
    ..add(_saltDomain)
    ..add(sessionBytes)
    ..add(nonceB)
    ..add(nonceA);
  final saltHash = await _sha256.hash(saltInput.toBytes());
  final prk = await _hkdfExtract(Uint8List.fromList(saltHash.bytes), sharedSecret);

  final infoB = Uint8List(_infoBToA.length + 2)
    ..setRange(0, _infoBToA.length, _infoBToA);
  infoB[_infoBToA.length] = keyEpoch & 0xff;
  infoB[_infoBToA.length + 1] = (keyEpoch >> 8) & 0xff;

  final infoA = Uint8List(_infoAToB.length + 2)
    ..setRange(0, _infoAToB.length, _infoAToB);
  infoA[_infoAToB.length] = keyEpoch & 0xff;
  infoA[_infoAToB.length + 1] = (keyEpoch >> 8) & 0xff;

  final keyBToA = await _hkdfExpand(prk, infoB, 32);
  final keyAToB = await _hkdfExpand(prk, infoA, 32);
  final transcriptMacKey = await _hkdfExpand(prk, _infoTranscriptMac, 32);
  final sasBytes = await _hkdfExpand(prk, _infoSas, 4);
  final sasRaw = ByteData.sublistView(sasBytes).getUint32(0, Endian.big);
  final sasCode = (sasRaw % 1000000).toString().padLeft(6, '0');

  return DerivedSessionKeys(
    keyBToA: keyBToA,
    keyAToB: keyAToB,
    transcriptMacKey: transcriptMacKey,
    sasCode: sasCode,
  );
}

Future<Uint8List> computeTranscriptMac(
  Uint8List transcriptMacKey,
  Uint8List initFrameBytes,
  Uint8List ackFrameWithoutMac,
) async {
  final msg = Uint8List(initFrameBytes.length + ackFrameWithoutMac.length)
    ..setRange(0, initFrameBytes.length, initFrameBytes)
    ..setRange(initFrameBytes.length, initFrameBytes.length + ackFrameWithoutMac.length, ackFrameWithoutMac);
  final mac = await _hmacSha256.calculateMac(
    msg,
    secretKey: SecretKey(transcriptMacKey),
  );
  return Uint8List.fromList(mac.bytes);
}

int negotiateCipherSuite(
  int preferredCipher,
  int capabilities, [
  int responderSupported = CipherCapability.all,
]) {
  final mutual = capabilities & responderSupported;
  if (preferredCipher == CipherSuite.chacha20Poly1305 &&
      (mutual & CipherCapability.chacha20Poly1305) != 0) {
    return CipherSuite.chacha20Poly1305;
  }
  if (preferredCipher == CipherSuite.aes256Gcm &&
      (mutual & CipherCapability.aes256Gcm) != 0) {
    return CipherSuite.aes256Gcm;
  }
  if ((mutual & CipherCapability.chacha20Poly1305) != 0) {
    return CipherSuite.chacha20Poly1305;
  }
  if ((mutual & CipherCapability.aes256Gcm) != 0) {
    return CipherSuite.aes256Gcm;
  }
  throw ProtocolValidationError(
    ProtocolErrorCode.errUnsupportedCipher,
    'No mutually supported AEAD cipher suite',
    'capabilities=0x${capabilities.toRadixString(16)}',
  );
}

/// Ephemeral X25519 + HKDF-SHA256 handshake helper (Initiator & Responder).
class E2eeHandshake {
  const E2eeHandshake._();

  static Future<KeyExchangeInitiatorState> createInit({
    required String sessionId,
    int keyEpoch = 0,
    int preferredCipher = CipherSuite.chacha20Poly1305,
    int cipherCapabilities = CipherCapability.all,
    SimpleKeyPair? keyPair,
    Uint8List? nonceB,
  }) async {
    final kp = keyPair ?? await _x25519.newKeyPair();
    final pub = await kp.extractPublicKey();
    final nb = nonceB ?? _randomBytes(16);
    final sessionIdHash = await hashSessionId(sessionId);
    final initBytes = encodeKeyExchangeInit(
      KeyExchangeInitFrame(
        cipherCapabilities: cipherCapabilities,
        preferredCipher: preferredCipher,
        keyEpoch: keyEpoch & 0xffff,
        nonceB: nb,
        publicKeyB: Uint8List.fromList(pub.bytes),
        sessionIdHash: sessionIdHash,
      ),
    );
    return KeyExchangeInitiatorState(
      sessionId: sessionId,
      sessionIdHash: sessionIdHash,
      keyEpoch: keyEpoch & 0xffff,
      keyPair: kp,
      nonceB: nb,
      initFrameBytes: initBytes,
    );
  }

  static Future<({Uint8List ackFrameBytes, CompletedHandshake handshake})>
      respondToInit({
    required String sessionId,
    required Uint8List initFrameBytes,
    SimpleKeyPair? responderKeyPair,
    Uint8List? nonceA,
    int supportedCapabilities = CipherCapability.all,
  }) async {
    final init = decodeKeyExchangeInit(initFrameBytes);
    final expectedHash = await hashSessionId(sessionId);
    if (!_constantTimeEquals(expectedHash, init.sessionIdHash)) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errSessionHashMismatch,
        'KeyExchangeInit sessionIdHash mismatch',
      );
    }
    final selectedCipher = negotiateCipherSuite(
      init.preferredCipher,
      init.cipherCapabilities,
      supportedCapabilities,
    );
    final kp = responderKeyPair ?? await _x25519.newKeyPair();
    final pub = await kp.extractPublicKey();
    final na = nonceA ?? _randomBytes(16);

    final sharedSecret = await computeX25519SharedSecret(kp, init.publicKeyB);
    final keys = await deriveSessionKeys(
      sharedSecret: sharedSecret,
      sessionId: sessionId,
      nonceB: init.nonceB,
      nonceA: na,
      keyEpoch: init.keyEpoch,
    );

    final ackDraft = encodeKeyExchangeAck(
      KeyExchangeAckFrame(
        selectedCipher: selectedCipher,
        keyEpoch: init.keyEpoch,
        nonceA: na,
        publicKeyA: Uint8List.fromList(pub.bytes),
        sessionIdHash: expectedHash,
        transcriptMac: Uint8List(32),
      ),
    );
    final mac = await computeTranscriptMac(
      keys.transcriptMacKey,
      initFrameBytes,
      Uint8List.sublistView(ackDraft, 0, 72),
    );
    ackDraft.setRange(72, 104, mac);

    return (
      ackFrameBytes: ackDraft,
      handshake: CompletedHandshake(
        sessionId: sessionId,
        cipherSuite: selectedCipher,
        keyEpoch: init.keyEpoch,
        keys: keys,
      ),
    );
  }

  static Future<CompletedHandshake> finalizeInit(
    KeyExchangeInitiatorState state,
    Uint8List ackFrameBytes,
  ) async {
    final ack = decodeKeyExchangeAck(ackFrameBytes);
    if (!_constantTimeEquals(state.sessionIdHash, ack.sessionIdHash)) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errSessionHashMismatch,
        'KeyExchangeAck sessionIdHash mismatch',
      );
    }
    if (ack.keyEpoch != state.keyEpoch) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errKeyEpochMismatch,
        'KeyExchangeAck keyEpoch mismatch',
      );
    }
    final sharedSecret = await computeX25519SharedSecret(
      state.keyPair,
      ack.publicKeyA,
    );
    final keys = await deriveSessionKeys(
      sharedSecret: sharedSecret,
      sessionId: state.sessionId,
      nonceB: state.nonceB,
      nonceA: ack.nonceA,
      keyEpoch: state.keyEpoch,
    );
    final expectedMac = await computeTranscriptMac(
      keys.transcriptMacKey,
      state.initFrameBytes,
      Uint8List.sublistView(ackFrameBytes, 0, 72),
    );
    if (!_constantTimeEquals(expectedMac, ack.transcriptMac)) {
      throw const ProtocolValidationError(
        ProtocolErrorCode.errTranscriptMacInvalid,
        'KeyExchangeAck transcript HMAC verification failed',
      );
    }
    return CompletedHandshake(
      sessionId: state.sessionId,
      cipherSuite: ack.selectedCipher,
      keyEpoch: state.keyEpoch,
      keys: keys,
    );
  }
}
