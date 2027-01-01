import 'dart:async';
import 'dart:convert';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/core/config/app_config.dart';
import 'package:spedo_ai/core/utils/app_logger.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SpedoUser {
  final String uid;
  final String? displayName;
  final String? email;

  const SpedoUser({required this.uid, this.displayName, this.email});
}

class RemoteMenuModule {
  final String title;
  final String subtitle;
  final String type;
  final String target;
  final String url;
  final String content;
  final String icon;
  final String accentHex;
  final String featureKey;
  final bool enabled;

  const RemoteMenuModule({
    required this.title,
    this.subtitle = '',
    required this.type,
    this.target = '',
    this.url = '',
    this.content = '',
    this.icon = 'auto_awesome',
    this.accentHex = '#38BDF8',
    this.featureKey = '',
    this.enabled = true,
  });

  factory RemoteMenuModule.fromJson(Map<String, dynamic> json) {
    return RemoteMenuModule(
      title: (json['title'] ?? '').toString().trim(),
      subtitle: (json['subtitle'] ?? '').toString().trim(),
      type: (json['type'] ?? '').toString().trim().toLowerCase(),
      target: (json['target'] ?? '').toString().trim().toLowerCase(),
      url: (json['url'] ?? '').toString().trim(),
      content: (json['content'] ?? '').toString().trim(),
      icon: (json['icon'] ?? 'auto_awesome').toString().trim(),
      accentHex: (json['accent'] ?? '#38BDF8').toString().trim(),
      featureKey: (json['feature_key'] ?? '').toString().trim(),
      enabled: json['enabled'] != false,
    );
  }
}

class UpdateInfo {
  final bool hasUpdate;
  final bool forceUpdate;
  final String latestVersion;
  final String downloadUrl;
  final String announcement;
  final bool maintenanceMode;
  final String livePrompt;
  final bool enableVoice;
  final bool enableIot;
  final int dailyLiveLimitMinutes;
  final String pipecatWsUrl;
  final Map<String, bool> featureFlags;
  final List<RemoteMenuModule> remoteModules;

  const UpdateInfo({
    this.hasUpdate = false,
    this.forceUpdate = false,
    this.latestVersion = AppConfig.appVersion,
    this.downloadUrl = AppConfig.netlifyDownloadUrl,
    this.announcement = '',
    this.maintenanceMode = false,
    this.livePrompt = '',
    this.enableVoice = true,
    this.enableIot = true,
    this.dailyLiveLimitMinutes = 5,
    this.pipecatWsUrl = '',
    this.featureFlags = const {},
    this.remoteModules = const [],
  });

  bool isFeatureEnabled(String key, {bool defaultValue = true}) =>
      featureFlags[key] ?? defaultValue;
}

class FirebaseService {
  static const String _pendingQueueKey = 'spedo_pending_history_queue';

  bool _initialized = false;
  bool get isInitialized => _initialized;

  String get accessToken {
    if (!_initialized) return '';
    try {
      return Supabase.instance.client.auth.currentSession?.accessToken ?? '';
    } catch (_) {
      return '';
    }
  }

  String _todayKey() {
    final now = DateTime.now().toUtc();
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    return '${now.year}-$mm-$dd';
  }

  Future<int> getTodayLiveSecondsUsed() async {
    final day = _todayKey();
    final prefs = await SharedPreferences.getInstance();
    int localSecs = prefs.getInt('spedo_live_secs_$day') ?? 0;
    if (!_initialized) return localSecs;
    final user = currentUser;
    if (user == null) return localSecs;
    try {
      final row = await Supabase.instance.client
          .from('live_usage')
          .select('seconds_used')
          .eq('user_id', user.uid)
          .eq('usage_date', day)
          .maybeSingle();
      if (row != null) {
        final remoteSecs = (row['seconds_used'] as num?)?.toInt() ?? 0;
        if (remoteSecs > localSecs) {
          localSecs = remoteSecs;
          await prefs.setInt('spedo_live_secs_$day', localSecs);
        }
      }
    } catch (_) {}
    return localSecs;
  }

