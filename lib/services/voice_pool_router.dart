import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';
import 'package:spedo_ai/services/voice_pool_fallback_service.dart';
import 'package:spedo_ai/services/voice_pool_store.dart';

class VoicePoolRouter extends ChangeNotifier {
  final VoicePoolStore store;
  final VoicePoolFallbackService fallbackService;
  final List<VoicePoolAccount> _accounts = [];
  final Map<String, Map<String, int>> _groqRemainingByAccount = {};
  final Map<String, Map<String, int>> _groqLimitsByAccount = {};
  final Map<String, Map<String, DateTime>> _groqResetsByAccount = {};
  Timer? _cooldownTimer;
  String _oauthVerifier = '';
  bool _oauthExchangeInProgress = false;
  String activeEngine = 'Gemini Live';
  String statusMessage = '';
  VoidCallback? onGeminiCooldownExpired;

  VoicePoolRouter({
    required this.store,
    required this.fallbackService,
  }) {
    fallbackService.onQuotaLimit = (account, reason) {
      unawaited(markCooldown(account, reason));
    };
    fallbackService.onProviderQuotaSnapshot = _recordProviderQuotaSnapshot;
    fallbackService.onAccountFailure = (account, reason, duration) {
      unawaited(markCooldown(account, reason, duration: duration));
    };
    fallbackService.onTurnCompleted = (account) {
      unawaited(_recordProviderTurn(account));
    };
  }

