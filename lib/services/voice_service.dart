import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';

class VoiceService {
  final FlutterTts _tts = FlutterTts();
  final NativeBridgeService nativeBridge;
  bool _ttsInitialized = false;
  bool _isSpeaking = false;
  bool _isListening = false;
  int _speechStopGen = 0;
  bool Function()? canStartListening;
  bool Function()? canResumeWakeWord;
  List<Map<String, String>> _cachedVoices = [];
  String _lastAppliedLocale = '';
  CompanionType? _lastAppliedCompanion;

  VoiceService({required this.nativeBridge});

  bool get isListening => _isListening;
  bool get isSpeaking => _isSpeaking;

  Future<void> _loadVoicesIfNeeded() async {
    if (_cachedVoices.isNotEmpty) return;
    try {
      final rawVoices = await _tts.getVoices;
      if (rawVoices is List) {
        _cachedVoices = rawVoices
            .whereType<Map>()
            .map(
              (v) => {
                'name': (v['name'] ?? '').toString(),
                'locale': (v['locale'] ?? '').toString(),
              },
            )
            .where((v) => v['name']!.isNotEmpty)
            .toList();
      }
    } catch (e) {
      debugPrint('TTS getVoices error: $e');
    }
  }

  Future<void> initTts() async {
    if (!_ttsInitialized) {
      try {
        try {
          await _tts.setEngine('com.google.android.tts');
        } catch (_) {}
        await _tts.awaitSpeakCompletion(true);
        await _tts.setVolume(1.0);
        try {
          // Silent warm-up flush so first real reply has zero Google TTS cold-start lag
          await _tts.setVolume(0.0);
          await _tts
              .speak(' ')
              .timeout(const Duration(milliseconds: 900), onTimeout: () => 0);
          await _tts.stop();
        } catch (_) {
        } finally {
          try {
            await _tts.setVolume(1.0);
          } catch (_) {}
        }
        _ttsInitialized = true;
      } catch (e) {
        debugPrint('TTS init error: $e');
      }
    }
    await _loadVoicesIfNeeded();
  }

  /// Automatically selects a distinct Warm Boy (23) or Warm Girl (29) voice for the locale.
  Future<void> _selectBestVoiceForCompanion({
    required String locale,
    required CompanionType companion,
  }) async {
    if (_cachedVoices.isEmpty) return;
    final langPrefix = locale.split('-').first.toLowerCase();
    final matching = _cachedVoices.where((v) {
      final loc = v['locale']!.toLowerCase().replaceAll('_', '-');
      return loc == locale.toLowerCase() || loc.startsWith('$langPrefix-');
    }).toList();

    if (matching.isEmpty) return;

    Map<String, String>? chosen;
    if (companion == CompanionType.c23) {
      // Prefer warm male voices (e.g., Google TTS gu-in-x-gum, hi-in-x-hid, en-in-x-end, male)
      for (final v in matching) {
        final n = v['name']!.toLowerCase();
        if (n.contains('male') && !n.contains('female') ||
            n.contains('gum') ||
            n.contains('gub') ||
            n.contains('hid') ||
            n.contains('hif') ||
            n.contains('end') ||
            n.contains('ene')) {
          chosen = v;
          break;
        }
      }
      chosen ??= matching.first;
    } else {
      // Prefer warm female voices (e.g., Google TTS gu-in-x-guf, hi-in-x-hie, en-in-x-ena, female)
      for (final v in matching) {
        final n = v['name']!.toLowerCase();
        if (n.contains('female') ||
            n.contains('guf') ||
            n.contains('gua') ||
            n.contains('hie') ||
            n.contains('hia') ||
            n.contains('ena') ||
            n.contains('enc')) {
          chosen = v;
          break;
        }
      }
      chosen ??= matching.length > 1 ? matching.last : matching.first;
    }

    try {
      await _tts.setVoice({
        'name': chosen['name']!,
        'locale': chosen['locale']!,
      });
    } catch (e) {
      debugPrint('TTS setVoice fallback: $e');
    }
  }