  Future<int> addLiveSecondsUsed(int deltaSeconds) async {
    if (deltaSeconds <= 0) return getTodayLiveSecondsUsed();
    final day = _todayKey();
    final prefs = await SharedPreferences.getInstance();
    final nextSecs = (prefs.getInt('spedo_live_secs_$day') ?? 0) + deltaSeconds;
    await prefs.setInt('spedo_live_secs_$day', nextSecs);
    if (_initialized && currentUser != null) {
      try {
        await Supabase.instance.client.from('live_usage').upsert({
          'user_id': currentUser!.uid,
          'usage_date': day,
          'seconds_used': nextSecs,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}
    }
    return nextSecs;
  }

  Future<void> initializeSafely() async {
    if (AppConfig.supabaseUrl.isEmpty || AppConfig.supabaseAnonKey.isEmpty) {
      _initialized = false;
      AppLogger.info('Supabase', 'Supabase keys not set.');
      return;
    }
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        anonKey: AppConfig.supabaseAnonKey,
      );
      _initialized = true;
      AppLogger.info('Supabase', 'Initialized successfully.');
    } catch (e, st) {
      _initialized = false;
      AppLogger.error('Supabase', 'Init failed', e, st);
    }
  }

  Stream<AuthState> get authStateChanges {
    if (!_initialized) return const Stream<AuthState>.empty();
    return Supabase.instance.client.auth.onAuthStateChange;
  }

  SpedoUser? get currentUser {
    if (!_initialized) return null;
    try {
      final u = Supabase.instance.client.auth.currentUser;
      if (u == null) return null;
      final metadata = u.userMetadata ?? const <String, dynamic>{};
      String? displayName;
      for (final candidate in [metadata['full_name'], metadata['name']]) {
        final value = candidate?.toString().trim() ?? '';
        if (value.isNotEmpty && value.toLowerCase() != 'spedo user') {
          displayName = value;
          break;
        }
      }
      return SpedoUser(
        uid: u.id,
        displayName: displayName,
        email: u.email,
      );
    } catch (e, st) {
      AppLogger.error('Auth', 'Failed to read currentUser', e, st);
      return null;
    }
  }

