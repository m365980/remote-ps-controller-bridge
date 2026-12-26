import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_bridge_app/serialization/serialization.dart';

Uint8List hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String bytesToHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late Map<String, dynamic> vectors;

  setUpAll(() {
    final file = File('../../packages/shared-protocol/test/vectors.json');
    vectors = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  });

  group('Canonical hex vectors parity (vectors.json)', () {
    test('all 52-byte ControllerInputFrame vectors match byte-for-byte', () {
      const codec = InputFrameCodec();
      final list = vectors['inputFrames'] as List<dynamic>;
      expect(list.length, 4);

      for (final raw in list) {
        final v = raw as Map<String, dynamic>;
        final name = v['name'] as String;
        final input = v['input'] as Map<String, dynamic>;
        final expectedHex = v['hex'] as String;

        final t0 = input['touch0'] as Map<String, dynamic>;
        final t1 = input['touch1'] as Map<String, dynamic>;
        final gyro = input['gyro'] as Map<String, dynamic>;
        final accel = input['accel'] as Map<String, dynamic>;

        final frame = ControllerInputFrame(
          msgType: input['msgType'] as int,
          sequenceNumber: input['sequenceNumber'] as int,
          timestampUs: BigInt.parse(input['timestampUs'] as String),
          buttons: input['buttons'] as int,
          leftStickX: input['leftStickX'] as int,
          leftStickY: input['leftStickY'] as int,
          rightStickX: input['rightStickX'] as int,
          rightStickY: input['rightStickY'] as int,
          l2Trigger: input['l2Trigger'] as int,
          r2Trigger: input['r2Trigger'] as int,
          touch0: TouchPoint(
            active: t0['active'] as bool,
            id: t0['id'] as int,
            x: t0['x'] as int,
            y: t0['y'] as int,
          ),
          touch1: TouchPoint(
            active: t1['active'] as bool,
            id: t1['id'] as int,
            x: t1['x'] as int,
            y: t1['y'] as int,
          ),
          gyro: Vector3Int16(
            x: gyro['x'] as int,
            y: gyro['y'] as int,
            z: gyro['z'] as int,
          ),
          accel: Vector3Int16(
            x: accel['x'] as int,
            y: accel['y'] as int,
            z: accel['z'] as int,
          ),
          controllerType: input['controllerType'] as int,
          batteryLevel: input['batteryLevel'] as int,
          charging: input['charging'] as bool,
        );

        final encoded = codec.encodeInputFrame(frame);
        expect(encoded.length, kInputFrameSize, reason: name);
        expect(bytesToHex(encoded), expectedHex, reason: 'encode mismatch for $name');

        final decoded = codec.decodeInputFrame(hexToBytes(expectedHex));
        expect(decoded.msgType, frame.msgType, reason: name);
        expect(decoded.sequenceNumber, frame.sequenceNumber, reason: name);
        expect(decoded.timestampUs, frame.timestampUs, reason: name);
        expect(decoded.buttons, frame.buttons, reason: name);
        expect(decoded.leftStickX, frame.leftStickX, reason: name);
        expect(decoded.leftStickY, frame.leftStickY, reason: name);
        expect(decoded.rightStickX, frame.rightStickX, reason: name);
        expect(decoded.rightStickY, frame.rightStickY, reason: name);
        expect(decoded.l2Trigger, frame.l2Trigger, reason: name);
        expect(decoded.r2Trigger, frame.r2Trigger, reason: name);
        expect(decoded.touch0, frame.touch0, reason: name);
        expect(decoded.touch1, frame.touch1, reason: name);
        expect(decoded.gyro, frame.gyro, reason: name);
        expect(decoded.accel, frame.accel, reason: name);
        expect(decoded.controllerType, frame.controllerType, reason: name);
        expect(decoded.batteryLevel, frame.batteryLevel, reason: name);
        expect(decoded.charging, frame.charging, reason: name);
      }
    });

    test('all 24-byte PingPongFrame vectors match byte-for-byte', () {
      for (final raw in vectors['pingPongFrames'] as List<dynamic>) {
        final v = raw as Map<String, dynamic>;
        final name = v['name'] as String;
        final input = v['input'] as Map<String, dynamic>;
        final expectedHex = v['hex'] as String;

        final frame = PingPongFrame(
          msgType: input['msgType'] as int,
          pingSeq: input['pingSeq'] as int,
          originSendUs: BigInt.parse(input['originSendUs'] as String),
          peerProcessDeltaUs: BigInt.parse(input['peerProcessDeltaUs'] as String),
        );
        final encoded = encodePingPongFrame(frame);
        expect(bytesToHex(encoded), expectedHex, reason: name);

        final decoded = decodePingPongFrame(hexToBytes(expectedHex));
        expect(decoded.msgType, frame.msgType);
        expect(decoded.pingSeq, frame.pingSeq);
        expect(decoded.originSendUs, frame.originSendUs);
        expect(decoded.peerProcessDeltaUs, frame.peerProcessDeltaUs);
      }
    });

    test('all EncryptedEnvelope vectors (ChaCha20-Poly1305 & AES-256-GCM) match byte-for-byte', () async {
      for (final raw in vectors['encryptedEnvelopes'] as List<dynamic>) {
        final v = raw as Map<String, dynamic>;
        final name = v['name'] as String;
        final direction = (v['direction'] as String) == 'B->A'
            ? TrafficDirection.bToA
            : TrafficDirection.aToB;
        final key = hexToBytes(v['keyHex'] as String);
        final plaintext = hexToBytes(v['plaintextHex'] as String);
        final expectedEnvelopeHex = v['envelopeHex'] as String;
        final expectedNonceHex = v['nonceHex'] as String;

        final nonce = buildEnvelopeNonce(
          direction,
          v['keyEpoch'] as int,
          v['packetCounter'] as int,
        );
        expect(bytesToHex(nonce), expectedNonceHex, reason: '$name nonce');

        final sealed = await sealEnvelope(
          key: key,
          direction: direction,
          cipherSuite: v['cipherSuite'] as int,
          keyEpoch: v['keyEpoch'] as int,
          packetCounter: v['packetCounter'] as int,
          plaintext: plaintext,
        );
        expect(bytesToHex(sealed), expectedEnvelopeHex, reason: '$name seal');

        final opened = await openEnvelope(
          key: key,
          direction: direction,
          envelope: hexToBytes(expectedEnvelopeHex),
        );
        expect(bytesToHex(opened.plaintext), bytesToHex(plaintext), reason: '$name open');
      }
    });
  });

  group('E2EE handshake, anti-replay, and validation', () {
    test('X25519 + HKDF-SHA256 handshake derives matching keys and SAS', () async {
      const sessionId = 'sess-dart-ts-001';
      final initState = await E2eeHandshake.createInit(sessionId: sessionId);
      final resp = await E2eeHandshake.respondToInit(
        sessionId: sessionId,
        initFrameBytes: initState.initFrameBytes,
      );
      final doneB = await E2eeHandshake.finalizeInit(initState, resp.ackFrameBytes);

      expect(doneB.keys.sasCode, resp.handshake.keys.sasCode);
      expect(doneB.keys.sasCode.length, 6);
      expect(bytesToHex(doneB.keys.keyBToA), bytesToHex(resp.handshake.keys.keyBToA));
      expect(bytesToHex(doneB.keys.keyAToB), bytesToHex(resp.handshake.keys.keyAToB));

      final cipherB = SessionE2eeCipher(
        encryptKey: doneB.keys.keyBToA,
        decryptKey: doneB.keys.keyAToB,
        sendDirection: TrafficDirection.bToA,
        recvDirection: TrafficDirection.aToB,
        cipherSuite: doneB.cipherSuite,
      );
      final cipherA = SessionE2eeCipher(
        encryptKey: resp.handshake.keys.keyAToB,
        decryptKey: resp.handshake.keys.keyBToA,
        sendDirection: TrafficDirection.aToB,
        recvDirection: TrafficDirection.bToA,
        cipherSuite: resp.handshake.cipherSuite,
      );

      final raw = defaultInputFrameCodec.encodeInputFrame(
        ControllerInputFrame(
          sequenceNumber: 1,
          timestampUs: BigInt.from(12345),
          buttons: PsButtons.cross | PsButtons.r2Digital,
          r2Trigger: 255,
        ),
      );
      final wire = await cipherB.seal(raw);
      expect(wire.length, kEncryptedInputFrameSize);

      final dec = await cipherA.open(wire);
      expect(bytesToHex(dec), bytesToHex(raw));

      // Duplicate replay rejected
      await expectLater(
        () => cipherA.open(wire),
        throwsA(isA<ProtocolValidationError>().having(
          (e) => e.code,
          'code',
          ProtocolErrorCode.errReplayDuplicate,
        )),
      );

      // Tampered high-counter packet must NOT advance replay window
      final future = Uint8List.fromList(await cipherB.seal(raw));
      // Flip last byte (auth tag)
      future[future.length - 1] ^= 0xff;
      await expectLater(
        () => cipherA.open(future),
        throwsA(isA<ProtocolValidationError>().having(
          (e) => e.code,
          'code',
          ProtocolErrorCode.errAeadAuthFailed,
        )),
      );
      expect(cipherA.antiReplayWindow.maxCounter, 1);
    });

    test('AntiReplayWindow expires counters older than 64 packets', () {
      final win = AntiReplayWindow();
      win.commit(100);
      expect(win.check(36).ok, isFalse);
      expect(win.check(36).code, ProtocolErrorCode.errReplayExpired);
      expect(win.check(37).ok, isTrue);
      expect(win.check(100).code, ProtocolErrorCode.errReplayDuplicate);
    });

    test('SOCD cleaner cancels opposite D-pad inputs and strips reserved bits', () {
      final cleaned = cleanButtonsAndSocd(
        PsButtons.dpadUp | PsButtons.dpadDown | PsButtons.cross | 0xff800000,
      );
      expect(cleaned, PsButtons.cross);
    });

    test('Crockford Base32 room code normalization and validation', () {
      expect(normalizeRoomCode('7k9-o2l'), '7K9021');
      expect(isValidRoomCode('7K9P2M'), isTrue);
      expect(isValidRoomCode('7k9 o2l'), isTrue);
      expect(isValidRoomCode('SHORT'), isFalse);
      expect(isValidRoomCode('UUUUUU'), isFalse);
    });

    test('OutOfOrderGuard rejects older sequence numbers', () {
      final guard = OutOfOrderGuard();
      expect(guard.accept(105), isTrue);
      expect(guard.accept(104), isFalse);
      expect(guard.accept(105), isFalse);
      expect(guard.accept(106), isTrue);
    });
  });
}
