import '../serialization/constants.dart';

enum ControllerModel {
  ds4V1(ControllerType.ds4V1, kPidDs4V1, 'DualShock 4 v1 (CUH-ZCT1)', false),
  ds4V2(ControllerType.ds4V2, kPidDs4V2, 'DualShock 4 v2 (CUH-ZCT2)', false),
  dualSense(ControllerType.dualSense, kPidDualSense, 'DualSense (CFI-ZCT1W)', true),
  dualSenseEdge(ControllerType.dualSenseEdge, kPidDualSenseEdge, 'DualSense Edge (CFI-ZCP1)', true),
  genericTest(ControllerType.genericTest, 0x0000, 'Virtual Test Controller', true);

  const ControllerModel(this.wireType, this.productId, this.displayName, this.isDualSenseFamily);

  final int wireType;
  final int productId;
  final String displayName;
  final bool isDualSenseFamily;

  static ControllerModel fromVidPid(int vendorId, int productId) {
    if (vendorId == kSonyVendorId) {
      return switch (productId) {
        kPidDs4V1 => ds4V1,
        kPidDs4V2 => ds4V2,
        kPidDualSense => dualSense,
        kPidDualSenseEdge => dualSenseEdge,
        _ => genericTest,
      };
    }
    return genericTest;
  }

  static ControllerModel fromWireType(int wireType) => switch (wireType) {
    ControllerType.ds4V1 => ds4V1,
    ControllerType.ds4V2 => ds4V2,
    ControllerType.dualSense => dualSense,
    ControllerType.dualSenseEdge => dualSenseEdge,
    _ => genericTest,
  };
}

enum ControllerConnectionType {
  bluetooth('Bluetooth'),
  usb('USB-C Wired'),
  virtual('Virtual Injector');

  const ControllerConnectionType(this.label);
  final String label;
}

class ConnectedControllerInfo {
  const ConnectedControllerInfo({
    required this.deviceId,
    required this.name,
    required this.model,
    required this.vendorId,
    required this.productId,
    required this.connectionType,
    required this.batteryLevel,
    required this.isCharging,
    this.supportsMotion = true,
    this.supportsTouchpad = true,
    this.supportsRumble = true,
    this.isSelected = false,
  });

  final String deviceId;
  final String name;
  final ControllerModel model;
  final int vendorId;
  final int productId;
  final ControllerConnectionType connectionType;
  final int batteryLevel; // 0..100 or 127 (unknown)
  final bool isCharging;
  final bool supportsMotion;
  final bool supportsTouchpad;
  final bool supportsRumble;
  final bool isSelected;

  String get vidPidLabel =>
      '${vendorId.toRadixString(16).padLeft(4, '0').toUpperCase()}:${productId.toRadixString(16).padLeft(4, '0').toUpperCase()}';

  String get batteryLabel => batteryLevel == kBatteryUnknown
      ? 'N/A'
      : '$batteryLevel%${isCharging ? ' (Charging)' : ''}';

  ConnectedControllerInfo copyWith({
    int? batteryLevel,
    bool? isCharging,
    bool? isSelected,
  }) => ConnectedControllerInfo(
    deviceId: deviceId,
    name: name,
    model: model,
    vendorId: vendorId,
    productId: productId,
    connectionType: connectionType,
    batteryLevel: batteryLevel ?? this.batteryLevel,
    isCharging: isCharging ?? this.isCharging,
    supportsMotion: supportsMotion,
    supportsTouchpad: supportsTouchpad,
    supportsRumble: supportsRumble,
    isSelected: isSelected ?? this.isSelected,
  );

  factory ConnectedControllerInfo.fromMap(Map<Object?, Object?> map) {
    final vendorId = (map['vendorId'] as num?)?.toInt() ?? 0;
    final productId = (map['productId'] as num?)?.toInt() ?? 0;
    final wireType = (map['controllerType'] as num?)?.toInt();
    final model = wireType != null
        ? ControllerModel.fromWireType(wireType)
        : ControllerModel.fromVidPid(vendorId, productId);
    final connRaw = (map['connectionType'] as String?)?.toLowerCase() ?? 'bluetooth';
    final connectionType = switch (connRaw) {
      'usb' => ControllerConnectionType.usb,
      'virtual' => ControllerConnectionType.virtual,
      _ => ControllerConnectionType.bluetooth,
    };
    return ConnectedControllerInfo(
      deviceId: (map['deviceId'] as String?) ?? 'unknown',
      name: (map['name'] as String?) ?? model.displayName,
      model: model,
      vendorId: vendorId,
      productId: productId,
      connectionType: connectionType,
      batteryLevel: (map['batteryLevel'] as num?)?.toInt() ?? kBatteryUnknown,
      isCharging: (map['isCharging'] as bool?) ?? false,
      supportsMotion: (map['supportsMotion'] as bool?) ?? true,
      supportsTouchpad: (map['supportsTouchpad'] as bool?) ?? true,
      supportsRumble: (map['supportsRumble'] as bool?) ?? true,
    );
  }
}

sealed class ControllerEvent {
  const ControllerEvent();
}

class ControllerBinaryFrameEvent extends ControllerEvent {
  const ControllerBinaryFrameEvent(this.bytes);
  final List<int> bytes;
}

class ControllerListChangedEvent extends ControllerEvent {
  const ControllerListChangedEvent(this.controllers);
  final List<ConnectedControllerInfo> controllers;
}

class ControllerDisconnectedEvent extends ControllerEvent {
  const ControllerDisconnectedEvent(this.deviceId);
  final String deviceId;
}