  Future<bool> ensureMicPermission() async {
    try {
      final status = await Permission.microphone.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Starts 100% Google-free Alexa-style Vosk command capture (with custom 23/29 chime)
  Future<bool> startAlexaCommand({
    required CompanionType companion,
    String languageCode = 'gu',
  }) async {
    final granted = await ensureMicPermission();
    if (!granted || !(canStartListening?.call() ?? true)) return false;
    await stopSpeaking();
    if (!(canStartListening?.call() ?? true)) return false;
    _isListening = true;
    await nativeBridge.startVoiceCommand(
      companion == CompanionType.c29 ? '29' : '23',
      languageCode: languageCode,
    );
    return true;
  }

  Future<bool> startLocalAlexaCommand({
    required CompanionType companion,
  }) async {
    final granted = await ensureMicPermission();
    if (!granted || !(canStartListening?.call() ?? true)) return false;
    await stopSpeaking();
    if (!(canStartListening?.call() ?? true)) return false;
    final started = await nativeBridge.startLocalVoiceCommand(
      companion == CompanionType.c29 ? '29' : '23',
    );
    _isListening = started;
    return started;
  }

  Future<void> stopListening() async {
    _isListening = false;
    await nativeBridge.stopVoiceCommand();
  }

  Future<void> stopLocalListening() async {
    _isListening = false;
    await nativeBridge.stopLocalVoiceCommand();
  }

  Future<void> speak({
    required String text,
    required String languageCode,
    required CompanionType companion,
    bool resumeWakeAfter = false,
  }) async {
    if (text.trim().isEmpty) return;
    await initTts();
    _isSpeaking = true;
    if (resumeWakeAfter) {
      await nativeBridge.pauseVoiceForTts();
    }
    try {
      final locale = languageCode == 'gu'
          ? 'gu-IN'
          : (languageCode == 'hi' || languageCode == 'sa')
              ? 'hi-IN'
              : 'en-IN';
      if (_lastAppliedLocale != locale || _lastAppliedCompanion != companion) {
        await _tts.setLanguage(locale);
        await _selectBestVoiceForCompanion(
          locale: locale,
          companion: companion,
        );
      }
      if (companion == CompanionType.c23) {
        await _tts.setPitch(0.56);
        await _tts.setSpeechRate(0.52);
      } else {
        await _tts.setPitch(1.30);
        await _tts.setSpeechRate(0.49);
      }
      _lastAppliedLocale = locale;
      _lastAppliedCompanion = companion;
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS speak error: $e');
    } finally {
      _isSpeaking = false;
      if (resumeWakeAfter && (canResumeWakeWord?.call() ?? true)) {
        await nativeBridge.resumeWakeWord();
      }
    }
  }

  Future<void> speakStudioOrFallback({
    required String text,
    required String languageCode,
    required CompanionType companion,
    String? studioAudioBase64,
    int sampleRate = 24000,
    bool resumeWakeAfter = false,
  }) async {
    final startGen = _speechStopGen;
    if (studioAudioBase64 != null && studioAudioBase64.isNotEmpty) {
      _isSpeaking = true;
      if (resumeWakeAfter) {
        await nativeBridge.pauseVoiceForTts();
      }
      try {
        final played = await nativeBridge.playBase64PcmWav(
          studioAudioBase64,
          sampleRate: sampleRate,
        );
        if (played || _speechStopGen != startGen) return;
      } catch (_) {
        if (_speechStopGen != startGen) return;
      } finally {
        _isSpeaking = false;
        if (resumeWakeAfter && (canResumeWakeWord?.call() ?? true)) {
          await nativeBridge.resumeWakeWord();
        }
      }
    }
    if (_speechStopGen != startGen) return;
    await speak(
      text: text,
      languageCode: languageCode,
      companion: companion,
      resumeWakeAfter: resumeWakeAfter,
    );
  }

  Future<void> stopSpeaking() async {
    _speechStopGen++;
    _isSpeaking = false;
    try {
      await nativeBridge.stopStudioAudio();
    } catch (_) {}
    try {
      await _tts.stop();
    } catch (_) {}
  }

  void dispose() {
    stopSpeaking();
  }
}