  Future<bool> signInWithGoogle() async {
    if (!_initialized) return false;
    try {
      return await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: 'com.spedo.ai://login-callback',
        authScreenLaunchMode: LaunchMode.externalApplication,
      );
    } catch (e, st) {
      AppLogger.error('Auth', 'Google Sign-In failed', e, st);
      return false;
    }
  }

  Future<void> syncUserProfile(SpedoUser user, String languageCode) async {
    if (!_initialized) return;
    try {
      final info = await PackageInfo.fromPlatform();
      await Supabase.instance.client.from('users').upsert({
        'id': user.uid,
        'name': user.displayName ?? 'Spedo User',
        'email': user.email ?? '',
        'app_version': info.version,
        'language': languageCode,
        'last_active_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (e, st) {
      AppLogger.error('Supabase', 'User profile sync failed', e, st);
    }
  }

  /// Logs signed-in search history and queues locally while offline.
  Future<void> logSearchHistory({
    required String query,
    required String reply,
    required String language,
    required String source,
    String companion = '23',
  }) async {
    final user = currentUser;
    if (user == null) return;
    final entry = <String, dynamic>{
      'user_id': user.uid,
      'email': user.email ?? '',
      'companion': companion,
      'query': query,
      'reply': reply.length > 500 ? reply.substring(0, 500) : reply,
      'language': language,
      'source': source,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };

    try {
      await Supabase.instance.client.from('history').insert(entry);
    } catch (e, st) {
      AppLogger.error(
          'Supabase', 'Offline/failed insert -> queued locally', e, st);
      await _enqueueOfflineHistory(entry);
    }
  }

  Future<void> _enqueueOfflineHistory(Map<String, dynamic> entry) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingQueueKey);
      final list = raw != null && raw.isNotEmpty
          ? (jsonDecode(raw) as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList()
          : <Map<String, dynamic>>[];
      list.add(entry);
      // Cap offline queue at 200 entries to keep storage light
      final capped = list.length > 200 ? list.sublist(list.length - 200) : list;
      await prefs.setString(_pendingQueueKey, jsonEncode(capped));
    } catch (e, st) {
      AppLogger.error('OfflineQueue', 'Failed to queue history', e, st);
    }
  }

  /// Automatically flushes offline-queued searches after sign-in or reconnect.
  Future<int> flushPendingHistory() async {
    if (!_initialized) return 0;
    final user = currentUser;
    if (user == null) return 0;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingQueueKey);
      if (raw == null || raw.isEmpty) return 0;

      final pending = (jsonDecode(raw) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (pending.isEmpty) return 0;

      final payload = pending.map((item) {
        return {
          'user_id': (item['user_id'] ?? '').toString().isNotEmpty
              ? item['user_id']
              : user.uid,
          'email': (item['email'] ?? '').toString().isNotEmpty
              ? item['email']
              : (user.email ?? ''),
          'companion': item['companion'] ?? '23',
          'query': item['query'] ?? '',
          'reply': item['reply'] ?? '',
          'language': item['language'] ?? 'gu',
          'source': item['source'] ?? 'offline_sync',
          'created_at':
              item['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        };
      }).toList();

      await Supabase.instance.client.from('history').insert(payload);
      await prefs.remove(_pendingQueueKey);
      AppLogger.info(
        'OfflineQueue',
        'Synced ${payload.length} offline searches to Supabase.',
      );
      return payload.length;
    } catch (e, st) {
      AppLogger.error('OfflineQueue', 'Flush pending history failed', e, st);
      return 0;
    }
  }

  bool _isRemoteVersionNewer(String remote, String current) {
    final rParts =
        remote.split('.').map((s) => int.tryParse(s.trim()) ?? 0).toList();
    final cParts =
        current.split('.').map((s) => int.tryParse(s.trim()) ?? 0).toList();
    final len = rParts.length > cParts.length ? rParts.length : cParts.length;
    for (int i = 0; i < len; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final c = i < cParts.length ? cParts[i] : 0;
      if (r > c) return true;
      if (r < c) return false;
    }
    return false;
  }

  Future<UpdateInfo> checkAppUpdate() async {
    if (!_initialized) return const UpdateInfo();
    try {
      final row = await Supabase.instance.client
          .from('app_config')
          .select()
          .eq('id', 1)
          .maybeSingle();
      if (row == null) return const UpdateInfo();
      final latest =
          (row['latest_version'] ?? AppConfig.appVersion).toString().trim();
      final force = row['force_update'] == true;
      final url = (row['download_url'] ?? AppConfig.netlifyDownloadUrl)
          .toString()
          .trim();
      final announcement = (row['announcement'] ?? '').toString().trim();
      final maintenance = row['maintenance_mode'] == true;
      final livePrompt = (row['live_prompt'] ?? '').toString().trim();
      final enableVoice = row['enable_voice'] != false;
      final enableIot = row['enable_iot'] != false;
      final dailyLiveLimit =
          (row['daily_live_limit_minutes'] as num?)?.toInt() ?? 5;
      final pipecatWsUrl = (row['pipecat_ws_url'] ?? '').toString().trim();
      final rawFlags = row['feature_flags'];
      final featureFlags = rawFlags is Map
          ? Map<String, bool>.fromEntries(
              rawFlags.entries
                  .where((entry) => entry.key is String && entry.value is bool)
                  .map((entry) =>
                      MapEntry(entry.key as String, entry.value as bool)),
            )
          : const <String, bool>{};
      final rawModules = row['remote_modules'];
      final remoteModules = rawModules is List
          ? rawModules
              .whereType<Map>()
              .map((module) =>
                  RemoteMenuModule.fromJson(Map<String, dynamic>.from(module)))
              .where((module) =>
                  module.enabled &&
                  module.title.isNotEmpty &&
                  const {'screen', 'web', 'notice', 'coming_soon'}
                      .contains(module.type))
              .toList(growable: false)
          : const <RemoteMenuModule>[];

      final info = await PackageInfo.fromPlatform();
      final hasUpdate =
          latest.isNotEmpty && _isRemoteVersionNewer(latest, info.version);
      return UpdateInfo(
        hasUpdate: hasUpdate,
        forceUpdate: hasUpdate && force,
        latestVersion: latest.isEmpty ? info.version : latest,
        downloadUrl: url.isEmpty ? AppConfig.netlifyDownloadUrl : url,
        announcement: announcement,
        maintenanceMode: maintenance,
        livePrompt: livePrompt,
        enableVoice: enableVoice,
        enableIot: enableIot,
        dailyLiveLimitMinutes: dailyLiveLimit < 0 ? 0 : dailyLiveLimit,
        pipecatWsUrl: pipecatWsUrl,
        featureFlags: featureFlags,
        remoteModules: remoteModules,
      );
    } catch (e, st) {
      AppLogger.error('Update', 'checkAppUpdate failed', e, st);
      return const UpdateInfo();
    }
  }

  Future<void> signOut() async {
    if (!_initialized) return;
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (e, st) {
      AppLogger.error('Auth', 'Sign out failed', e, st);
    }
  }
}
