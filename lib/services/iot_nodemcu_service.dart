import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/core/config/app_config.dart';
import 'package:spedo_ai/models/spedo_device.dart';

class IotNodeMcuService {
  static const String _storageKey = 'spedo_devices_v6';
  static const List<String> _channelNames = [
    'Fan',
    'Light',
    'Charging Point',
    'Tube Light',
  ];

  String lastError = '';

  Uri get _endpoint =>
      Uri.parse('${AppConfig.supabaseUrl}/functions/v1/spedo-iot');

  Future<Map<String, dynamic>?> _callUser({
    required String authToken,
    required Map<String, dynamic> body,
  }) async {
    lastError = '';
    if (authToken.trim().isEmpty) {
      lastError = 'Spedoમાં sign in કરો અને ફરી પ્રયાસ કરો.';
      return null;
    }
    try {
      final response = await http
          .post(
            _endpoint,
            headers: {
              'Content-Type': 'application/json',
              'apikey': AppConfig.supabaseAnonKey,
              'Authorization': 'Bearer ${authToken.trim()}',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {}
      if (response.statusCode < 200 || response.statusCode >= 300) {
        lastError = (data['error'] ?? 'Spedo device request failed.').toString();
        return null;
      }
      return data;
    } catch (error) {
      debugPrint('Spedo cloud device request failed: $error');
      lastError = 'Spedo cloud સુધી જોડાઈ શક્યું નહીં. Internet તપાસો.';
      return null;
    }
  }

  Future<List<SpedoDevice>> loadDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((item) => SpedoDevice.fromJson(item as Map<String, dynamic>))
          .where((device) => device.deviceId.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveDevices(List<SpedoDevice> devices) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(devices.map((device) => device.toJson()).toList()),
    );
  }

  Future<List<SpedoDevice>?> loadCloudDevices({
    required String authToken,
  }) async {
    final response = await _callUser(
      authToken: authToken,
      body: const {'action': 'list'},
    );
    if (response == null) return null;
    final rows = response['devices'];
    if (rows is! List) return [];
    return rows
        .whereType<Map<String, dynamic>>()
        .expand(_devicesFromCloudRow)
        .toList();
  }

  Future<List<SpedoDevice>?> pairCloudDevice({
    required String deviceId,
    required String pairingCode,
    required String authToken,
  }) async {
    final response = await _callUser(
      authToken: authToken,
      body: {
        'action': 'pair',
        'deviceId': deviceId.trim().toUpperCase(),
        'pairingCode': pairingCode.trim().toUpperCase(),
      },
    );
    if (response == null) return null;
    final row = response['device'];
    if (row is! Map<String, dynamic>) {
      lastError = 'Spedoએ deviceની વિગતો પરત આપી નથી.';
      return null;
    }
    return _devicesFromCloudRow(row).toList();
  }

  Iterable<SpedoDevice> _devicesFromCloudRow(Map<String, dynamic> row) sync* {
    final deviceId = (row['deviceId'] ?? '').toString().toUpperCase();
    if (deviceId.isEmpty) return;
    final name = (row['name'] ?? 'Spedo 4-Channel Switch').toString();
    final desired = row['desiredState'];
    final states = desired is Map<String, dynamic> ? desired : <String, dynamic>{};
    final online = row['online'] == true;
    for (var channel = 1; channel <= _channelNames.length; channel++) {
      yield SpedoDevice(
        id: '${deviceId}_ch$channel',
        hubName: name,
        name: '$name - ${_channelNames[channel - 1]}',
        deviceId: deviceId,
        type: 'switch',
        pin: channel,
        isOn: states['$channel'] == true,
        isOnline: online,
        appLocked: true,
      );
    }
  }

  Future<bool> toggleDevice(
    SpedoDevice device,
    bool turnOn, {
    required String authToken,
  }) async {
    final response = await _callUser(
      authToken: authToken,
      body: {
        'action': 'set_relay',
        'deviceId': device.deviceId,
        'channel': device.pin,
        'on': turnOn,
      },
    );
    return response != null && response['ok'] == true;
  }

  Future<String?> executeVoiceCommand(
    String query,
    List<SpedoDevice> devices, {
    String authToken = '',
  }) async {
    if (devices.isEmpty || authToken.isEmpty) return null;
    final lower = query.toLowerCase();
    final wantsOn = RegExp(r'\b(on|chalu)\b').hasMatch(lower) ||
        lower.contains('ચાલુ') ||
        lower.contains('चालू');
    final wantsOff = RegExp(r'\b(off|bandh)\b').hasMatch(lower) ||
        lower.contains('બંધ') ||
        lower.contains('बंद');
    if (wantsOn == wantsOff) return null;

    for (final device in devices) {
      final name = device.name.toLowerCase();
      final matches = lower.contains(name) ||
          (name.contains('fan') && (lower.contains('fan') || lower.contains('પંખો'))) ||
          (name.contains('light') && (lower.contains('light') || lower.contains('લાઇટ'))) ||
          (name.contains('charging point') && lower.contains('charging')) ||
          (name.contains('tube light') && lower.contains('tube'));
      if (!matches) continue;
      final ok = await toggleDevice(device, wantsOn, authToken: authToken);
      return ok
          ? '${device.name} ${wantsOn ? "ON" : "OFF"} કરી દીધું.'
          : '${device.name} માટે command મોકલી શકાઈ નહીં.';
    }
    return null;
  }
}
