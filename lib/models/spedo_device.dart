class SpedoDevice {
  final String id;
  final String hubName;
  final String name;
  final String deviceId;
  final String ipAddress;
  final String type;
  final int pin;
  final bool isOn;
  final bool isOnline;
  final String pairingToken;
  final bool appLocked;

  const SpedoDevice({
    required this.id,
    this.hubName = 'Spedo Device',
    required this.name,
    this.deviceId = '',
    this.ipAddress = '',
    required this.type,
    this.pin = 1,
    this.isOn = false,
    this.isOnline = false,
    this.pairingToken = '',
    this.appLocked = true,
  });

  SpedoDevice copyWith({
    bool? isOn,
    bool? isOnline,
    String? pairingToken,
    bool? appLocked,
  }) {
    return SpedoDevice(
      id: id,
      hubName: hubName,
      name: name,
      deviceId: deviceId,
      ipAddress: ipAddress,
      type: type,
      pin: pin,
      isOn: isOn ?? this.isOn,
      isOnline: isOnline ?? this.isOnline,
      pairingToken: pairingToken ?? this.pairingToken,
      appLocked: appLocked ?? this.appLocked,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'hubName': hubName,
        'name': name,
        'deviceId': deviceId,
        'ipAddress': ipAddress,
        'type': type,
        'pin': pin,
        'isOn': isOn,
        'isOnline': isOnline,
        'pairingToken': pairingToken,
        'appLocked': appLocked,
      };

  factory SpedoDevice.fromJson(Map<String, dynamic> json) {
    return SpedoDevice(
      id: (json['id'] ?? '').toString(),
      hubName: (json['hubName'] ?? 'Spedo Device').toString(),
      name: (json['name'] ?? 'Spedo Switch').toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      ipAddress: (json['ipAddress'] ?? '').toString(),
      type: (json['type'] ?? 'switch').toString(),
      pin: (json['pin'] is int) ? json['pin'] as int : 1,
      isOn: json['isOn'] == true,
      isOnline: json['isOnline'] == true,
      pairingToken: (json['pairingToken'] ?? '').toString(),
      appLocked: json['appLocked'] != false,
    );
  }
}
