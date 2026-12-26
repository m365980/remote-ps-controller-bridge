enum TransportKind {
  webrtcUdp('webrtc-udp', 'P2P WebRTC UDP'),
  wsBinaryRelay('ws-binary-relay', 'Encrypted WS Relay'),
  udpDirect('udp-direct', 'Direct UDP');

  const TransportKind(this.wireName, this.label);
  final String wireName;
  final String label;
}

enum TransportConnectionState {
  idle('Idle'),
  connecting('Connecting'),
  connected('Connected'),
  reconnecting('Reconnecting'),
  disconnected('Disconnected'),
  failed('Failed');

  const TransportConnectionState(this.label);
  final String label;
}

enum TransportPreference {
  autoP2pThenRelay('Auto (P2P WebRTC -> Relay)'),
  forceRelay('Force Encrypted WS Relay');

  const TransportPreference(this.label);
  final String label;
}

class IceCandidateInfo {
  const IceCandidateInfo({
    required this.candidate,
    this.sdpMid,
    this.sdpMLineIndex,
  });

  final String candidate;
  final String? sdpMid;
  final int? sdpMLineIndex;

  Map<String, dynamic> toJson() => {
    'candidate': candidate,
    if (sdpMid != null) 'sdpMid': sdpMid,
    if (sdpMLineIndex != null) 'sdpMLineIndex': sdpMLineIndex,
  };

  factory IceCandidateInfo.fromJson(Map<String, dynamic> json) => IceCandidateInfo(
    candidate: (json['candidate'] as String?) ?? '',
    sdpMid: json['sdpMid'] as String?,
    sdpMLineIndex: (json['sdpMLineIndex'] as num?)?.toInt(),
  );
}
