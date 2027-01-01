import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';

class VoicePoolStore {
  static const String _storageKey = 'spedo_voice_pool_accounts_v1';
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<List<VoicePoolAccount>> load() async {
    final raw = await _storage.read(key: _storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((entry) => VoicePoolAccount.fromJson(
                entry.map((key, value) => MapEntry(key.toString(), value)),
              ))
          .where((account) => account.apiKey.trim().isNotEmpty)
          .toList()
        ..sort((a, b) => a.priority.compareTo(b.priority));
    } on FormatException {
      return [];
    }
  }

  Future<void> save(List<VoicePoolAccount> accounts) async {
    await _storage.write(
      key: _storageKey,
      value: jsonEncode(accounts.map((account) => account.toJson()).toList()),
    );
  }

  Future<void> removeAll() => _storage.delete(key: _storageKey);
}
