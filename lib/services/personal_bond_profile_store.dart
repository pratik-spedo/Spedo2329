import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:spedo_ai/models/personal_bond_profile.dart';

class PersonalBondProfileStore {
  static const String _localKey = 'spedo_personal_bond_profile_v1';

  Future<PersonalBondProfile> loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_localKey);
    if (raw == null || raw.isEmpty) return PersonalBondProfile.empty();
    try {
      return PersonalBondProfile.decode(raw);
    } catch (_) {
      return PersonalBondProfile.empty();
    }
  }

  Future<void> saveLocal(PersonalBondProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localKey, profile.encode());
  }

  /// Cloud sync is best-effort. Local profile remains authoritative and usable
  /// when the users table has not received the optional bond_profile column.
  Future<void> syncOptional(PersonalBondProfile profile, String userId) async {
    if (userId.trim().isEmpty) return;
    try {
      await Supabase.instance.client
          .from('users')
          .update({'bond_profile': profile.toJson()}).eq('id', userId);
    } catch (_) {
      // Older schemas may not contain bond_profile yet.
    }
  }
}
