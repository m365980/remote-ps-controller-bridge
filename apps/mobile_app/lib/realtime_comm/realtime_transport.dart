import 'dart:typed_data';

import 'models.dart';

abstract interface class IRealtimeTransport {
  TransportKind get kind;
  TransportConnectionState get state;
  Stream<TransportConnectionState> get stateStream;
  Stream<Uint8List> get binaryFrames;
  void sendBinary(Uint8List frame);
  Future<void> connect();
  Future<void> close();
}
