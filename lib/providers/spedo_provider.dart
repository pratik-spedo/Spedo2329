import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/core/emotion_engine/companion_emotion_engine.dart';
import 'package:spedo_ai/core/utils/app_logger.dart';
import 'package:spedo_ai/models/chat_message.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/models/spedo_device.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';
import 'package:spedo_ai/models/personal_bond_profile.dart';
import 'package:spedo_ai/services/ai_brain_service.dart';
import 'package:spedo_ai/services/chat_image_service.dart';
import 'package:spedo_ai/services/firebase_service.dart';
import 'package:spedo_ai/services/iot_nodemcu_service.dart';
import 'package:spedo_ai/services/jarvis_safety_guard.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';
import 'package:spedo_ai/services/gemini_live_service.dart';
import 'package:spedo_ai/services/livekit_live_service.dart';
import 'package:spedo_ai/services/spedo_personal_live_service.dart';
import 'package:spedo_ai/services/voice_service.dart';
import 'package:spedo_ai/services/voice_pool_fallback_service.dart';
import 'package:spedo_ai/services/voice_pool_router.dart';
import 'package:spedo_ai/services/voice_pool_store.dart';
import 'package:spedo_ai/services/tv_remote_service.dart';
import 'package:spedo_ai/services/personal_bond_profile_store.dart';
import 'package:spedo_ai/services/spedo_brain_engine.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SpedoProvider extends ChangeNotifier {
  static const String _savedChatKey = 'spedo_saved_chat_v1';

  final NativeBridgeService nativeBridge;
  final FirebaseService firebaseService;
  final IotNodeMcuService iotService;
  final VoiceService voiceService;
  final AiBrainService aiBrainService;
  final CompanionEmotionEngine emotionEngine;
  late final VoicePoolRouter voicePoolRouter = VoicePoolRouter(
    store: VoicePoolStore(),
    fallbackService: VoicePoolFallbackService(),
  );
  final TvRemoteService tvRemoteService = TvRemoteService.instance;

  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  RealtimeChannel? _configChannel;
  Timer? _liveQuotaTimer;
  bool _announcementDismissed = false;
  bool _isFastVoiceActive = false;
  bool _voiceSessionActive = false;
  bool _isVoicePoolFallbackActive = false;
  String _voicePoolActiveAccountId = '';
  final List<Map<String, String>> _geminiVoiceHistory = [];
  String _pendingGeminiTranscriptQuery = '';
  Future<TvCommandResult?>? _liveTranscriptTvRoute;
  String _liveTranscriptTvQuery = '';
  final Map<String, DateTime> _recentHistoryTurnLogs = {};
  int _fastVoiceSilenceRetries = 0;
  int _fastVoiceSessionToken = 0;
  void Function(String text)? duoVoiceListener;
  void Function()? duoTimeoutListener;

  String _languageCode = 'gu';
  CompanionType _activeCompanion = CompanionType.c23;
  String _brainState = 'idle';
  String _customApiKey = '';
  bool _overlayEnabled = true;
  bool _overlayDesired = true;
  String _userAvatarPath = '';
  bool _wakeWordEnabled = false;
  bool _proactiveVoiceEnabled = true;
  bool _proactiveAutoListen = false;
  bool _isLoggedIn = false;
  bool _isBusy = false;
  bool _isListeningVoice = false;
  String _voiceEngineStatus = 'idle';
  GeminiLiveService? _geminiLive;
  LiveKitLiveService? _liveKitLive;
  bool _isLiveKitActive = false;
  bool _isGeminiLiveConnecting = false;
  bool _isGeminiPoolRecovering = false;
  final SpedoPersonalLiveService _personalLive = SpedoPersonalLiveService();
  final PersonalBondProfileStore _bondStore = PersonalBondProfileStore();
  static const SpedoBrainEngine _brainEngine = SpedoBrainEngine();
  PersonalBondProfile _bondProfile = PersonalBondProfile.empty();
  bool _bondProfileLoaded = false;
  bool _isLiveActive = false;
  String _liveStatus = 'idle';
  bool _wakeWasEnabledBeforeLive = false;
  String _userName = 'Spedo User';
  String _userEmail = '';
  String _latestReplyBanner = '';
  UpdateInfo _updateInfo = const UpdateInfo();

  final List<ChatMessage> _messages = [];
  List<SpedoDevice> _devices = [];

  SpedoProvider({
    required this.nativeBridge,
    required this.firebaseService,
    required this.iotService,
    required this.voiceService,
    required this.aiBrainService,
    required this.emotionEngine,
  }) {
    voiceService.canStartListening = () => _voiceSessionActive;
    voiceService.canResumeWakeWord =
        () => _voiceSessionActive && _wakeWordEnabled;
    tvRemoteService.configure(
      router: voicePoolRouter,
      firebase: firebaseService,
      language: () => _languageCode,
      companion: () => activeCompanionId,
    );
    tvRemoteService.addListener(notifyListeners);
    unawaited(tvRemoteService.initialize());
  }

  String get languageCode => _languageCode;
  CompanionType get activeCompanion => _activeCompanion;
  String get activeCompanionId =>
      _activeCompanion == CompanionType.c29 ? '29' : '23';
  String get activeAccentHex =>
      _activeCompanion == CompanionType.c29 ? '#F472B6' : '#38BDF8';
  String get brainState => _brainState;
  String get customApiKey => _customApiKey;
  bool get overlayEnabled => _overlayEnabled;
  bool get wakeWordEnabled => _wakeWordEnabled;
  bool get proactiveVoiceEnabled => _proactiveVoiceEnabled;
  bool get proactiveAutoListen => _proactiveAutoListen;
  bool get isLoggedIn => _isLoggedIn;
  PersonalBondProfile get bondProfile => _bondProfile;
  bool get bondProfileLoaded => _bondProfileLoaded;
  bool get isBusy => _isBusy;
  bool get isListeningVoice => _isListeningVoice;
  String get voiceEngineStatus => _voiceEngineStatus;
  bool get isLiveActive => _isLiveActive;
  bool get isSpedoLiveActive => _isLiveKitActive || _isFastVoiceActive;
  bool get isLiveMicrophoneMuted => _liveKitLive?.isMicMuted ?? false;
  bool get isGeminiLiveActive => _isLiveActive && !_isLiveKitActive;
  bool get isGeminiLiveConnecting => _isGeminiLiveConnecting;
  bool get isFastVoiceActive => _isFastVoiceActive;
  bool get isAnyLiveActive => _isLiveActive || _isFastVoiceActive;
  String get liveStatus => _liveStatus;
  String get userName => _userName;
  String get userEmail => _userEmail;
  String get userAvatarPath => _userAvatarPath;
  String get latestReplyBanner => _latestReplyBanner;
  UpdateInfo get updateInfo => _updateInfo;
  bool isFeatureEnabled(String key, {bool defaultValue = true}) =>
      _updateInfo.isFeatureEnabled(key, defaultValue: defaultValue);
  String get activeAnnouncement =>
      _announcementDismissed ? '' : _updateInfo.announcement;
  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<SpedoDevice> get devices => List.unmodifiable(_devices);

  Future<void> _loadSavedChat(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(_savedChatKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List;
      _messages
        ..clear()
        ..addAll(
          list.map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            return ChatMessage(
              id: (m['id'] ?? '').toString(),
              role: (m['role'] ?? 'user').toString(),
              text: (m['text'] ?? '').toString(),
              timestamp: DateTime.tryParse((m['ts'] ?? '').toString()) ??
                  DateTime.now(),
              source: (m['source'] ?? 'local').toString(),
              emotion: (m['emotion'] ?? 'normal').toString(),
              imagePath: (m['imagePath'] ?? '').toString().isEmpty
                  ? null
                  : (m['imagePath'] ?? '').toString(),
            );
          }),
        );
    } catch (e, st) {
      AppLogger.error('SpedoProvider', 'Failed to load saved chat', e, st);
    }
  }

  Future<void> _persistChat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final recent = _messages.length > 50
          ? _messages.sublist(_messages.length - 50)
          : _messages;
      final encoded = jsonEncode(
        recent
            .map(
              (m) => {
                'id': m.id,
                'role': m.role,
                'text': m.text,
                'ts': m.timestamp.toIso8601String(),
                'source': m.source,
                'emotion': m.emotion,
                'imagePath': m.imagePath,
              },
            )
            .toList(),
      );
      await prefs.setString(_savedChatKey, encoded);
    } catch (e, st) {
      AppLogger.error('SpedoProvider', 'Failed to persist chat', e, st);
    }
  }

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _bondProfile = await _bondStore.loadLocal();
    _bondProfileLoaded = true;
    _languageCode = prefs.getString('spedo_lang') ?? 'gu';
    final savedComp = prefs.getString('spedo_companion') ?? '23';
    _activeCompanion =
        savedComp == '29' ? CompanionType.c29 : CompanionType.c23;
    await nativeBridge.updateSpedoBoxMascot(activeCompanionId);
    final legacyGeminiKey = prefs.getString('spedo_gemini_key') ?? '';
    await voicePoolRouter.initialize(legacyGeminiKey: legacyGeminiKey);
    nativeBridge.onOpenRouterCallback = (uri) {
      unawaited(voicePoolRouter.handleOpenRouterCallback(uri));
    };
    final geminiAccounts = voicePoolRouter.eligibleGemini;
    _customApiKey =
        geminiAccounts.isNotEmpty ? geminiAccounts.first.apiKey : '';
    if (legacyGeminiKey.isNotEmpty) {
      await prefs.remove('spedo_gemini_key');
    }
    voicePoolRouter.addListener(notifyListeners);
    voicePoolRouter.onGeminiCooldownExpired = () {
      if (_isFastVoiceActive && _isVoicePoolFallbackActive) {
        unawaited(_attemptReturnToGemini());
      }
    };
    _wakeWordEnabled = prefs.getBool('spedo_wake_enabled') ?? false;
    // Voice capture stays opt-in; the user can enable proactive listening explicitly.
    _proactiveVoiceEnabled = true;
    _proactiveAutoListen =
        prefs.getBool('spedo_proactive_auto_listen') ?? false;
    emotionEngine.setAutonomousEnabled(true);
    unawaited(
      nativeBridge.setOverlayLivingConfig(
        livingEnabled: true,
        proactiveVoiceEnabled: true,
        language: _languageCode,
      ),
    );
    final cachedDevices = await iotService.loadDevices();
    final cloudDevices = await iotService.loadCloudDevices(
      authToken: firebaseService.accessToken,
    );
    _devices = cloudDevices ?? cachedDevices;
    if (cloudDevices != null) await iotService.saveDevices(_devices);
    await _loadSavedChat(prefs);

    nativeBridge.onVoiceWake = (compId) async {
      // Do not hijack mic/UI while 3-Way Live Duo session is open
      if (duoVoiceListener != null || !_voiceSessionActive) return;
      final target = compId == '29' ? CompanionType.c29 : CompanionType.c23;
      if (_isLiveActive) {
        if (_activeCompanion != target) {
          await switchLiveCompanion(target);
        }
        return;
      }
      if (_activeCompanion != target) {
        await switchCompanion(target);
      }
      // Wake word directly wakes 23 or 29 into Living Live Mode (or Fast Voice fallback)
      await toggleLiveConversation();
      if (_isLiveActive || _isFastVoiceActive) return;

      // Offline fallback: if Live Mode could not connect, run single voice command
      _isListeningVoice = true;
      _brainState = 'listening';
      _latestReplyBanner = _languageCode == 'gu'
          ? '\u0ab8\u0abe\u0a82\u0aad\u0ab3\u0ac0 \u0ab0\u0ab9\u0acd\u0aaf\u0acb \u0a9b\u0ac1\u0a82... \u0aa4\u0aae\u0abe\u0ab0\u0acb \u0a95\u0aae\u0abe\u0aa8\u0acd\u0aa1 \u0aac\u0acb\u0ab2\u0acb'
          : _languageCode == 'hi'
              ? '\u0938\u0941\u0928 \u0930\u0939\u093e \u0939\u0942\u0902... \u0905\u092a\u0928\u093e \u0915\u092e\u093e\u0902\u0921 \u092c\u094b\u0932\u093f\u090f'
              : 'Listening... speak your command';
      await emotionEngine.triggerEmotion(
        CompanionEmotion.listening,
        reason: 'alexa_wake',
        lockTask: true,
      );
      notifyListeners();
      await Future.delayed(const Duration(milliseconds: 20));
      final started = await voiceService.startAlexaCommand(
        companion: target,
        languageCode: _languageCode,
      );
      if (!started) {
        _isListeningVoice = false;
        _brainState = 'idle';
        if (_wakeWordEnabled) {
          await _resumeWakeWordIfAllowed();
        }
        notifyListeners();
      }
    };

    nativeBridge.onVoiceCommand = (text, isFinal) {
      var cleaned = text.trim();
      if (cleaned.isEmpty) return;
      if (isFinal) {
        // Strip accidental leading wake word so it never triggers an empty "How can I help you"
        final stripped = cleaned
            .replaceFirst(
              RegExp(
                r'^(hey\s+|ok\s+|hello\s+)?(twenty\s*three|twenty\s*nine|23|29|spedo|speedo)[,\s]*',
                caseSensitive: false,
              ),
              '',
            )
            .trim();
        _isListeningVoice = false;
        _fastVoiceSilenceRetries = 0;
        if (duoVoiceListener != null) {
          duoVoiceListener!(cleaned);
          notifyListeners();
          return;
        }
        if (stripped.isEmpty) {
          if (_isFastVoiceActive) {
            unawaited(_rearmFastVoiceAfter(220));
          } else {
            _brainState = 'idle';
            if (_wakeWordEnabled) {
              unawaited(_resumeWakeWordIfAllowed());
            }
          }
          notifyListeners();
          return;
        }
        final low =
            stripped.toLowerCase().replaceAll(RegExp(r'[.,!?]+$'), '').trim();
        const stopPhrases = {
          'bye',
          'goodbye',
          'stop',
          'stop voice',
          'stop listening',
          'bandh kar',
          'bas',
          'bas have',
          'chup tha',
          'બંધ કર',
          'બસ',
          'બાય',
          'બસ હવે',
          'चुप हो जाओ',
          'बंद करो',
        };
        if (_isFastVoiceActive && stopPhrases.contains(low)) {
          unawaited(stopFastVoiceMode());
          return;
        }
        unawaited(_handleVoiceQueryAndLoop(stripped));
      } else {
        _latestReplyBanner = '🎤 $cleaned...';
        notifyListeners();
      }
    };

    nativeBridge.onVoiceStatus = (status) {
      _voiceEngineStatus = status;
      if (status == 'command_timeout') {
        _isListeningVoice = false;
        if (duoTimeoutListener != null) {
          duoTimeoutListener!();
          notifyListeners();
          return;
        }
        if (_voiceSessionActive &&
            _isFastVoiceActive &&
            !_isBusy &&
            !_isLiveActive) {
          if (_fastVoiceSilenceRetries < 5) {
            _fastVoiceSilenceRetries++;
            unawaited(_rearmFastVoiceAfter(700));
          } else {
            unawaited(stopFastVoiceMode());
          }
        } else if (!_isBusy) {
          _brainState = 'idle';
        }
      } else if (status == 'wake_ready') {
        _isListeningVoice = false;
        if (!_isBusy && !_isFastVoiceActive) _brainState = 'idle';
      } else if (_isFastVoiceActive &&
          (status == 'model_download_failed' ||
              status.startsWith('download_error:') ||
              status.startsWith('error:') ||
              status.startsWith('cmd_error:') ||
              status.startsWith('fg_error:') ||
              status.startsWith('rec_error:'))) {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'English voice મોડેલ શરૂ ન થયું. એકવાર internet જોડીને ફરી પ્રયાસ કરો.'
            : _languageCode == 'hi'
                ? 'English voice model शुरू नहीं हुआ। एक बार internet से जुड़कर फिर कोशिश करें।'
                : 'Could not start the English voice model. Connect to the internet once and try again.';
        unawaited(stopFastVoiceMode());
      }
      notifyListeners();
    };

    nativeBridge.onOverlayTapToggleMic = null;
    nativeBridge.onOverlayQuickAction = (action, compId) async {
      final target = compId == '29' ? CompanionType.c29 : CompanionType.c23;
      if (_activeCompanion != target) await switchCompanion(target);
      if (action == 'overlay_toggle_live') {
        if (isAnyLiveActive || _isGeminiLiveConnecting) {
          await stopVoiceSession();
        } else {
          await toggleLiveConversation();
        }
        await nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive);
      } else if (action == 'overlay_toggle_normal_mic') {
        if (isAnyLiveActive || _isGeminiLiveConnecting) {
          await stopVoiceSession();
        }
        if (_isListeningVoice) {
          await stopDuoMic();
        } else {
          await listenOnceForDuo();
        }
        await nativeBridge.updateOverlayQuickState(
          liveActive: isAnyLiveActive,
          reply: _isListeningVoice
              ? 'Normal mic is listening…'
              : 'Normal mic stopped.',
        );
      }
    };
    await nativeBridge.dispatchPendingOverlayQuickAction();
    nativeBridge.onOverlaySendText = (text) async {
      if (text.trim().isEmpty) return;
      await nativeBridge.updateOverlayQuickReply('Spedo is thinking…');
      await sendMessage(text, speakReply: false);
      await nativeBridge.updateOverlayQuickReply(
        _latestReplyBanner.isEmpty ? 'Message sent.' : _latestReplyBanner,
      );
    };
    unawaited(
        nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive));

    nativeBridge.onPhoneUnlocked = (compId, greeting) async {
      if (_isBusy || _isListeningVoice || greeting.trim().isEmpty) return;
      final target = compId == '29' ? CompanionType.c29 : CompanionType.c23;
      _latestReplyBanner = greeting;
      notifyListeners();
      await voiceService.speak(
        text: greeting,
        languageCode: _languageCode,
        companion: target,
        resumeWakeAfter: _wakeWordEnabled,
      );
    };

    nativeBridge.onProactiveEvent = (
      compId,
      message,
      emotionKey,
      shouldListen,
      eventType,
    ) async {
      final isPowerAlert = eventType == 'charging_start' ||
          eventType == 'charging_unplugged' ||
          eventType == 'battery_full' ||
          eventType == 'low_battery' ||
          eventType == 'overheat';
      if (_isLiveActive) return;
      if (!isPowerAlert && (_isBusy || _isListeningVoice)) return;
      final cleanMsg = message.trim();
      if (cleanMsg.isEmpty) return;
      final target = compId == '29' ? CompanionType.c29 : CompanionType.c23;
      final mappedEmotion = _mapEmotionKey(emotionKey);
      _latestReplyBanner = cleanMsg;
      await emotionEngine.triggerEmotion(
        mappedEmotion,
        reason: eventType,
        lockTask: true,
      );
      notifyListeners();
      await voiceService.speak(
        text: cleanMsg,
        languageCode: _languageCode,
        companion: target,
        resumeWakeAfter:
            !(shouldListen && !_isListeningVoice) && _wakeWordEnabled,
      );
      if (shouldListen &&
          _proactiveAutoListen &&
          _voiceSessionActive &&
          !_isBusy &&
          !_isLiveActive &&
          !_isFastVoiceActive) {
        await _tryAutoListenAfterCheckIn(cleanMsg);
      } else {
        await emotionEngine.triggerEmotion(
          CompanionEmotion.normal,
          reason: 'proactive_done',
        );
      }
    };

    final fbUser = firebaseService.currentUser;
    if (fbUser != null) {
      _isLoggedIn = true;
      _userEmail = fbUser.email ?? '';
      await _applyAuthenticatedProfileName(fbUser.displayName);
      unawaited(_bondStore.syncOptional(_bondProfile, fbUser.uid));
    } else {
      _isLoggedIn = false;
    }

    _authSub = firebaseService.authStateChanges.listen((event) async {
      final user = firebaseService.currentUser;
      if (user != null) {
        _isLoggedIn = true;
        _userEmail = user.email ?? '';
        await _applyAuthenticatedProfileName(user.displayName);
        await firebaseService.syncUserProfile(user, _languageCode);
        await _bondStore.syncOptional(_bondProfile, user.uid);
        await firebaseService.flushPendingHistory();
        final cloudDevices = await iotService.loadCloudDevices(
          authToken: firebaseService.accessToken,
        );
        if (cloudDevices != null) {
          _devices = cloudDevices;
          await iotService.saveDevices(_devices);
        }
      } else {
        _isLoggedIn = false;
        _userName = 'Spedo User';
        _userEmail = '';
      }
      notifyListeners();
    });

    _updateInfo = await firebaseService.checkAppUpdate();
    _configChannel = Supabase.instance.client
        .channel('spedo-app-config-live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'app_config',
          callback: (_) => refreshUpdateStatus(),
        )
        .subscribe();
    await firebaseService.flushPendingHistory();

    // Auto-sync live updates AND upload offline-queued searches whenever user turns ON internet
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      if (!hasNet) return;
      await refreshUpdateStatus();
      await firebaseService.flushPendingHistory();
      final user = firebaseService.currentUser;
      if (user != null) {
        await firebaseService.syncUserProfile(user, _languageCode);
      }
    });
    // Load saved profile avatar & default-ON overlay preference
    final uiPrefs = await SharedPreferences.getInstance();
    _overlayDesired = uiPrefs.getBool('spedo_overlay_desired') ?? true;
    final savedAvatar = uiPrefs.getString('spedo_user_avatar_path') ?? '';
    if (savedAvatar.isNotEmpty && File(savedAvatar).existsSync()) {
      _userAvatarPath = savedAvatar;
    }
    // Sync real Android overlay state (Default ON whenever permitted)
    _overlayEnabled = await nativeBridge.isOverlayActive();
    if (_overlayDesired && !_overlayEnabled) {
      final hasPerm = await nativeBridge.canDrawOverlays();
      if (hasPerm) {
        _overlayEnabled = await nativeBridge.startOverlay(activeCompanionId);
      }
    } else if (_overlayEnabled) {
      await nativeBridge.switchOverlayCompanion(activeCompanionId);
    }
    unawaited(nativeBridge.setOverlayLivingConfig(language: _languageCode));
    emotionEngine.start();
    notifyListeners();
  }

  Future<String> _buildPersonalLiveDeviceContext() async {
    try {
      final stats = await nativeBridge.getMobileDoctorStats();
      final pct = stats['batteryPct'] ?? 0;
      final now = DateTime.now();
      return 'time=${now.hour}:${now.minute.toString().padLeft(2, '0')}, battery=$pct%';
    } catch (_) {
      return '';
    }
  }

  Future<void> _handleVoiceQueryAndLoop(String query) async {
    if (!_isFastVoiceActive || _isLiveActive) {
      await sendMessage(query, speakReply: true);
      return;
    }

    final text = query.trim();
    if (text.isEmpty || _isBusy) return;
    final profileUpdates = _extractBondProfileUpdates(text);
    if (profileUpdates.isNotEmpty) {
      await updateBondProfileFields(
        name: profileUpdates['name'],
        nickname: profileUpdates['nickname'],
        studyOrWork: profileUpdates['studyOrWork'],
        hobbies: profileUpdates['hobbies'],
        dream: profileUpdates['dream'],
        preferredLanguage: profileUpdates['preferredLanguage'],
      );
    }
    final mySession = _fastVoiceSessionToken;
    await nativeBridge.pauseVoiceForTts();
    final youLabel = _languageCode == 'gu'
        ? 'તમે'
        : _languageCode == 'hi'
            ? 'आप'
            : 'You';

    final now = DateTime.now();
    _messages.add(
      ChatMessage(
        id: '${now.millisecondsSinceEpoch}_u',
        role: 'user',
        text: text,
        timestamp: now,
        source: 'user',
      ),
    );
    _isBusy = true;
    _latestReplyBanner = '$youLabel: $text';
    final lowerQ = text.toLowerCase();
    final isSearch = RegExp(
          r'\b(search|find|google|youtube|news|weather|price|wiki|who is|what is|latest)\b',
        ).hasMatch(lowerQ) ||
        lowerQ.contains('સર્ચ') ||
        lowerQ.contains('શોધ') ||
        lowerQ.contains('સમાચાર') ||
        lowerQ.contains('હવામાન') ||
        lowerQ.contains('खोज') ||
        lowerQ.contains('ढूंढ') ||
        lowerQ.contains('समाचार') ||
        lowerQ.contains('मौसम');
    _brainState = isSearch ? 'searching' : 'thinking';
    await emotionEngine.triggerEmotion(
      isSearch ? CompanionEmotion.advanceSearch : CompanionEmotion.thinking,
      reason: 'personal_live_think',
      lockTask: true,
    );
    notifyListeners();

    bool switchRequested = false;
    CompanionType? switchTarget;
    bool stopRequested = false;

    try {
      await observeBondStyleInstruction(text);
      final devCtx = await _buildPersonalLiveDeviceContext();
      final userPoolTurn = await aiBrainService.processQuery(
        query: text,
        languageCode: _languageCode,
        customApiKey: '',
        devices: _devices,
        companionId: activeCompanionId,
        userName: _userName,
        authToken: firebaseService.accessToken,
        bondContext: bondContext,
        masterSystemPrompt: buildMasterPrompt(),
        voicePoolAccounts: voicePoolRouter.accounts,
        voicePoolFallbackService: voicePoolRouter.fallbackService,
        userPoolOnly: true,
      );
      PersonalLiveTurn turn;
      if (userPoolTurn.source != 'no_user_provider') {
        turn = PersonalLiveTurn(
          reply: userPoolTurn.text,
          emotion: userPoolTurn.emotion.jsKey,
          source: userPoolTurn.source,
        );
      } else {
        turn = await _personalLive.requestTurn(
          query: text,
          companion: _activeCompanion,
          languageCode: _languageCode,
          userName: _userName,
          deviceContext: devCtx,
          authToken: firebaseService.accessToken,
          bondContext: bondContext,
        );
      }

      // Seamless offline / legacy fallback if personal_live endpoint unavailable
      if (turn.source == 'fallback_needed' || turn.reply.trim().isEmpty) {
        final fb = await aiBrainService.processQuery(
          query: text,
          languageCode: _languageCode,
          customApiKey: _customApiKey,
          devices: _devices,
          companionId: activeCompanionId,
          userName: _userName,
          authToken: firebaseService.accessToken,
          preferFastKnowledge: true,
          bondContext: bondContext,
          masterSystemPrompt: buildMasterPrompt(),
          voicePoolAccounts: voicePoolRouter.accounts,
          voicePoolFallbackService: voicePoolRouter.fallbackService,
        );
        turn = PersonalLiveTurn(
          reply: fb.text,
          emotion: fb.emotion.jsKey,
          source: fb.source,
        );
      }

      if (mySession != _fastVoiceSessionToken ||
          !_isFastVoiceActive ||
          _isLiveActive) {
        return;
      }

      final spokenReply = _brainEngine.polishReply(turn.reply);
      if (turn.action == 'switch_companion') {
        switchRequested = true;
        switchTarget =
            turn.target.contains('29') ? CompanionType.c29 : CompanionType.c23;
      } else if (turn.action == 'stop_live') {
        stopRequested = true;
      } else if (turn.action != 'none' && turn.action.isNotEmpty) {
        unawaited(executeCompanionAction(turn.action, turn.target));
      }

      final replyTime = DateTime.now();
      _messages.add(
        ChatMessage(
          id: '${replyTime.millisecondsSinceEpoch}_a',
          role: 'assistant',
          text: spokenReply,
          timestamp: replyTime,
          source: turn.source,
          emotion: turn.emotion,
        ),
      );
      _latestReplyBanner = '$youLabel: $text\n$activeCompanionId: $spokenReply';
      _isBusy = false;
      _brainState = 'speaking';
      final speakMood = turn.emotion == 'normal' || turn.emotion.isEmpty
          ? CompanionEmotion.speaking
          : _mapEmotionKey(turn.emotion);
      await emotionEngine.triggerEmotion(
        CompanionEmotion.speaking,
        reason: 'personal_live_speak',
        lockTask: true,
      );
      notifyListeners();
      unawaited(_persistChat());

      unawaited(
        firebaseService.logSearchHistory(
          query: text,
          reply: spokenReply,
          language: _languageCode,
          source: _isVoicePoolFallbackActive ? 'voice_pool' : turn.source,
          companion: activeCompanionId,
        ),
      );

      // Instant phone TTS (0 cloud TTS wait, 0 Gemini TTS quota!)
      if (spokenReply.trim().isNotEmpty) {
        await voiceService.speak(
          text: spokenReply,
          languageCode: _languageCode,
          companion: _activeCompanion,
          resumeWakeAfter: false,
        );
      }
      if (mySession != _fastVoiceSessionToken) return;

      if (speakMood != CompanionEmotion.speaking &&
          speakMood != CompanionEmotion.normal &&
          !stopRequested) {
        unawaited(
          emotionEngine.triggerEmotion(
            speakMood,
            reason: 'personal_live_mood',
            revertAfter: const Duration(milliseconds: 1400),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('SpedoPersonalLive', 'turn error', e, st);
      _latestReplyBanner = _isVoicePoolFallbackActive
          ? 'Connected voice providers are unavailable. Check account status and try again.'
          : 'Voice turn failed. Please try again.';
    } finally {
      _isBusy = false;
      if (!stopRequested) {
        _brainState = 'idle';
      }
      notifyListeners();
    }

    if (stopRequested) {
      await stopFastVoiceMode();
      return;
    }

    if (switchRequested &&
        switchTarget != null &&
        _isFastVoiceActive &&
        mySession == _fastVoiceSessionToken) {
      await switchCompanion(switchTarget);
      if (_isFastVoiceActive && mySession == _fastVoiceSessionToken) {
        final greet = _personalLive.buildOpeningGreeting(
          companion: switchTarget,
          languageCode: _languageCode,
          userName: _userName,
        );
        _latestReplyBanner = greet;
        await emotionEngine.triggerEmotion(
          CompanionEmotion.greeting,
          reason: 'handoff_greeting',
          lockTask: true,
        );
        notifyListeners();
        await voiceService.speak(
          text: greet,
          languageCode: _languageCode,
          companion: switchTarget,
          resumeWakeAfter: false,
        );
      }
    }

    if (_isFastVoiceActive &&
        !_isLiveActive &&
        mySession == _fastVoiceSessionToken) {
      await _rearmFastVoiceAfter(700);
    }
  }

  Future<void> _rearmFastVoiceAfter(int delayMs) async {
    await Future.delayed(Duration(milliseconds: delayMs));
    if (!_voiceSessionActive ||
        !_isFastVoiceActive ||
        _isLiveActive ||
        _isBusy ||
        _isListeningVoice) {
      return;
    }
    _isListeningVoice = true;
    _brainState = 'listening';
    await emotionEngine.triggerEmotion(
      CompanionEmotion.listening,
      reason: 'fast_voice',
      lockTask: true,
    );
    notifyListeners();
    final started = await voiceService.startLocalAlexaCommand(
      companion: _activeCompanion,
    );
    if (!started) {
      _isFastVoiceActive = false;
      _isListeningVoice = false;
      _brainState = 'idle';
      notifyListeners();
    }
  }

  Future<void> startFastVoiceMode({
    String? bannerMessage,
    bool speakGreeting = true,
    bool useVoicePoolFallback = false,
  }) async {
    final granted = await voiceService.ensureMicPermission();
    if (!granted || !_voiceSessionActive) return;
    // Instant Barge-In: cut off 23/29 immediately if currently speaking
    _fastVoiceSessionToken++;
    final loopToken = _fastVoiceSessionToken;
    _personalLive.cancelCurrentTurn();
    if (voiceService.isSpeaking) {
      await voiceService.stopSpeaking();
    }
    if (_isLiveActive) {
      await _stopActiveLiveEngine();
      _isLiveActive = false;
      _liveStatus = 'idle';
    }
    final wasFastActive = _isFastVoiceActive;
    _isVoicePoolFallbackActive = useVoicePoolFallback;
    _isFastVoiceActive = true;
    _fastVoiceSilenceRetries = 0;
    await nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive);
    // Prevent Vosk Wake Word from fighting the Live mic (kills ON/OFF flickering!)
    await nativeBridge.setWakeResumeSuppressed(true);
    if (!wasFastActive && !_wakeWasEnabledBeforeLive) {
      if (_wakeWordEnabled) {
        await nativeBridge.setWakeWordActive(false);
      }
    }
    final inputNotice = _languageCode == 'gu'
        ? 'Englishમાં બોલો; જવાબ પસંદ કરેલી ભાષામાં મળશે. "બસ" કહીને બંધ કરો.'
        : _languageCode == 'hi'
            ? 'English में बोलें; जवाब चुनी हुई भाषा में मिलेगा। "बंद करो" कहकर रोकें।'
            : 'Speak English; replies use your selected language. Say "stop" to end.';
    if (bannerMessage != null && bannerMessage.isNotEmpty) {
      _latestReplyBanner = '$bannerMessage\n$inputNotice';
    } else {
      _latestReplyBanner = 'Spedo Live ON — $inputNotice';
    }
    notifyListeners();

    if (speakGreeting && _isFastVoiceActive) {
      final greet = _personalLive.buildOpeningGreeting(
        companion: _activeCompanion,
        languageCode: _languageCode,
        userName: _userName,
      );
      _latestReplyBanner = greet;
      _brainState = 'speaking';
      await emotionEngine.triggerEmotion(
        CompanionEmotion.greeting,
        reason: 'personal_live_greet',
        lockTask: true,
      );
      notifyListeners();
      // Use instant local TTS for greeting so mic opens in <1s instead of stalling on cloud TTS!
      await voiceService.speak(
        text: greet,
        languageCode: _languageCode,
        companion: _activeCompanion,
        resumeWakeAfter: false,
      );
      if (!_isFastVoiceActive || loopToken != _fastVoiceSessionToken) return;
    }

    _latestReplyBanner = bannerMessage != null && bannerMessage.isNotEmpty
        ? '$bannerMessage\n$inputNotice'
        : 'Spedo Live ON — $inputNotice';
    _isListeningVoice = true;
    _brainState = 'listening';
    await emotionEngine.triggerEmotion(
      CompanionEmotion.listening,
      reason: 'fast_voice',
      lockTask: true,
    );
    notifyListeners();
    final started = await voiceService.startLocalAlexaCommand(
      companion: _activeCompanion,
    );
    if (!started) {
      await stopFastVoiceMode();
    }
  }

  Future<void> stopFastVoiceMode() => stopVoiceSession();

  Future<void> stopVoiceSession() async {
    _voiceSessionActive = false;
    _fastVoiceSessionToken++;
    _isFastVoiceActive = false;
    _isVoicePoolFallbackActive = false;
    _isListeningVoice = false;
    _isGeminiLiveConnecting = false;
    _liveStatus = 'idle';
    _stopLiveQuotaTimer();
    _personalLive.cancelCurrentTurn();
    _wakeWasEnabledBeforeLive = false;
    _wakeWordEnabled = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spedo_wake_enabled', false);
    await voiceService.stopSpeaking();
    await voiceService.stopLocalListening();
    await voiceService.stopListening();
    await _stopActiveLiveEngine();
    _isLiveActive = false;
    _isLiveKitActive = false;
    await nativeBridge.stopLiveAudio();
    await nativeBridge.setWakeWordActive(false);
    await nativeBridge.setWakeResumeSuppressed(false);
    await nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive);
    if (!_isBusy) _brainState = 'idle';
    await emotionEngine.triggerEmotion(CompanionEmotion.normal);
    notifyListeners();
  }

  Future<void> _resumeWakeWordIfAllowed() async {
    if (!_voiceSessionActive || !_wakeWordEnabled) return;
    await nativeBridge.setWakeWordActive(true);
  }

  Future<bool> listenOnceForDuo() async {
    _voiceSessionActive = true;
    final granted = await voiceService.ensureMicPermission();
    if (!granted || !_voiceSessionActive) return false;
    await voiceService.stopSpeaking();
    _isListeningVoice = true;
    _brainState = 'listening';
    notifyListeners();
    return voiceService.startAlexaCommand(
      companion: _activeCompanion,
      languageCode: _languageCode,
    );
  }

  Future<void> stopDuoMic() async {
    _voiceSessionActive = false;
    _isListeningVoice = false;
    await voiceService.stopListening();
    if (!_isBusy) _brainState = 'idle';
    notifyListeners();
  }

  Future<String> executeCompanionAction(String action, String target) async {
    final act = action.toLowerCase().trim();
    final tgt = target.trim();
    switch (act) {
      case 'youtube_play':
        if (tgt.isNotEmpty) {
          await nativeBridge.openYouTubeSearch(tgt);
          return 'Opened YouTube: $tgt';
        }
        return '';
      case 'open_app':
        if (tgt.isNotEmpty) {
          await nativeBridge.openAppByName(tgt);
          return 'Opened $tgt';
        }
        return '';
      case 'check_stats':
        final stats = await nativeBridge.getMobileDoctorStats();
        final pct = stats['batteryPct'] ?? 0;
        final freeGb = stats['freeStorageGb'] ?? '0';
        return 'Battery $pct%, Free $freeGb GB';
      case 'call_contact':
        if (tgt.isNotEmpty) {
          await nativeBridge.callContactByName(tgt);
          return 'Calling $tgt';
        }
        return '';
      case 'answer_call':
        await nativeBridge.answerPhoneCall();
        return 'Answered call';
      case 'end_call':
        await nativeBridge.endPhoneCall();
        return 'Ended call';
      case 'toggle_torch':
        await nativeBridge.toggleTorch(tgt.toLowerCase() != 'off');
        return 'Torch ${tgt.toLowerCase() != "off" ? "ON" : "OFF"}';
      case 'volume':
        await nativeBridge.adjustVolume(tgt.isNotEmpty ? tgt : 'up');
        return 'Volume $tgt';
      case 'brightness':
        await nativeBridge
            .setBrightness(tgt.toLowerCase() == 'low' ? 0.25 : 1.0);
        return 'Brightness $tgt';
      case 'go_back':
        await nativeBridge.performScreenAction('go_back');
        return 'Back';
      case 'go_home':
        await nativeBridge.performScreenAction('go_home');
        return 'Home';
      default:
        return '';
    }
  }

  Future<void> triggerSingleVoiceCommand() async {
    // Instant Barge-In: if 23/29 is mid-sentence, interrupt and listen immediately!
    if (_voiceSessionActive && (_isFastVoiceActive || _isListeningVoice)) {
      await stopVoiceSession();
      return;
    }
    _voiceSessionActive = true;
    if (voiceService.isSpeaking) {
      await startFastVoiceMode();
      return;
    }
    await startFastVoiceMode();
  }

  bool _isImageGenerationRequest(String text) {
    final lower = text.toLowerCase();
    return RegExp(
          r'\b(generate|create|draw|make)\b.*\b(image|picture|photo|artwork|poster|wallpaper)\b',
        ).hasMatch(lower) ||
        lower.contains('ઈમેજ બનાવ') ||
        lower.contains('ચિત્ર બનાવ') ||
        lower.contains('ઇમેજ બનાવ') ||
        ((lower.contains('બનાવી') || lower.contains('બનાવ')) &&
            (lower.contains('ઈમેજ') || lower.contains('ઇમેજ'))) ||
        lower.contains('तस्वीर बनाओ') ||
        lower.contains('इमेज बनाओ') ||
        lower.contains('चित्र बनाओ');
  }

  Future<String> _saveChatImage(ChatImageResult result) async {
    final bytes = result.imageBytes;
    if (bytes == null || bytes.isEmpty) return '';
    final appDirectory = await getApplicationDocumentsDirectory();
    final imageDirectory = Directory(
      '${appDirectory.path}${Platform.pathSeparator}spedo_chat_images',
    );
    await imageDirectory.create(recursive: true);
    final extension = switch (result.mimeType.toLowerCase()) {
      'image/jpeg' || 'image/jpg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    final file = File(
      '${imageDirectory.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}.$extension',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> sendImageMessage(
    String rawText, {
    String? imagePath,
    bool speakReply = false,
  }) async {
    if (!isFeatureEnabled('image_chat')) {
      _latestReplyBanner = _languageCode == 'gu'
          ? 'આ feature હાલમાં બંધ છે.'
          : _languageCode == 'hi'
              ? 'यह सुविधा अभी बंद है।'
              : 'This feature is currently disabled.';
      notifyListeners();
      return;
    }
    final text = rawText.trim();
    if (text.isEmpty || _isBusy) return;
    _isBusy = true;
    _brainState = 'thinking';
    notifyListeners();

    var keepReplyMood = false;
    try {
      String? durableSourcePath;
      if (imagePath != null && imagePath.trim().isNotEmpty) {
        final source = File(imagePath);
        if (await source.exists()) {
          final appDirectory = await getApplicationDocumentsDirectory();
          final imageDirectory = Directory(
            '${appDirectory.path}${Platform.pathSeparator}spedo_chat_images',
          );
          await imageDirectory.create(recursive: true);
          final extension = imagePath.split('.').last.toLowerCase();
          final safeExtension = RegExp(r'^[a-z0-9]{1,5}$').hasMatch(extension)
              ? extension
              : 'jpg';
          final target = File(
            '${imageDirectory.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_source.$safeExtension',
          );
          durableSourcePath = (await source.copy(target.path)).path;
        }
      }
      final userTime = DateTime.now();
      _messages.add(
        ChatMessage(
          id: '${userTime.microsecondsSinceEpoch}_u',
          role: 'user',
          text: text,
          timestamp: userTime,
          source: 'user',
          imagePath: durableSourcePath ?? imagePath,
        ),
      );
      notifyListeners();
      final generated = await const ChatImageService().generateOrEdit(
        apiKey: _customApiKey,
        prompt: text,
        sourceImagePath: durableSourcePath ?? imagePath,
      );
      final savedImagePath = await _saveChatImage(generated);
      final reply = generated.replyText.isNotEmpty
          ? generated.replyText
          : savedImagePath.isNotEmpty
              ? (_languageCode == 'gu'
                  ? 'ઇમેજ તૈયાર છે. નીચે જોઈ શકો છો.'
                  : _languageCode == 'hi'
                      ? 'इमेज तैयार है। नीचे देख सकते हैं।'
                      : 'Image is ready below.')
              : (_languageCode == 'gu'
                  ? 'Geminiએ આ વિનંતી માટે image બનાવી નથી.'
                  : _languageCode == 'hi'
                      ? 'Gemini ने इस अनुरोध के लिए इमेज नहीं बनाई।'
                      : 'Gemini did not create an image for this request.');
      final replyTime = DateTime.now();
      _messages.add(
        ChatMessage(
          id: '${replyTime.microsecondsSinceEpoch}_a',
          role: 'assistant',
          text: reply,
          timestamp: replyTime,
          source: 'gemini_image',
          imagePath: savedImagePath.isEmpty ? null : savedImagePath,
        ),
      );
      _latestReplyBanner = reply;
      _brainState = 'speaking';
      unawaited(_persistChat());
      notifyListeners();
      unawaited(firebaseService.logSearchHistory(
        query: text,
        reply: reply,
        language: _languageCode,
        source: 'gemini_image',
        companion: activeCompanionId,
      ));
      if (speakReply && reply.isNotEmpty) {
        await voiceService.speak(
          text: reply,
          languageCode: _languageCode,
          companion: _activeCompanion,
          resumeWakeAfter: _wakeWordEnabled,
        );
        keepReplyMood = true;
      }
    } catch (error, stackTrace) {
      AppLogger.error(
          'ChatImage', 'Image generation/edit failed', error, stackTrace);
      final replyTime = DateTime.now();
      final reply = error is ChatImageException
          ? error.message
          : (_languageCode == 'gu'
              ? 'Image બનાવવામાં અત્યારે તકલીફ આવી. API key, internet અને Gemini image access તપાસો.'
              : 'Image generation failed. Check the API key, internet, and Gemini image access.');
      _messages.add(
        ChatMessage(
          id: '${replyTime.microsecondsSinceEpoch}_a',
          role: 'assistant',
          text: reply,
          timestamp: replyTime,
          source: 'gemini_image_error',
        ),
      );
      _latestReplyBanner = reply;
      unawaited(_persistChat());
    } finally {
      _isBusy = false;
      _brainState = 'idle';
      if (!keepReplyMood) {
        await emotionEngine.triggerEmotion(CompanionEmotion.normal);
      }
      notifyListeners();
    }
  }

  Future<void> sendMessage(
    String rawText, {
    bool speakReply = true,
    List<AiFileAttachment> attachments = const [],
  }) async {
    final text = rawText.trim();
    if ((text.isEmpty && attachments.isEmpty) || _isBusy) return;
    if (text.isNotEmpty && attachments.isEmpty) {
      final profileUpdates = _extractBondProfileUpdates(text);
      if (profileUpdates.isNotEmpty) {
        await updateBondProfileFields(
          name: profileUpdates['name'],
          nickname: profileUpdates['nickname'],
          studyOrWork: profileUpdates['studyOrWork'],
          hobbies: profileUpdates['hobbies'],
          dream: profileUpdates['dream'],
          preferredLanguage: profileUpdates['preferredLanguage'],
        );
      }
    }
    if (attachments.isEmpty &&
        tvRemoteService.isConnected &&
        tvRemoteService.voiceControlEnabled) {
      try {
        final tvResult = await tvRemoteService.executeNaturalTvCommand(text);
        if (tvResult != null) {
          final now = DateTime.now();
          _messages.addAll([
            ChatMessage(
              id: '${now.microsecondsSinceEpoch}_u',
              role: 'user',
              text: text,
              timestamp: now,
              source: 'user',
            ),
            ChatMessage(
              id: '${now.microsecondsSinceEpoch}_tv',
              role: 'assistant',
              text: tvResult.reply,
              timestamp: now,
              source: 'tv_remote',
            ),
          ]);
          _latestReplyBanner = tvResult.reply;
          unawaited(_persistChat());
          notifyListeners();
          if (speakReply) {
            await voiceService.speak(
              text: tvResult.reply,
              languageCode: _languageCode,
              companion: _activeCompanion,
              resumeWakeAfter: _wakeWordEnabled,
            );
          }
          return;
        }
      } catch (error, stackTrace) {
        AppLogger.error(
            'SpedoProvider', 'TV command routing failed', error, stackTrace);
      }
    }
    if (attachments.isEmpty && _isImageGenerationRequest(text)) {
      await sendImageMessage(text, speakReply: speakReply);
      return;
    }

    final queryText = text.isEmpty ? 'Please review the attached files.' : text;
    final displayText = attachments.isEmpty
        ? queryText
        : '$queryText\n\nAttachments: ${attachments.map((file) => file.name).join(', ')}';
    final now = DateTime.now();
    _messages.add(
      ChatMessage(
        id: '${now.millisecondsSinceEpoch}_u',
        role: 'user',
        text: displayText,
        timestamp: now,
        source: 'user',
      ),
    );
    _isBusy = true;
    final lowerQ = text.toLowerCase();
    final isSearchQuery = RegExp(
          r'\b(search|find|google|youtube|news|weather|price|wiki|who is|what is|latest)\b',
        ).hasMatch(lowerQ) ||
        lowerQ.contains('સર્ચ') ||
        lowerQ.contains('શોધ') ||
        lowerQ.contains('સમાચાર') ||
        lowerQ.contains('હવામાન') ||
        lowerQ.contains('खोज') ||
        lowerQ.contains('ढूंढ') ||
        lowerQ.contains('समाचार') ||
        lowerQ.contains('मौसम');
    _brainState = isSearchQuery ? 'searching' : 'thinking';
    await emotionEngine.triggerEmotion(
      isSearchQuery
          ? CompanionEmotion.advanceSearch
          : CompanionEmotion.thinking,
      reason: isSearchQuery ? 'search_query' : 'query',
      lockTask: true,
    );
    notifyListeners();

    bool keepReplyMood = false;
    try {
      await observeBondStyleInstruction(queryText);
      final result = await aiBrainService.processQuery(
        query: queryText,
        languageCode: _languageCode,
        customApiKey: _customApiKey,
        devices: _devices,
        companionId: activeCompanionId,
        userName: _userName,
        authToken: firebaseService.accessToken,
        preferFastKnowledge: attachments.isEmpty && _isFastVoiceActive,
        bondContext: bondContext,
        masterSystemPrompt: buildMasterPrompt(),
        voicePoolAccounts: voicePoolRouter.accounts,
        voicePoolFallbackService: voicePoolRouter.fallbackService,
        attachments: attachments,
      );
      final replyText = _brainEngine.polishReply(result.text);

      final replyTime = DateTime.now();
      _messages.add(
        ChatMessage(
          id: '${replyTime.millisecondsSinceEpoch}_a',
          role: 'assistant',
          text: replyText,
          timestamp: replyTime,
          source: result.source,
          emotion: result.emotion.name,
        ),
      );
      _latestReplyBanner = replyText;
      _isBusy = false;
      _brainState = 'speaking';
      notifyListeners();
      unawaited(_persistChat());

      unawaited(
        firebaseService.logSearchHistory(
          query: text,
          reply: result.text,
          language: _languageCode,
          source: result.source,
          companion: activeCompanionId,
        ),
      );

      if (speakReply) {
        await emotionEngine.triggerEmotion(
          CompanionEmotion.speaking,
          reason: 'speaking',
          lockTask: true,
        );
        await voiceService.speak(
          text: result.text,
          languageCode: _languageCode,
          companion: _activeCompanion,
          resumeWakeAfter: _wakeWordEnabled,
        );
        if (result.emotion == CompanionEmotion.celebrating ||
            result.emotion == CompanionEmotion.happy ||
            result.emotion == CompanionEmotion.care ||
            result.emotion == CompanionEmotion.excited ||
            result.emotion == CompanionEmotion.proud) {
          keepReplyMood = true;
          unawaited(
            emotionEngine.triggerEmotion(
              result.emotion,
              reason: 'reply_mood',
              revertAfter: const Duration(milliseconds: 2200),
            ),
          );
        }
      }
    } catch (e, st) {
      AppLogger.error('SpedoProvider', 'sendMessage error', e, st);
      _latestReplyBanner = 'Command error occurred. Please try again.';
    } finally {
      _isBusy = false;
      _brainState = 'idle';
      if (!keepReplyMood) {
        await emotionEngine.triggerEmotion(CompanionEmotion.normal);
      }
      notifyListeners();
    }
  }

  void dismissReplyBanner() {
    _latestReplyBanner = '';
    notifyListeners();
  }

  Future<void> setLanguage(String code) async {
    _languageCode = code;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('spedo_lang', code);
    unawaited(nativeBridge.setOverlayLivingConfig(language: code));
    notifyListeners();
  }

  Future<void> switchCompanion(CompanionType type) async {
    _activeCompanion = type;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('spedo_companion', activeCompanionId);
    await nativeBridge.updateSpedoBoxMascot(activeCompanionId);
    _overlayEnabled = await nativeBridge.isOverlayActive();
    if (_overlayEnabled) {
      await nativeBridge.switchOverlayCompanion(activeCompanionId);
    }
    notifyListeners();
  }

  Future<void> toggleOverlay(bool enable) async {
    _overlayDesired = enable;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spedo_overlay_desired', enable);
    if (enable) {
      final hasPerm = await nativeBridge.canDrawOverlays();
      if (!hasPerm) {
        await nativeBridge.requestOverlayPermission();
        return;
      }
      final started = await nativeBridge.startOverlay(activeCompanionId);
      _overlayEnabled = started;
    } else {
      await nativeBridge.stopOverlay();
      _overlayEnabled = false;
    }
    notifyListeners();
  }

  Future<void> _stopActiveLiveEngine() async {
    if (_isLiveKitActive) {
      await _liveKitLive?.stop();
      _isLiveKitActive = false;
    } else {
      await _geminiLive?.stop();
    }
  }

  Future<void> switchLiveCompanion(CompanionType target) async {
    if (_activeCompanion == target && _isLiveActive) return;
    final wasLive = _isLiveActive;
    final wasGeminiLive = wasLive && !_isLiveKitActive;
    final keepWake = _wakeWasEnabledBeforeLive;
    if (wasLive) {
      _wakeWasEnabledBeforeLive = false;
      await _stopActiveLiveEngine();
      _isLiveActive = false;
      _liveStatus = 'idle';
    }
    await switchCompanion(target);
    if (wasLive) {
      await toggleLiveConversation(useGeminiLive: wasGeminiLive);
      if (_isLiveActive) {
        _wakeWasEnabledBeforeLive = keepWake;
      }
    }
  }

  void _startLiveQuotaTimer() {
    _liveQuotaTimer?.cancel();
    _liveQuotaTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!_isLiveActive) {
        _liveQuotaTimer?.cancel();
        return;
      }
      final usedSecs = await firebaseService.addLiveSecondsUsed(15);
      if (_voicePoolActiveAccountId.isNotEmpty) {
        await voicePoolRouter.recordGeminiLiveSeconds(
            _voicePoolActiveAccountId, 15);
      }
      final limitMin = _updateInfo.dailyLiveLimitMinutes;
      if (limitMin > 0 && usedSecs >= limitMin * 60) {
        _liveQuotaTimer?.cancel();
        await _stopActiveLiveEngine();
        await nativeBridge.stopLiveAudio();
        _isLiveActive = false;
        _liveStatus = 'idle';
        _brainState = 'idle';
        await nativeBridge.setWakeResumeSuppressed(false);
        if (_wakeWasEnabledBeforeLive) {
          _wakeWasEnabledBeforeLive = false;
          await _resumeWakeWordIfAllowed();
        }
        _latestReplyBanner = _languageCode == 'gu'
            ? 'આજની $limitMin મિનિટની Live limit પૂરી થઈ.'
            : _languageCode == 'hi'
                ? 'आज की $limitMin मिनट की Live लिमिट पूरी हुई।'
                : 'Daily $limitMin min Live limit reached.';
        notifyListeners();
      }
    });
  }

  void _stopLiveQuotaTimer() {
    _liveQuotaTimer?.cancel();
    _liveQuotaTimer = null;
  }

  Future<void> startInAppCall() async {
    if (_isLiveKitActive) return;
    if (_isFastVoiceActive) await stopFastVoiceMode();
    if (_isLiveActive && !_isLiveKitActive) await stopVoiceSession();
    await toggleLiveConversation();
  }

  Future<void> endInAppCall() async {
    if (_isLiveActive) {
      await stopVoiceSession();
    } else {
      await _liveKitLive?.stop();
    }
  }

  Future<void> setLiveMicrophoneMuted(bool muted) async {
    try {
      await _liveKitLive?.setMicrophoneMuted(muted);
    } catch (error) {
      _latestReplyBanner = 'Could not change microphone state: $error';
    }
    notifyListeners();
  }

  LiveKitLiveService _ensureLiveKitLive() {
    _liveKitLive ??= LiveKitLiveService()
      ..onStatus = (status) {
        _liveStatus = status;
        _isGeminiLiveConnecting = status == 'connecting';
        if (status == 'listening') {
          _brainState = 'listening';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.listening));
        } else if (status == 'speaking') {
          _brainState = 'speaking';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.speaking));
        } else if (status == 'idle') {
          _stopLiveQuotaTimer();
          _isLiveKitActive = false;
          _isLiveActive = false;
          _isGeminiLiveConnecting = false;
          _brainState = 'idle';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.normal));
        }
        notifyListeners();
      }
      ..onError = (error) {
        _latestReplyBanner = error;
        notifyListeners();
      }
      ..onUpdateUserProfile = (fields) {
        return updateBondProfileFields(
          name: fields['name']?.toString(),
          nickname: fields['nickname']?.toString(),
          studyOrWork:
              (fields['study_or_work'] ?? fields['studyWork'])?.toString(),
          hobbies: fields['hobbies']?.toString(),
          dream: fields['dream']?.toString(),
          preferredLanguage:
              (fields['preferred_language'] ?? fields['preferredLanguage'])
                  ?.toString(),
        );
      }
      ..onUnexpectedDisconnect = () {
        if (duoVoiceListener != null) return;
        _stopLiveQuotaTimer();
        _isLiveKitActive = false;
        _isLiveActive = false;
        _isGeminiLiveConnecting = false;
        _liveStatus = 'idle';
        _brainState = 'idle';
        unawaited(nativeBridge.stopLiveAudio());
        unawaited(nativeBridge.setWakeResumeSuppressed(false));
        if (_wakeWasEnabledBeforeLive) {
          _wakeWasEnabledBeforeLive = false;
          unawaited(_resumeWakeWordIfAllowed());
        }
        if (_latestReplyBanner.isEmpty) {
          _latestReplyBanner = _languageCode == 'gu'
              ? 'Spedo Live કનેક્શન તૂટ્યું — ફરી LIVE દબાવો.'
              : _languageCode == 'hi'
                  ? 'Spedo Live कनेक्शन टूटा — फिर से LIVE दबाएँ।'
                  : 'Spedo Live disconnected — tap LIVE again.';
        }
        notifyListeners();
      };
    return _liveKitLive!;
  }

  Future<void> toggleLiveConversation({bool useGeminiLive = false}) async {
    final liveFeatureKey = useGeminiLive ? 'gemini_live' : 'spedo_live';
    if (!_isLiveActive &&
        (!_updateInfo.enableVoice || !isFeatureEnabled(liveFeatureKey))) {
      _latestReplyBanner = _languageCode == 'gu'
          ? 'આ Live feature હાલમાં બંધ છે.'
          : _languageCode == 'hi'
              ? 'यह Live सुविधा अभी बंद है।'
              : 'This Live feature is currently disabled.';
      notifyListeners();
      return;
    }
    if (_isLiveActive) {
      final activeIsGeminiLive = !_isLiveKitActive;
      if (activeIsGeminiLive != useGeminiLive) {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'બીજો live mode શરૂ કરતાં પહેલાં હાલનો voice chat બંધ કરો.'
            : _languageCode == 'hi'
                ? 'दूसरा live mode शुरू करने से पहले मौजूदा voice chat बंद करें।'
                : 'End the active voice chat before starting the other live mode.';
        notifyListeners();
        return;
      }
      await stopVoiceSession();
      return;
    }

    if (_liveStatus == 'connecting') return;

    if (_isFastVoiceActive) {
      await stopFastVoiceMode();
      return;
    }

    _voiceSessionActive = true;

    // Main LIVE uses the LiveKit-backed Spedo voice engine. Gemini Live stays
    // on the adjacent button and follows the separate branch below.
    if (!useGeminiLive) {
      if (firebaseService.accessToken.isEmpty) {
        _liveStatus = 'idle';
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Spedo Live વાપરવા માટે ફરી લૉગ-ઇન કરો.'
            : _languageCode == 'hi'
                ? 'Spedo Live इस्तेमाल करने के लिए फिर से लॉग-इन करें।'
                : 'Sign in again to use Spedo Live.';
        notifyListeners();
        return;
      }

      final granted = await voiceService.ensureMicPermission();
      if (!granted) {
        _liveStatus = 'idle';
        notifyListeners();
        return;
      }
      await nativeBridge.setWakeResumeSuppressed(true);
      _wakeWasEnabledBeforeLive = _wakeWordEnabled;
      if (_wakeWordEnabled) {
        await voiceService.stopListening();
        await nativeBridge.setWakeWordActive(false);
      }
      await voiceService.stopSpeaking();

      final foregroundStarted = await nativeBridge.startLiveVoiceKeepAlive();
      if (!foregroundStarted) {
        _voiceSessionActive = false;
        _liveStatus = 'idle';
        await nativeBridge.setWakeResumeSuppressed(false);
        if (_wakeWasEnabledBeforeLive) {
          _wakeWasEnabledBeforeLive = false;
          await _resumeWakeWordIfAllowed();
        }
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Live Voice Chat માટે background service શરૂ ન થઈ.'
            : _languageCode == 'hi'
                ? 'Live Voice Chat के लिए background service शुरू नहीं हुई।'
                : 'Could not start the Live Voice Chat background service.';
        notifyListeners();
        return;
      }

      _isGeminiLiveConnecting = true;
      _liveStatus = 'connecting';
      await nativeBridge.updateOverlayQuickState(liveActive: true);
      _latestReplyBanner = _languageCode == 'gu'
          ? 'Spedo Live જોડાઈ રહ્યું છે...'
          : _languageCode == 'hi'
              ? 'Spedo Live जुड़ रहा है...'
              : 'Connecting Spedo Live...';
      notifyListeners();

      final liveKit = _ensureLiveKitLive();
      final ok = await liveKit.start(
        companionId: activeCompanionId,
        languageCode: _languageCode,
        userName: _userName,
        systemPromptOverride:
            buildBondPrompt(existingPrompt: _updateInfo.livePrompt),
        bondContext: bondContext,
      );
      _isLiveKitActive = ok;
      _isLiveActive = ok;
      _isGeminiLiveConnecting = false;
      await nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive);
      if (ok) {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Spedo Live ON — $activeCompanionId તમને સાંભળી રહ્યા છે!'
            : _languageCode == 'hi'
                ? 'Spedo Live ON — $activeCompanionId सुन रहे हैं!'
                : 'Spedo Live ON — $activeCompanionId is listening!';
        _startLiveQuotaTimer();
      } else {
        await nativeBridge.stopLiveAudio();
        _liveStatus = 'idle';
        _brainState = 'idle';
        await nativeBridge.setWakeResumeSuppressed(false);
        if (_wakeWasEnabledBeforeLive) {
          _wakeWasEnabledBeforeLive = false;
          await _resumeWakeWordIfAllowed();
        }
        if (liveKit.lastError.isNotEmpty) {
          _latestReplyBanner = liveKit.lastError;
        }
      }
      notifyListeners();
      return;
    }

    _geminiLive ??= GeminiLiveService(nativeBridge: nativeBridge)
      ..onStatus = (st) {
        _liveStatus = st;
        _isGeminiLiveConnecting = st == 'connecting' || st == 'waking';
        if (st == 'waking') {
          _latestReplyBanner = _languageCode == 'gu'
              ? 'Live Server જાગી રહ્યું છે — થોડી સેકન્ડ રાહ જુઓ...'
              : _languageCode == 'hi'
                  ? 'Live Server जाग रहा है — कुछ सेकंड रुकें...'
                  : 'Waking up Live Server — please wait...';
          _brainState = 'thinking';
        } else if (st == 'listening') {
          _brainState = 'listening';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.listening));
        } else if (st == 'working') {
          _brainState = 'working';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.working));
        } else if (st == 'speaking') {
          _brainState = 'speaking';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.speaking));
        } else if (st == 'idle') {
          _stopLiveQuotaTimer();
          _isLiveActive = false;
          _isGeminiLiveConnecting = false;
          _brainState = 'idle';
          unawaited(emotionEngine.triggerEmotion(CompanionEmotion.normal));
        }
        notifyListeners();
      }
      ..onError = (err) {
        _latestReplyBanner = err;
        notifyListeners();
      }
      ..onUnexpectedDisconnect = () {
        if (duoVoiceListener != null) return;
        unawaited(_recoverGeminiPool());
      }
      ..onUpdateUserProfile = (fields) {
        return updateBondProfileFields(
          name: fields['name']?.toString(),
          nickname: fields['nickname']?.toString(),
          studyOrWork:
              (fields['study_or_work'] ?? fields['studyWork'])?.toString(),
          hobbies: fields['hobbies']?.toString(),
          dream: fields['dream']?.toString(),
          preferredLanguage:
              (fields['preferred_language'] ?? fields['preferredLanguage'])
                  ?.toString(),
        );
      }
      ..onTranscriptTurn = (role, text) {
        final clean = text.trim();
        if (clean.isEmpty) return;
        if (_geminiVoiceHistory.isNotEmpty &&
            _geminiVoiceHistory.last['role'] == role &&
            _geminiVoiceHistory.last['text'] == clean) {
          return;
        }
        _geminiVoiceHistory.add({'role': role, 'text': clean});
        if (_geminiVoiceHistory.length > 10) {
          _geminiVoiceHistory.removeRange(0, _geminiVoiceHistory.length - 10);
        }
        if (role == 'user') {
          _pendingGeminiTranscriptQuery = clean;
          if (tvRemoteService.isConnected &&
              tvRemoteService.voiceControlEnabled) {
            _liveTranscriptTvQuery = clean;
            _liveTranscriptTvRoute =
                tvRemoteService.executeNaturalTvCommand(clean);
            unawaited(_liveTranscriptTvRoute!.then((result) {
              if (result != null) {
                _latestReplyBanner = result.reply;
                notifyListeners();
              }
            }));
          } else {
            _liveTranscriptTvRoute = null;
            _liveTranscriptTvQuery = '';
          }
        } else if (role == 'assistant' &&
            _pendingGeminiTranscriptQuery.isNotEmpty) {
          final query = _pendingGeminiTranscriptQuery;
          _pendingGeminiTranscriptQuery = '';
          unawaited(_logHistoryTurnOnce(
            query: query,
            reply: clean,
            source: 'gemini_live',
          ));
        }
      }
      ..onControlTv = (arguments) async {
        if (!tvRemoteService.isConnected ||
            !tvRemoteService.voiceControlEnabled) {
          return jsonEncode({
            'ok': false,
            'reason': !tvRemoteService.isConnected
                ? 'No TV or set-top box is connected.'
                : 'Voice TV Control is turned off.',
          });
        }
        final transcriptRoute = _liveTranscriptTvRoute;
        if (transcriptRoute != null) {
          final routed = await transcriptRoute;
          _liveTranscriptTvRoute = null;
          if (routed != null) {
            await firebaseService.logSearchHistory(
              query: _liveTranscriptTvQuery,
              reply: routed.reply,
              language: _languageCode,
              source: 'gemini_live_tool',
              companion: activeCompanionId,
            );
            return jsonEncode({
              'ok': true,
              'reply': routed.reply,
              'steps': routed.steps,
              'source': 'live_transcript',
            });
          }
        }
        final text = arguments['text']?.toString().trim() ?? '';
        final action = arguments['action']?.toString().trim() ?? '';
        final repeat = (arguments['repeat'] as num?)?.toInt() ?? 1;
        final submit = arguments['submit_enter'] == true;
        final ok = text.isNotEmpty
            ? await tvRemoteService.typeText(text, submitEnter: submit)
            : action.isNotEmpty
                ? await tvRemoteService.sendKey(action,
                    repeat: repeat.clamp(1, 15).toInt())
                : false;
        final reply = ok
            ? (text.isNotEmpty ? 'Sent text to the TV.' : 'Done on the TV.')
            : 'The TV action could not be completed.';
        if (ok) {
          await firebaseService.logSearchHistory(
            query: text.isNotEmpty ? 'TV text: $text' : 'TV action: $action',
            reply: reply,
            language: _languageCode,
            source: 'gemini_live_tool',
            companion: activeCompanionId,
          );
        }
        _latestReplyBanner = reply;
        notifyListeners();
        return jsonEncode({'ok': ok, 'reply': reply});
      }
      ..onToolCommand = (cmd) async {
        final reply = await aiBrainService.processQuery(
          query: cmd,
          languageCode: _languageCode,
          customApiKey: _customApiKey,
          devices: _devices,
          companionId: activeCompanionId,
          userName: _userName,
          authToken: firebaseService.accessToken,
          bondContext: bondContext,
          masterSystemPrompt: buildMasterPrompt(),
          voicePoolAccounts: voicePoolRouter.accounts,
          voicePoolFallbackService: voicePoolRouter.fallbackService,
        );
        _latestReplyBanner = reply.text;
        notifyListeners();
        unawaited(_logHistoryTurnOnce(
          query: cmd.trim(),
          reply: reply.text,
          source: 'gemini_live_tool',
        ));
        return reply.text;
      }
      ..onReadScreen = () async {
        final tree = await nativeBridge.getScreenTree();
        return jsonEncode(tree);
      }
      ..onNavigateDevice = (rawAct) async {
        const map = {
          'back': 'go_back',
          'go_back': 'go_back',
          'home': 'go_home',
          'go_home': 'go_home',
          'recents': 'open_recents',
          'open_recents': 'open_recents',
          'notifications': 'open_notifications',
          'open_notifications': 'open_notifications',
          'quick_settings': 'open_quick_settings',
          'open_quick_settings': 'open_quick_settings',
          'screenshot': 'take_screenshot',
          'take_screenshot': 'take_screenshot',
          'lock_screen': 'lock_screen',
        };
        final mapped = map[rawAct] ?? 'go_back';
        return nativeBridge.performScreenAction(mapped);
      }
      ..onClickScreenText = (text) async {
        return nativeBridge.clickScreenText(text);
      }
      ..onTypeScreenText = (text, hint) async {
        return nativeBridge.typeScreenText(text, targetHint: hint);
      }
      ..onReadNotifications = () async {
        final enabled = await nativeBridge.isNotificationAccessEnabled();
        if (!enabled) {
          return 'Notification Access is OFF. Ask user to enable Spedo AI Notification Reader in Settings.';
        }
        final list = await nativeBridge.getRecentNotifications(limit: 6);
        if (list.isEmpty) return 'No recent notifications.';
        return jsonEncode(list);
      }
      ..onQueueNotificationReply = (nid, replyText) async {
        JarvisSafetyGuard.instance.setPending(
          kind: 'notification_reply',
          summary: replyText,
          execute: () => nativeBridge.replyToNotification(nid, replyText),
        );
        return 'Reply "$replyText" staged for safety confirmation. Ask the user clearly if they want to send it (yes/no). When user confirms yes, call run_spedo_command with "confirm". If no, call run_spedo_command with "cancel".';
      }
      ..onSwitchCompanion = (targetId) async {
        final target = targetId == '29' ? CompanionType.c29 : CompanionType.c23;
        await switchLiveCompanion(target);
      }
      ..onStopLive = () async {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Live Voice Chat ચાલુ છે; બંધ કરવા Spedo AIનું Live button બંધ કરો.'
            : _languageCode == 'hi'
                ? 'Live Voice Chat चालू है; बंद करने के लिए Spedo AI का Live button बंद करें।'
                : 'Live Voice Chat stays on. Turn it off with the Live button in Spedo AI.';
        notifyListeners();
      };

    if (_isLiveActive) {
      _stopLiveQuotaTimer();
      await _geminiLive!.stop();
      _isLiveActive = false;
      _isGeminiLiveConnecting = false;
      _liveStatus = 'idle';
      _brainState = 'idle';
      await nativeBridge.setWakeResumeSuppressed(false);
      if (_wakeWasEnabledBeforeLive) {
        _wakeWasEnabledBeforeLive = false;
        await _resumeWakeWordIfAllowed();
      }
      notifyListeners();
      return;
    }

    if (_isFastVoiceActive) {
      await stopFastVoiceMode();
      return;
    }

    // Check per-user daily Live quota (configured from Spedo Control; 0 = unlimited)
    final limitMin = _updateInfo.dailyLiveLimitMinutes;
    if (_customApiKey.trim().isEmpty && limitMin > 0) {
      final usedSecs = await firebaseService.getTodayLiveSecondsUsed();
      if (usedSecs >= limitMin * 60) {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'આજની $limitMin મિનિટની Live limit પૂરી થઈ.'
            : _languageCode == 'hi'
                ? 'आज की $limitMin मिनट की Live लिमिट पूरी हुई।'
                : 'Daily $limitMin min Live limit reached.';
        notifyListeners();
        return;
      }
    }

    final granted = await voiceService.ensureMicPermission();
    if (!granted) {
      _liveStatus = 'idle';
      notifyListeners();
      return;
    }

    // Pause Vosk wake-word & suppress auto-resume to prevent Android mic conflict
    await nativeBridge.setWakeResumeSuppressed(true);
    _wakeWasEnabledBeforeLive = _wakeWordEnabled;
    if (_wakeWordEnabled) {
      await voiceService.stopListening();
      await nativeBridge.setWakeWordActive(false);
    }
    await voiceService.stopSpeaking();

    final foregroundStarted = await nativeBridge.startLiveVoiceKeepAlive();
    if (!foregroundStarted) {
      _voiceSessionActive = false;
      _liveStatus = 'idle';
      await nativeBridge.setWakeResumeSuppressed(false);
      if (_wakeWasEnabledBeforeLive) {
        _wakeWasEnabledBeforeLive = false;
        await _resumeWakeWordIfAllowed();
      }
      _latestReplyBanner = _languageCode == 'gu'
          ? 'Live Voice Chat માટે background service શરૂ ન થઈ.'
          : _languageCode == 'hi'
              ? 'Live Voice Chat के लिए background service शुरू नहीं हुई।'
              : 'Could not start the Live Voice Chat background service.';
      notifyListeners();
      return;
    }

    _isGeminiLiveConnecting = true;
    _liveStatus = 'connecting';
    await nativeBridge.updateOverlayQuickState(liveActive: true);
    _latestReplyBanner = _languageCode == 'gu'
        ? 'Gemini Live જોડાઈ રહ્યું છે...'
        : _languageCode == 'hi'
            ? 'Gemini Live जुड़ रहा है...'
            : 'Connecting Gemini Live...';
    notifyListeners();

    bool started = false;
    final geminiAccounts = voicePoolRouter.eligibleGemini;
    if (geminiAccounts.isNotEmpty) {
      for (final account in geminiAccounts) {
        started = await _geminiLive!.start(
          apiKey: account.apiKey,
          companionId: activeCompanionId,
          languageCode: _languageCode,
          userName: _userName,
          systemPromptOverride:
              buildBondPrompt(existingPrompt: _updateInfo.livePrompt),
          contextSummary: _geminiContextSummary(),
        );
        if (started) {
          _voicePoolActiveAccountId = account.id;
          _customApiKey = account.apiKey;
          await voicePoolRouter.setEngine('Gemini Live · ${account.label}');
          break;
        }
        final error = _geminiLive!.lastConnectError;
        await voicePoolRouter.markCooldown(account, error);
      }
    } else {
      final jwt = firebaseService.accessToken;
      if (jwt.isEmpty) {
        _isGeminiLiveConnecting = false;
        _liveStatus = 'idle';
        await nativeBridge.setWakeResumeSuppressed(false);
        if (_wakeWasEnabledBeforeLive) {
          _wakeWasEnabledBeforeLive = false;
          await _resumeWakeWordIfAllowed();
        }
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Gemini Live માટે Google લૉગ-ઇન જરૂરી છે.'
            : _languageCode == 'hi'
                ? 'Gemini Live के लिए Google लॉग-इन ज़रूरी है।'
                : 'Sign in with Google to use Gemini Live.';
        await nativeBridge.stopLiveAudio();
        notifyListeners();
        return;
      }
      // Try up to 2 distinct Gemini API keys (each minted token allows uses: 3 across models)
      final triedIndices = <int>[];
      for (int keyAttempt = 0; keyAttempt < 2; keyAttempt++) {
        final minted = await aiBrainService.fetchSupabaseLiveToken(
          authToken: jwt,
          excludeKeyIndices: triedIndices,
        );
        if (minted == null) break;
        triedIndices.add(minted.keyIndex);
        started = await _geminiLive!.start(
          ephemeralToken: minted.ephemeralToken,
          preferredModel: minted.model.isNotEmpty ? minted.model : null,
          companionId: activeCompanionId,
          languageCode: _languageCode,
          userName: _userName,
          systemPromptOverride:
              buildBondPrompt(existingPrompt: _updateInfo.livePrompt),
        );
        if (started) break;
        if (minted.totalGeminiKeys <= triedIndices.length) break;
      }
    }

    _isGeminiLiveConnecting = false;
    _isLiveActive = started;
    if (started) {
      _latestReplyBanner = _languageCode == 'gu'
          ? 'Gemini Live ON — $activeCompanionId તમને સાંભળી રહ્યા છે!'
          : _languageCode == 'hi'
              ? 'Gemini Live ON — $activeCompanionId सुन रहे हैं!'
              : 'Gemini Live ON — $activeCompanionId is listening!';
      _startLiveQuotaTimer();
    } else if (voicePoolRouter.eligibleFallback.isNotEmpty) {
      _liveStatus = 'idle';
      _isLiveActive = false;
      _isGeminiLiveConnecting = false;
      await voicePoolRouter.setEngine('Local STT · Provider LLM · Spedo TTS');
      await startFastVoiceMode(
        bannerMessage:
            'Gemini Live quota unavailable — local voice fallback active.',
        speakGreeting: false,
        useVoicePoolFallback: true,
      );
      return;
    } else {
      _liveStatus = 'idle';
      _brainState = 'idle';
      await nativeBridge.setWakeResumeSuppressed(false);
      if (_wakeWasEnabledBeforeLive) {
        _wakeWasEnabledBeforeLive = false;
        await _resumeWakeWordIfAllowed();
      }
      if (_latestReplyBanner.isEmpty ||
          _latestReplyBanner.contains('જોડાઈ રહ્યું છે') ||
          _latestReplyBanner.contains('जुड़ रहा है') ||
          _latestReplyBanner.contains('Connecting Gemini Live')) {
        _latestReplyBanner = _languageCode == 'gu'
            ? 'Gemini Live કનેક્ટ ન થયું — Gemini key તપાસો.'
            : _languageCode == 'hi'
                ? 'Gemini Live कनेक्ट नहीं हुआ — Gemini key जांचें।'
                : 'Gemini Live could not connect — check Gemini account status.';
      }
    }
    await nativeBridge.updateOverlayQuickState(liveActive: isAnyLiveActive);
    notifyListeners();
  }

  Future<void> toggleGeminiLiveConversation() =>
      toggleLiveConversation(useGeminiLive: true);

  Future<void> syncOverlayOnResume() async {
    if (!_overlayDesired) return;
    final active = await nativeBridge.isOverlayActive();
    if (active) {
      if (!_overlayEnabled) {
        _overlayEnabled = true;
        notifyListeners();
      }
      return;
    }
    final hasPerm = await nativeBridge.canDrawOverlays();
    if (hasPerm) {
      _overlayEnabled = await nativeBridge.startOverlay(activeCompanionId);
      notifyListeners();
    }
  }

  Future<void> setUserAvatarPath(String? sourcePath) async {
    final prefs = await SharedPreferences.getInstance();
    if (sourcePath == null || sourcePath.trim().isEmpty) {
      _userAvatarPath = '';
      await prefs.remove('spedo_user_avatar_path');
      notifyListeners();
      return;
    }
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final targetPath =
          '${docsDir.path}/spedo_user_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final copied = await File(sourcePath).copy(targetPath);
      if (_userAvatarPath.isNotEmpty && _userAvatarPath != copied.path) {
        final oldFile = File(_userAvatarPath);
        if (oldFile.existsSync()) {
          try {
            await oldFile.delete();
          } catch (_) {}
        }
      }
      _userAvatarPath = copied.path;
      await prefs.setString('spedo_user_avatar_path', copied.path);
      notifyListeners();
    } catch (e, st) {
      AppLogger.error('UserAvatar', 'Failed saving avatar photo', e, st);
    }
  }

  CompanionEmotion _mapEmotionKey(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'charging':
        return CompanionEmotion.charging;
      case 'celebrating':
        return CompanionEmotion.celebrating;
      case 'excited':
        return CompanionEmotion.excited;
      case 'greeting':
        return CompanionEmotion.greeting;
      case 'care':
        return CompanionEmotion.care;
      case 'proud':
        return CompanionEmotion.proud;
      case 'surprised':
        return CompanionEmotion.surprised;
      case 'curious':
        return CompanionEmotion.curious;
      case 'searching':
      case 'advance_search':
        return CompanionEmotion.advanceSearch;
      case 'hot':
        return CompanionEmotion.hot;
      case 'dizzy':
      case 'shake':
        return CompanionEmotion.dizzy;
      case 'tired':
      case 'tired_resting':
      case 'sleepy':
        return CompanionEmotion.tiredResting;
      case 'thinking':
        return CompanionEmotion.thinking;
      case 'working':
        return CompanionEmotion.working;
      case 'happy':
        return CompanionEmotion.happy;
      case 'music':
        return CompanionEmotion.happy;
      default:
        return CompanionEmotion.greeting;
    }
  }

  Future<void> _tryAutoListenAfterCheckIn(String promptText) async {
    if (!_voiceSessionActive || !_proactiveAutoListen) return;
    _isFastVoiceActive = true;
    _fastVoiceSilenceRetries = 0;
    _isListeningVoice = true;
    _brainState = 'listening';
    _latestReplyBanner = promptText;
    await emotionEngine.triggerEmotion(
      CompanionEmotion.listening,
      reason: 'proactive_listen',
      lockTask: true,
    );
    notifyListeners();
    final started = await voiceService.startLocalAlexaCommand(
      companion: _activeCompanion,
    );
    if (!started) {
      _isFastVoiceActive = false;
      _isListeningVoice = false;
      _brainState = 'idle';
      await emotionEngine.triggerEmotion(CompanionEmotion.normal);
      if (_wakeWordEnabled) {
        unawaited(_resumeWakeWordIfAllowed());
      }
      notifyListeners();
    }
  }

  Future<void> setProactiveVoiceEnabled(bool enabled) async {
    _proactiveVoiceEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spedo_proactive_voice', enabled);
    unawaited(
      nativeBridge.setOverlayLivingConfig(
        proactiveVoiceEnabled: enabled,
        language: _languageCode,
      ),
    );
    notifyListeners();
  }

  Future<void> setProactiveAutoListen(bool enabled) async {
    _proactiveAutoListen = enabled;
    _voiceSessionActive = enabled || _wakeWordEnabled || _isLiveActive;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spedo_proactive_auto_listen', enabled);
    notifyListeners();
  }

  Future<void> toggleWakeWord(bool enable) async {
    if (enable) {
      final granted = await voiceService.ensureMicPermission();
      if (!granted) return;
      _voiceSessionActive = true;
    } else if (!_isLiveActive && !_isFastVoiceActive) {
      _voiceSessionActive = false;
    }
    _wakeWordEnabled = enable;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('spedo_wake_enabled', enable);
    await nativeBridge.setWakeWordActive(enable);
    notifyListeners();
  }

  Future<void> clearLocalChatHistory() async {
    _messages.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_savedChatKey);

    final appDirectory = await getApplicationDocumentsDirectory();
    final imageDirectory = Directory(
      '${appDirectory.path}${Platform.pathSeparator}spedo_chat_images',
    );
    if (await imageDirectory.exists()) {
      await imageDirectory.delete(recursive: true);
    }
    notifyListeners();
  }

  Future<void> _logHistoryTurnOnce({
    required String query,
    required String reply,
    required String source,
  }) async {
    final cleanQuery = query.trim();
    final cleanReply = reply.trim();
    if (cleanQuery.isEmpty || cleanReply.isEmpty) return;

    final now = DateTime.now();
    _recentHistoryTurnLogs.removeWhere(
      (_, loggedAt) => now.difference(loggedAt) > const Duration(seconds: 20),
    );
    final key = '$cleanQuery\u0000$cleanReply';
    if (_recentHistoryTurnLogs.containsKey(key)) return;
    _recentHistoryTurnLogs[key] = now;
    unawaited(firebaseService.logSearchHistory(
      query: cleanQuery,
      reply: cleanReply,
      language: _languageCode,
      source: source,
      companion: activeCompanionId,
    ));
  }

  String _geminiContextSummary() {
    return _geminiVoiceHistory
        .take(10)
        .map((turn) => '${turn['role']}: ${turn['text']}')
        .join('\n');
  }

  Future<void> _recoverGeminiPool({bool forceRotate = false}) async {
    if (_isLiveKitActive ||
        _geminiLive == null ||
        _isVoicePoolFallbackActive ||
        _isGeminiPoolRecovering) {
      return;
    }
    _isGeminiPoolRecovering = true;
    try {
      _stopLiveQuotaTimer();
      final failedId = _voicePoolActiveAccountId;
      final failed = voicePoolRouter.accounts
          .where((account) => account.id == failedId)
          .firstOrNull;
      final error = _geminiLive!.lastConnectError;
      if (failed != null && error.isNotEmpty) {
        await voicePoolRouter.markCooldown(failed, error);
        await voicePoolRouter.markError(failed, error);
      }
      final candidates = voicePoolRouter.eligibleGemini
          .where((account) => !forceRotate || account.id != failedId)
          .toList();
      _isGeminiLiveConnecting = true;
      _isLiveActive = false;
      for (final account in candidates) {
        final started = await _geminiLive!.start(
          apiKey: account.apiKey,
          companionId: activeCompanionId,
          languageCode: _languageCode,
          userName: _userName,
          systemPromptOverride:
              buildBondPrompt(existingPrompt: _updateInfo.livePrompt),
          contextSummary: _geminiContextSummary(),
        );
        if (!started) {
          await voicePoolRouter.markCooldown(
              account, _geminiLive!.lastConnectError);
          continue;
        }
        _voicePoolActiveAccountId = account.id;
        _isGeminiLiveConnecting = false;
        _isLiveActive = true;
        _liveStatus = 'listening';
        _latestReplyBanner = 'Gemini Live reconnected with ${account.label}.';
        await voicePoolRouter.setEngine('Gemini Live · ${account.label}');
        _startLiveQuotaTimer();
        notifyListeners();
        return;
      }
      _isGeminiLiveConnecting = false;
      if (voicePoolRouter.eligibleFallback.isNotEmpty) {
        _wakeWasEnabledBeforeLive = false;
        _isLiveActive = false;
        await startFastVoiceMode(
          bannerMessage:
              'Gemini accounts cooling down — local voice fallback active.',
          speakGreeting: false,
          useVoicePoolFallback: true,
        );
        return;
      }
      _liveStatus = 'idle';
      _brainState = 'idle';
      await nativeBridge.setWakeResumeSuppressed(false);
      if (_wakeWasEnabledBeforeLive) {
        _wakeWasEnabledBeforeLive = false;
        await _resumeWakeWordIfAllowed();
      }
      _latestReplyBanner = error.isEmpty ? 'Gemini Live disconnected.' : error;
      notifyListeners();
    } finally {
      _isGeminiLiveConnecting = false;
      _isGeminiPoolRecovering = false;
    }
  }

  Future<void> _attemptReturnToGemini() async {
    if (!_isFastVoiceActive ||
        !_isVoicePoolFallbackActive ||
        voicePoolRouter.eligibleGemini.isEmpty) {
      return;
    }
    await stopFastVoiceMode();
    await toggleLiveConversation(useGeminiLive: true);
  }

  Future<void> saveCustomApiKey(String key) async {
    _customApiKey = key.trim();
    if (_customApiKey.isNotEmpty) {
      await addVoicePoolAccount(VoicePoolProvider.gemini, _customApiKey);
    } else {
      await voicePoolRouter.removeProvider(VoicePoolProvider.gemini);
    }
    notifyListeners();
  }

  Future<void> addVoicePoolAccount(
      VoicePoolProvider provider, String key) async {
    final account =
        await voicePoolRouter.addAccount(provider: provider, apiKey: key);
    if (provider == VoicePoolProvider.gemini && _customApiKey.isEmpty) {
      _customApiKey = account.apiKey;
    }
    notifyListeners();
  }

  Future<void> setVoicePoolEnabled(String id, bool enabled) async {
    await voicePoolRouter.setEnabled(id, enabled);
    final geminiAccounts = voicePoolRouter.eligibleGemini;
    if (geminiAccounts.isNotEmpty) _customApiKey = geminiAccounts.first.apiKey;
    if (!enabled && _voicePoolActiveAccountId == id && _isLiveActive) {
      unawaited(_recoverGeminiPool(forceRotate: true));
    }
    notifyListeners();
  }

  Future<void> moveVoicePoolAccount(String id, int offset) async {
    await voicePoolRouter.move(id, offset);
  }

  Future<void> removeVoicePoolAccount(String id) async {
    await voicePoolRouter.remove(id);
    if (_voicePoolActiveAccountId == id && _isLiveActive) {
      unawaited(_recoverGeminiPool(forceRotate: true));
    }
    final remainingGemini = voicePoolRouter.eligibleGemini;
    _customApiKey = remainingGemini.isEmpty ? '' : remainingGemini.first.apiKey;
    notifyListeners();
  }

  Future<bool> signInWithGoogle() async {
    final launched = await firebaseService.signInWithGoogle();
    if (launched) {
      final user = firebaseService.currentUser;
      if (user != null) {
        _isLoggedIn = true;
        _userEmail = user.email ?? '';
        await _applyAuthenticatedProfileName(user.displayName);
      }
    }
    return launched;
  }

  String? _validGoogleProfileName(String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty || name.toLowerCase() == 'spedo user') return null;
    return name;
  }

  bool _isUnsetProfileName(String value) {
    final name = value.trim().toLowerCase();
    return name.isEmpty || name == 'spedo user' || name == 'friend';
  }

  Future<void> _applyAuthenticatedProfileName(String? displayName) async {
    final googleName = _validGoogleProfileName(displayName);
    if (_isUnsetProfileName(_bondProfile.name) && googleName != null) {
      await saveBondProfile(_bondProfile.copyWith(name: googleName));
      return;
    }
    if (!_isUnsetProfileName(_bondProfile.name)) {
      _userName = _bondProfile.name.trim();
    } else {
      _userName = googleName ?? 'Spedo User';
    }
    notifyListeners();
  }

  Future<void> saveBondProfile(PersonalBondProfile profile) async {
    final normalized = profile.copyWith(updatedAt: DateTime.now());
    await _bondStore.saveLocal(normalized);
    _bondProfile = normalized;
    final user = firebaseService.currentUser;
    if (user != null) unawaited(_bondStore.syncOptional(normalized, user.uid));
    if (!_isUnsetProfileName(normalized.name)) {
      _userName = normalized.name.trim();
    }
    if (normalized.preferredLanguage.isNotEmpty) {
      _languageCode = normalized.preferredLanguage;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('spedo_lang', _languageCode);
    }
    final target =
        normalized.companionId == '29' ? CompanionType.c29 : CompanionType.c23;
    if (_activeCompanion != target) {
      _activeCompanion = target;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('spedo_companion', normalized.companionId);
      await nativeBridge.updateSpedoBoxMascot(normalized.companionId);
      _overlayEnabled = await nativeBridge.isOverlayActive();
      if (_overlayEnabled) {
        await nativeBridge.switchOverlayCompanion(normalized.companionId);
      }
    }
    unawaited(
      nativeBridge.setOverlayLivingConfig(
        livingEnabled: true,
        proactiveVoiceEnabled: _proactiveVoiceEnabled,
        language: _languageCode,
      ),
    );
    notifyListeners();
  }

  Future<bool> updateBondProfileFields({
    String? name,
    String? nickname,
    String? studyOrWork,
    String? hobbies,
    String? dream,
    String? preferredLanguage,
  }) async {
    String? clean(String? value) {
      final trimmed = value?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    }

    final nextName = clean(name);
    final nextNickname = clean(nickname);
    final nextStudyWork = clean(studyOrWork);
    final nextHobbies = clean(hobbies);
    final nextDream = clean(dream);
    final rawLanguage = clean(preferredLanguage);
    final language = switch (rawLanguage?.toLowerCase()) {
      'gu' || 'gujarati' || 'ગુજરાતી' => 'gu',
      'hi' || 'hindi' || 'हिंदी' || 'हिन्दी' => 'hi',
      'en' || 'english' => 'en',
      _ => null,
    };
    final usableName =
        nextName != null && !_isUnsetProfileName(nextName) ? nextName : null;

    if (usableName == null &&
        nextNickname == null &&
        nextStudyWork == null &&
        nextHobbies == null &&
        nextDream == null &&
        language == null) {
      return false;
    }

    final updated = _bondProfile.copyWith(
      name: usableName,
      nickname: nextNickname,
      studyWork: nextStudyWork,
      hobbies: nextHobbies,
      dream: nextDream,
      preferredLanguage: language,
    );
    await saveBondProfile(updated);
    return true;
  }

  Map<String, String> _extractBondProfileUpdates(String text) {
    String? firstMatch(List<RegExp> patterns) {
      for (final pattern in patterns) {
        final match = pattern.firstMatch(text);
        final value =
            match?.group(1)?.trim().replaceAll(RegExp(r'[,;.!?]+$'), '');
        if (value != null && value.isNotEmpty) return value;
      }
      return null;
    }

    final updates = <String, String>{};
    final name = firstMatch([
      RegExp(r'\bmy name is\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\bcall me\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\byou can call me\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\bmaru naam\s+(.+?)\s+(?:che|chhe)\b', caseSensitive: false),
      RegExp(r'મારું નામ\s*([^,.!?;]+?)(?:\s+છે|$)'),
      RegExp(r'मेरा नाम\s*([^,.!?;]+?)(?:\s+है|$)'),
    ]);
    if (name != null) updates['name'] = name;

    final nickname = firstMatch([
      RegExp(r'\bmy nickname is\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\bcall me by the nickname\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'મારું હુલામણું નામ\s*([^,.!?;]+?)(?:\s+છે|$)'),
      RegExp(r'मेरा निकनेम\s*([^,.!?;]+?)(?:\s+है|$)'),
    ]);
    if (nickname != null) updates['nickname'] = nickname;

    final studyWork = firstMatch([
      RegExp(r'\bi study\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\bi work (?:as|at)\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'\bmy study/work is\s+([^,.!?;]+)', caseSensitive: false),
      RegExp(r'હું\s+(.+?)\s+(?:ભણું છું|કામ કરું છું)'),
      RegExp(
          r'मैं\s+(.+?)\s+(?:पढ़ता हूँ|पढ़ती हूँ|काम करता हूँ|काम करती हूँ)'),
    ]);
    if (studyWork != null) updates['studyOrWork'] = studyWork;

    final hobbies = firstMatch([
      RegExp(r'\bmy hobbies (?:are|include)\s+([^.!?;]+)',
          caseSensitive: false),
      RegExp(r'મારા શોખ\s+(.+?)\s+છે'),
      RegExp(r'मेरे शौक\s+(.+?)\s+हैं'),
    ]);
    if (hobbies != null) updates['hobbies'] = hobbies;

    final dream = firstMatch([
      RegExp(r'\bmy dream is\s+([^.!?;]+)', caseSensitive: false),
      RegExp(r'\bi dream of\s+([^.!?;]+)', caseSensitive: false),
      RegExp(r'મારું સપનું\s+(.+?)\s+છે'),
      RegExp(r'मेरा सपना\s+(.+?)\s+है'),
    ]);
    if (dream != null) updates['dream'] = dream;

    final language = firstMatch([
      RegExp(
          r'\b(?:my preferred language is|speak to me in)\s+(Gujarati|Hindi|English|gu|hi|en)\b',
          caseSensitive: false),
      RegExp(r'મારી ભાષા\s+(ગુજરાતી|હિન્દી|અંગ્રેજી)'),
      RegExp(r'मेरी भाषा\s+(हिंदी|अंग्रेज़ी|अंग्रेजी)'),
    ]);
    if (language != null) updates['preferredLanguage'] = language;
    return updates;
  }

  String get bondContext => _brainEngine.buildBondContext(_bondProfile);

  String buildMasterPrompt({String existingPrompt = ''}) =>
      _brainEngine.buildMasterSystemPrompt(
        profile: _bondProfile,
        companionId: activeCompanionId,
        languageCode: _languageCode,
        conversationContext: _geminiContextSummary(),
        existingPrompt: existingPrompt,
      );

  String buildBondPrompt({String existingPrompt = ''}) =>
      buildMasterPrompt(existingPrompt: existingPrompt);

  Future<void> observeBondStyleInstruction(String text) async {
    final rules = _brainEngine.learnStyleRules(text, _bondProfile.styleRules);
    if (rules.length == _bondProfile.styleRules.length) return;
    await saveBondProfile(_bondProfile.copyWith(styleRules: rules));
  }

  Future<void> signOut() async {
    duoVoiceListener = null;
    duoTimeoutListener = null;
    _personalLive.cancelCurrentTurn();
    _personalLive.clearHistory();
    _stopLiveQuotaTimer();
    await nativeBridge.setWakeResumeSuppressed(false);
    if (_isLiveActive) {
      try {
        await _stopActiveLiveEngine();
      } catch (_) {}
      _isLiveActive = false;
      _liveStatus = 'idle';
    }
    if (_isFastVoiceActive) {
      await stopFastVoiceMode();
    } else if (_isListeningVoice) {
      await stopDuoMic();
    }
    await voiceService.stopSpeaking();
    await toggleOverlay(false);
    await toggleWakeWord(false);
    await firebaseService.signOut();
    _isLoggedIn = false;
    _userName = 'Spedo User';
    _userEmail = '';
    _brainState = 'idle';
    notifyListeners();
  }

  Future<void> addSpedoDevice(SpedoDevice device) async {
    _devices.removeWhere(
      (d) => d.ipAddress == device.ipAddress && d.pin == device.pin,
    );
    _devices.add(device);
    await iotService.saveDevices(_devices);
    notifyListeners();
  }

  Future<bool> addCloudDevice(String deviceId, String pairingCode) async {
    final channels = await iotService.pairCloudDevice(
      deviceId: deviceId,
      pairingCode: pairingCode,
      authToken: firebaseService.accessToken,
    );
    if (channels == null || channels.isEmpty) return false;
    final pairedId = channels.first.deviceId;
    _devices.removeWhere((device) => device.deviceId == pairedId);
    _devices.addAll(channels);
    await iotService.saveDevices(_devices);
    notifyListeners();
    return true;
  }

  Future<void> removeSpedoDevice(String id) async {
    _devices.removeWhere((d) => d.id == id);
    await iotService.saveDevices(_devices);
    notifyListeners();
  }

  Future<bool> toggleDevicePower(SpedoDevice device, bool turnOn) async {
    final ok = await iotService.toggleDevice(
      device,
      turnOn,
      authToken: firebaseService.accessToken,
    );
    if (ok) {
      final idx = _devices.indexWhere((d) => d.id == device.id);
      if (idx != -1) {
        _devices[idx] = _devices[idx].copyWith(isOn: turnOn);
        await iotService.saveDevices(_devices);
        notifyListeners();
      }
    }
    return ok;
  }

  void dismissAnnouncement() {
    _announcementDismissed = true;
    notifyListeners();
  }

  Future<void> refreshUpdateStatus() async {
    final prevAnnouncement = _updateInfo.announcement;
    _updateInfo = await firebaseService.checkAppUpdate();
    if (_updateInfo.announcement != prevAnnouncement &&
        _updateInfo.announcement.isNotEmpty) {
      _announcementDismissed = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _liveQuotaTimer?.cancel();
    tvRemoteService.removeListener(notifyListeners);
    voicePoolRouter.removeListener(notifyListeners);
    voicePoolRouter.dispose();
    _authSub?.cancel();
    _connSub?.cancel();
    final configChannel = _configChannel;
    if (configChannel != null) {
      unawaited(Supabase.instance.client.removeChannel(configChannel));
    }
    voiceService.dispose();
    emotionEngine.dispose();
    super.dispose();
  }
}