  List<VoicePoolAccount> get accounts => List.unmodifiable(_accounts);
  int get activeCount => _accounts
      .where((account) => account.enabled && !account.isCoolingDown)
      .length;
  List<VoicePoolAccount> get eligibleGemini => _accounts
      .where((account) =>
          account.provider == VoicePoolProvider.gemini &&
          account.enabled &&
          !account.isCoolingDown)
      .toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));
  List<VoicePoolAccount> get eligibleFallback => _accounts
      .where((account) =>
          (account.provider == VoicePoolProvider.groq ||
              account.provider == VoicePoolProvider.nvidia ||
              account.provider == VoicePoolProvider.openRouter) &&
          account.enabled &&
          !account.isCoolingDown)
      .toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));

  Future<void> initialize({String legacyGeminiKey = ''}) async {
    _accounts
      ..clear()
      ..addAll((await store.load()).map(_forToday));
    final legacy = legacyGeminiKey.trim();
    if (legacy.isNotEmpty &&
        !_accounts.any((a) =>
            a.provider == VoicePoolProvider.gemini && a.apiKey == legacy)) {
      _accounts.add(VoicePoolAccount(
        id: 'gemini-${DateTime.now().microsecondsSinceEpoch}',
        provider: VoicePoolProvider.gemini,
        label: 'Gemini (existing key)',
        apiKey: legacy,
        enabled: true,
        priority: _accounts.length,
        addedAt: DateTime.now(),
      ));
      await _persist();
    }
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final hadCoolingGemini = _accounts.any((account) =>
          account.provider == VoicePoolProvider.gemini &&
          account.cooldownUntil != null &&
          account.isCoolingDown);
      if (_accounts.any((account) =>
          account.cooldownUntil != null && !account.isCoolingDown)) {
        for (var i = 0; i < _accounts.length; i++) {
          if (_accounts[i].cooldownUntil != null &&
              !_accounts[i].isCoolingDown) {
            _accounts[i] =
                _accounts[i].copyWith(clearCooldown: true, lastError: '');
          }
        }
        unawaited(_persist());
        if (hadCoolingGemini && eligibleGemini.isNotEmpty) {
          onGeminiCooldownExpired?.call();
        }
      }
      if (_accounts.any((account) => account.isCoolingDown)) notifyListeners();
    });
    notifyListeners();
  }

  Future<VoicePoolAccount> addAccount({
    required VoicePoolProvider provider,
    required String apiKey,
    String? label,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) throw ArgumentError('API key cannot be empty.');
    final account = VoicePoolAccount(
      id: '${provider.name}-${DateTime.now().microsecondsSinceEpoch}',
      provider: provider,
      label: label?.trim().isNotEmpty == true
          ? label!.trim()
          : '${provider.name} account ${_accounts.where((a) => a.provider == provider).length + 1}',
      apiKey: key,
      enabled: true,
      priority: _accounts.length,
      addedAt: DateTime.now(),
    );
    final nextAccounts = [..._accounts, account];
    await store.save(nextAccounts);
    _accounts.add(account);
    notifyListeners();
    return account;
  }

  Future<String?> verifyApiKey(VoicePoolProvider provider, String apiKey) =>
      fallbackService.verifyApiKey(provider, apiKey);

  Future<void> setEnabled(String id, bool enabled) async {
    _replace(id, (account) => account.copyWith(enabled: enabled));
    await _persist();
  }

  Future<void> remove(String id) async {
    _accounts.removeWhere((account) => account.id == id);
    _renumber();
    await _persist();
  }

  Future<void> removeProvider(VoicePoolProvider provider) async {
    _accounts.removeWhere((account) => account.provider == provider);
    _renumber();
    await _persist();
  }

  Future<void> move(String id, int offset) async {
    final index = _accounts.indexWhere((account) => account.id == id);
    final target = index + offset;
    if (index < 0 || target < 0 || target >= _accounts.length) return;
    final account = _accounts.removeAt(index);
    _accounts.insert(target, account);
    _renumber();
    await _persist();
  }

  Future<void> markCooldown(VoicePoolAccount account, String reason,
      {Duration duration = const Duration(minutes: 60)}) async {
    final isProviderFailure = RegExp(
            r'401|403|404|410|429|408|504|5\d\d|timeout|quota|rate.?limit|resource.?exhausted',
            caseSensitive: false)
        .hasMatch(reason);
    if (!isProviderFailure) return;
    _replace(
        account.id,
        (value) => value.copyWith(
              cooldownUntil: DateTime.now().add(duration),
              lastError: reason,
            ));
    statusMessage = '${account.label} is cooling down.';
    await _persist();
  }

  Future<void> markError(VoicePoolAccount account, String reason) async {
    _replace(account.id, (value) => value.copyWith(lastError: reason));
    await _persist();
  }

  Future<void> setEngine(String engine) async {
    activeEngine = engine;
    notifyListeners();
  }

  int get totalEstimatedRemainingMinutes => _accounts
      .where((account) => account.enabled)
      .fold(0, (sum, account) => sum + account.estimatedRemainingMinutes);

  int get totalEstimatedCapacityMinutes =>
      _accounts.where((account) => account.enabled).fold(
          0,
          (sum, account) =>
              sum +
              (account.provider == VoicePoolProvider.gemini
                  ? 25
                  : ((account.dailyRequestLimit ??
                              (account.provider == VoicePoolProvider.groq
                                  ? 300
                                  : 50)) *
                          25 /
                          60)
                      .round()));

  Future<void> recordGeminiLiveSeconds(String accountId, int seconds) async {
    if (seconds <= 0) return;
    final index = _accounts.indexWhere((account) => account.id == accountId);
    if (index < 0 || _accounts[index].provider != VoicePoolProvider.gemini) {
      return;
    }
    final account = _forToday(_accounts[index]);
    _accounts[index] = account.copyWith(
      usedTodaySeconds: account.usedTodaySeconds + seconds,
      lastQuotaSyncAt: DateTime.now(),
    );
    await _persist();
  }

  VoicePoolAccount _forToday(VoicePoolAccount account) {
    final today = VoicePoolAccount.currentPacificDayKey();
    if (account.usageDayKey == today) return account;
    return account.copyWith(
      usageDayKey: today,
      usedTodaySeconds: 0,
      usedTodayTurns: 0,
    );
  }

  Future<void> _recordProviderTurn(VoicePoolAccount account) async {
    final index = _accounts.indexWhere((value) => value.id == account.id);
    if (index < 0) return;
    final current = _forToday(_accounts[index]);
    _accounts[index] = current.copyWith(
      usedTodayTurns: current.usedTodayTurns + 1,
      lastQuotaSyncAt: DateTime.now(),
    );
    await _persist();
    if (account.provider == VoicePoolProvider.openRouter) {
      unawaited(refreshOpenRouterQuota(_accounts[index]));
    }
  }

  void _recordProviderQuotaSnapshot(VoicePoolAccount account, String model,
      int? remaining, int? limit, DateTime? resetAt) {
    final index = _accounts.indexWhere((value) => value.id == account.id);
    if (index < 0) return;
    final models = account.provider == VoicePoolProvider.nvidia
        ? VoicePoolFallbackService.nvidiaModels
        : VoicePoolFallbackService.groqModels;
    final defaultLimit =
        account.provider == VoicePoolProvider.nvidia ? 50 : 100;
    final remainingByModel = _groqRemainingByAccount.putIfAbsent(
        account.id, () => {for (final model in models) model: defaultLimit});
    final limitsByModel = _groqLimitsByAccount.putIfAbsent(
        account.id, () => {for (final model in models) model: defaultLimit});
    final resetsByModel = _groqResetsByAccount.putIfAbsent(
        account.id, () => <String, DateTime>{});
    if (remaining != null) remainingByModel[model] = remaining;
    if (limit != null) limitsByModel[model] = limit;
    if (resetAt != null) resetsByModel[model] = resetAt;
    final current = _forToday(_accounts[index]);
    final aggregateRemaining =
        remainingByModel.values.fold<int>(0, (a, b) => a + b);
    final aggregateLimit = limitsByModel.values.fold<int>(0, (a, b) => a + b);
    final resetValues = resetsByModel.values.toList();
    final reset = resetValues.isEmpty
        ? null
        : resetValues.reduce((a, b) => a.isAfter(b) ? a : b);
    _accounts[index] = current.copyWith(
      remainingRequests: remainingByModel.isEmpty ? null : aggregateRemaining,
      dailyRequestLimit: aggregateLimit > 0
          ? aggregateLimit
          : (account.provider == VoicePoolProvider.nvidia ? 200 : 300),
      quotaResetAt: reset,
      lastQuotaSyncAt: DateTime.now(),
    );
    unawaited(_persist());
  }

  Future<void> refreshOpenRouterQuota(VoicePoolAccount account) async {
    if (account.provider != VoicePoolProvider.openRouter) return;
    try {
      final response = await http.get(
        Uri.https('openrouter.ai', '/api/v1/key'),
        headers: {'Authorization': 'Bearer ${account.apiKey}'},
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) return;
      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      final data = decoded is Map ? decoded['data'] : null;
      if (data is! Map) return;
      final remaining = (data['limit_remaining'] as num?)?.toInt();
      final limit = (data['limit'] as num?)?.toInt();
      final resetAt = DateTime.tryParse(data['reset']?.toString() ?? '');
      final index = _accounts.indexWhere((value) => value.id == account.id);
      if (index < 0) return;
      _accounts[index] = _forToday(_accounts[index]).copyWith(
        remainingRequests: remaining,
        dailyRequestLimit: limit ?? 50,
        quotaResetAt: resetAt,
        lastQuotaSyncAt: DateTime.now(),
      );
      await _persist();
    } catch (_) {
      // Quota refresh is best-effort; offline state must not disrupt voice.
    }
  }

  Future<void> refreshAllOpenRouterQuotas() async {
    await Future.wait(_accounts
        .where((account) => account.provider == VoicePoolProvider.openRouter)
        .map(refreshOpenRouterQuota));
  }

  Future<void> beginOpenRouterOAuth() async {
    final random = Random.secure();
    _oauthVerifier = base64UrlEncode(
      List<int>.generate(32, (_) => random.nextInt(256)),
    ).replaceAll('=', '');
    final challenge = base64UrlEncode(
      sha256.convert(utf8.encode(_oauthVerifier)).bytes,
    ).replaceAll('=', '');
    _oauthExchangeInProgress = false;
    final authUri = Uri.https('openrouter.ai', '/auth', {
      'redirect_uri': 'com.spedo.ai://openrouter-callback',
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });
    try {
      if (!await launchUrl(authUri, mode: LaunchMode.inAppBrowserView)) {
        throw StateError('Could not open OpenRouter authorization.');
      }
      statusMessage = 'Finish OpenRouter authorization in the in-app browser.';
      notifyListeners();
    } catch (_) {
      _oauthVerifier = '';
      rethrow;
    }
  }

  Future<void> handleOpenRouterCallback(Uri uri) async {
    if (uri.scheme != 'com.spedo.ai' || uri.host != 'openrouter-callback') {
      return;
    }
    final error = uri.queryParameters['error']?.trim();
    final code = uri.queryParameters['code']?.trim() ?? '';
    final verifier = _oauthVerifier;
    if (error != null && error.isNotEmpty) {
      _oauthVerifier = '';
      statusMessage = 'OpenRouter authorization failed: $error';
      notifyListeners();
      return;
    }
    if (code.isEmpty || verifier.isEmpty || _oauthExchangeInProgress) {
      statusMessage =
          'OpenRouter callback was incomplete. Try connecting again.';
      notifyListeners();
      return;
    }
    _oauthExchangeInProgress = true;
    _oauthVerifier = '';
    try {
      final exchange = await http
          .post(
            Uri.https('openrouter.ai', '/api/v1/auth/keys'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'code': code,
              'code_verifier': verifier,
              'code_challenge_method': 'S256',
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (exchange.statusCode < 200 || exchange.statusCode >= 300) {
        throw StateError(
            'OpenRouter key exchange failed (${exchange.statusCode}).');
      }
      final data =
          jsonDecode(utf8.decode(exchange.bodyBytes, allowMalformed: true));
      final key = data is Map ? data['key']?.toString().trim() ?? '' : '';
      if (key.isEmpty) {
        throw StateError('OpenRouter did not return an API key.');
      }
      await addAccount(
        provider: VoicePoolProvider.openRouter,
        apiKey: key,
        label: 'OpenRouter account',
      );
      statusMessage =
          'OpenRouter connected and stored securely on this device.';
    } catch (error) {
      statusMessage = 'OpenRouter connection failed: $error';
    } finally {
      _oauthExchangeInProgress = false;
      notifyListeners();
    }
  }

  void _replace(String id, VoicePoolAccount Function(VoicePoolAccount) update) {
    final index = _accounts.indexWhere((account) => account.id == id);
    if (index >= 0) _accounts[index] = update(_accounts[index]);
    notifyListeners();
  }

  void _renumber() {
    for (var i = 0; i < _accounts.length; i++) {
      _accounts[i] = _accounts[i].copyWith(priority: i);
    }
  }

  Future<void> _persist() async {
    await store.save(_accounts);
    notifyListeners();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    fallbackService.close();
    super.dispose();
  }
}
