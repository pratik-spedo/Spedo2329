import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativeBridgeService {
  static const MethodChannel _channel = MethodChannel('com.spedo.ai/native');

  void Function(String companionId)? onVoiceWake;
  void Function(String text, bool isFinal)? onVoiceCommand;
  void Function(String status)? onVoiceStatus;
  void Function(String companionId)? onOverlayTapToggleMic;
  void Function(String action, String companionId)? onOverlayQuickAction;
  final List<MapEntry<String, String>> _pendingOverlayQuickActions = [];
  void Function(String text)? onOverlaySendText;
  void Function(String companionId, String greeting)? onPhoneUnlocked;
  void Function(
    String companionId,
    String message,
    String emotion,
    bool shouldListen,
    String eventType,
  )? onProactiveEvent;
  void Function(Uint8List pcm)? onLiveMicChunk;
  void Function(Uri uri)? onOpenRouterCallback;

  NativeBridgeService() {
    _channel.setMethodCallHandler(_handleNativeCallback);
  }

  Future<dynamic> _handleNativeCallback(MethodCall call) async {
    try {
      final args = call.arguments as Map<dynamic, dynamic>? ?? {};
      switch (call.method) {
        case 'onVoiceWake':
          final comp = (args['companion'] ?? '23').toString();
          onVoiceWake?.call(comp);
          break;
        case 'onVoiceCommand':
          final text = (args['text'] ?? '').toString();
          final isFinal = args['isFinal'] == true;
          onVoiceCommand?.call(text, isFinal);
          break;
        case 'onVoiceStatus':
          final status = (args['status'] ?? 'idle').toString();
          onVoiceStatus?.call(status);
          break;
        case 'onOverlayTapToggleMic':
          final comp = (args['companion'] ?? '23').toString();
          onOverlayTapToggleMic?.call(comp);
          break;
        case 'overlay_toggle_live':
        case 'overlay_toggle_normal_mic':
          final comp = (args['companion'] ?? '23').toString();
          _dispatchOverlayQuickAction(call.method, comp);
          break;
        case 'overlay_send_text':
          onOverlaySendText?.call((args['text'] ?? '').toString());
          break;
        case 'onPhoneUnlocked':
          final comp = (args['companion'] ?? '23').toString();
          final greeting = (args['greeting'] ?? '').toString();
          onPhoneUnlocked?.call(comp, greeting);
          break;
        case 'onProactiveEvent':
          final comp = (args['companion'] ?? '23').toString();
          final message = (args['message'] ?? '').toString();
          final emotion = (args['emotion'] ?? 'happy').toString();
          final shouldListen = args['shouldListen'] == true;
          final eventType = (args['eventType'] ?? '').toString();
          onProactiveEvent?.call(
              comp, message, emotion, shouldListen, eventType);
          break;
        case 'onOpenRouterCallback':
          final raw = (args['uri'] ?? '').toString();
          final uri = Uri.tryParse(raw);
          if (uri != null) onOpenRouterCallback?.call(uri);
          break;
        case 'onLiveMicChunk':
          final raw = args['pcm'];
          if (raw is Uint8List) {
            onLiveMicChunk?.call(raw);
          }
          break;
      }
    } catch (e) {
      debugPrint('Native callback error: $e');
    }
  }

  Future<bool> canDrawOverlays() async {
    try {
      return await _channel.invokeMethod<bool>('canDrawOverlays') ?? false;
    } catch (e) {
      debugPrint('canDrawOverlays error: $e');
      return false;
    }
  }

  Future<void> requestOverlayPermission() async {
    try {
      await _channel.invokeMethod('requestOverlayPermission');
    } catch (e) {
      debugPrint('requestOverlayPermission error: $e');
    }
  }

  Future<bool> requestBatteryUnrestricted() async {
    try {
      return await _channel.invokeMethod<bool>('requestBatteryUnrestricted') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestNotificationPermission() async {
    try {
      await _channel.invokeMethod('requestNotificationPermission');
    } catch (e) {
      debugPrint('requestNotificationPermission error: $e');
    }
  }

  Future<bool> requestExactAlarmPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestExactAlarmPermission') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setAlarm({
    required int hour,
    required int minute,
    String message = 'Spedo AI Alarm',
  }) async {
    try {
      return await _channel.invokeMethod<bool>('setAlarm', {
            'hour': hour,
            'minute': minute,
            'message': message,
          }) ??
          false;
    } catch (e) {
      debugPrint('setAlarm error: $e');
      return false;
    }
  }

  Future<bool> scheduleReminder({
    required int delaySeconds,
    required String title,
    required String message,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('scheduleReminder', {
            'delaySeconds': delaySeconds,
            'title': title,
            'message': message,
          }) ??
          false;
    } catch (e) {
      debugPrint('scheduleReminder error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> getSystemDiagnostics() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getSystemDiagnostics',
      );
      if (raw == null) return {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return {};
    }
  }

  Future<String> callContactByName(String name) async {
    try {
      return await _channel.invokeMethod<String>('callContactByName', {
            'name': name,
          }) ??
          '';
    } catch (_) {
      return '';
    }
  }

  Future<bool> adjustVolume(String action) async {
    try {
      return await _channel.invokeMethod<bool>('adjustVolume', {
            'action': action,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setBrightness(double level) async {
    try {
      return await _channel.invokeMethod<bool>('setBrightness', {
            'level': level,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPinSpedoBox() async {
    try {
      return await _channel.invokeMethod<bool>('requestPinSpedoBox') ?? false;
    } catch (e) {
      debugPrint('requestPinSpedoBox error: $e');
      return false;
    }
  }

  Future<void> updateSpedoBoxMascot(String mascotId) async {
    try {
      await _channel.invokeMethod<bool>('updateSpedoBoxMascot', {
        'mascot': mascotId == '29' ? '29' : '23',
      });
    } catch (e) {
      debugPrint('updateSpedoBoxMascot error: $e');
    }
  }

  Future<bool> startOverlay(String companionId) async {
    try {
      return await _channel.invokeMethod<bool>('startOverlay', {
            'companion': companionId,
          }) ??
          false;
    } catch (e) {
      debugPrint('startOverlay error: $e');
      return false;
    }
  }

  Future<void> stopOverlay() async {
    try {
      await _channel.invokeMethod('stopOverlay');
    } catch (e) {
      debugPrint('stopOverlay error: $e');
    }
  }

  Future<void> updateOverlayEmotion(String emotionKey) async {
    try {
      await _channel.invokeMethod('updateOverlayEmotion', {
        'emotion': emotionKey,
      });
    } catch (e) {
      debugPrint('updateOverlayEmotion error: $e');
    }
  }

  Future<void> switchOverlayCompanion(String companionId) async {
    try {
      await _channel.invokeMethod('switchOverlayCompanion', {
        'companion': companionId,
      });
    } catch (e) {
      debugPrint('switchOverlayCompanion error: $e');
    }
  }

  static Future<void> setStudioDocked(bool enabled) async {
    try {
      await _channel.invokeMethod('setStudioDocked', {'enabled': enabled});
    } catch (e) {
      debugPrint('setStudioDocked error: $e');
    }
  }

  Future<void> setDuoOverlayMode(bool enabled) async {
    try {
      await _channel.invokeMethod('setDuoOverlayMode', {'enabled': enabled});
    } catch (_) {}
  }

  Future<void> setDuoActiveSpeaker(
    String speaker, {
    String emotion = 'speaking',
  }) async {
    try {
      await _channel.invokeMethod('setDuoActiveSpeaker', {
        'speaker': speaker,
        'emotion': emotion,
      });
    } catch (_) {}
  }

  Future<bool> playBase64PcmWav(
    String audioBase64, {
    int sampleRate = 24000,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('playBase64PcmWav', {
            'audioBase64': audioBase64,
            'sampleRate': sampleRate,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopStudioAudio() async {
    try {
      await _channel.invokeMethod('stopStudioAudio');
    } catch (_) {}
  }

  Future<void> setWakeResumeSuppressed(bool suppressed) async {
    try {
      await _channel.invokeMethod(
        'setWakeResumeSuppressed',
        {'suppressed': suppressed},
      );
    } catch (_) {}
  }

  Future<void> setOverlayLivingConfig({
    bool? livingEnabled,
    bool? proactiveVoiceEnabled,
    String? language,
  }) async {
    try {
      final args = <String, dynamic>{};
      if (livingEnabled != null) args['livingEnabled'] = livingEnabled;
      if (proactiveVoiceEnabled != null) {
        args['proactiveVoiceEnabled'] = proactiveVoiceEnabled;
      }
      if (language != null) args['language'] = language;
      await _channel.invokeMethod('setOverlayLivingConfig', args);
    } catch (e) {
      debugPrint('setOverlayLivingConfig error: $e');
    }
  }

  Future<void> setOverlayLook(double x, double y) async {
    try {
      await _channel.invokeMethod('setOverlayLook', {'x': x, 'y': y});
    } catch (e) {
      debugPrint('setOverlayLook error: $e');
    }
  }

  Future<bool> isAccessibilityEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isAccessibilityEnabled') ??
          false;
    } catch (e) {
      debugPrint('isAccessibilityEnabled error: $e');
      return false;
    }
  }

  Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (e) {
      debugPrint('openAccessibilitySettings error: $e');
    }
  }

  Future<Map<String, String>> getForegroundContext() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getForegroundContext',
      );
      if (raw == null) return {'package': '', 'snippet': ''};
      return {
        'package': (raw['package'] ?? '').toString(),
        'snippet': (raw['snippet'] ?? '').toString(),
      };
    } catch (_) {
      return {'package': '', 'snippet': ''};
    }
  }

  Future<bool> isOverlayActive() async {
    try {
      return await _channel.invokeMethod<bool>('isOverlayActive') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> performScreenAction(String action) async {
    try {
      return await _channel.invokeMethod<bool>('performScreenAction', {
            'action': action,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getScreenTree() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getScreenTree',
      );
      if (raw == null) {
        return {'ok': false, 'blocked': false, 'elements': <dynamic>[]};
      }
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return {'ok': false, 'blocked': false, 'elements': <dynamic>[]};
    }
  }

  Future<bool> clickScreenText(String text) async {
    try {
      return await _channel.invokeMethod<bool>('clickScreenText', {
            'text': text,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> typeScreenText(String text, {String targetHint = ''}) async {
    try {
      return await _channel.invokeMethod<bool>('typeScreenText', {
            'text': text,
            'targetHint': targetHint,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openSystemPanel(String panel) async {
    try {
      return await _channel.invokeMethod<bool>('openSystemPanel', {
            'panel': panel,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isNotificationAccessEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isNotificationAccessEnabled') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openNotificationAccessSettings() async {
    try {
      return await _channel.invokeMethod<bool>(
            'openNotificationAccessSettings',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> getRecentNotifications({
    int limit = 8,
  }) async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getRecentNotifications',
        {'limit': limit},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> replyToNotification(String id, String text) async {
    try {
      return await _channel.invokeMethod<bool>('replyToNotification', {
            'id': id,
            'text': text,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearNotificationCache() async {
    try {
      await _channel.invokeMethod('clearNotificationCache');
    } catch (_) {}
  }

  Future<bool> openYouTubeSearch(String query) async {
    try {
      return await _channel.invokeMethod<bool>('openYouTubeSearch', {
            'query': query,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppByName(String appName) async {
    try {
      return await _channel.invokeMethod<bool>('openAppByName', {
            'appName': appName,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppAndSearch(String appName, String query) async {
    try {
      return await _channel.invokeMethod<bool>('openAppAndSearch', {
            'appName': appName,
            'query': query,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> makePhoneCall(String number) async {
    try {
      return await _channel.invokeMethod<bool>('makePhoneCall', {
            'number': number,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> answerPhoneCall() async {
    try {
      return await _channel.invokeMethod<bool>('answerPhoneCall') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> endPhoneCall() async {
    try {
      return await _channel.invokeMethod<bool>('endPhoneCall') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestPhoneCallPermissions() async {
    try {
      await _channel.invokeMethod('requestPhoneCallPermissions');
    } catch (_) {}
  }

  Future<bool> sendWhatsAppMessage(
    String phone,
    String message, {
    bool autoSend = false,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('sendWhatsAppMessage', {
            'phone': phone,
            'message': message,
            'autoSend': autoSend,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> toggleTorch(bool enable) async {
    try {
      return await _channel.invokeMethod<bool>('toggleTorch', {
            'enable': enable,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openBluetoothSettings() async {
    try {
      await _channel.invokeMethod('openBluetoothSettings');
    } catch (_) {}
  }

  Future<void> openMobileDataSettings() async {
    try {
      await _channel.invokeMethod('openMobileDataSettings');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getMobileDoctorStats() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getMobileDoctorStats',
      );
      if (raw == null) return {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return {};
    }
  }

  Future<int> cleanAppCache() async {
    try {
      return await _channel.invokeMethod<int>('cleanAppCache') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> setWakeWordActive(bool active) async {
    try {
      await _channel.invokeMethod(
        active ? 'startWakeWordService' : 'stopWakeWordService',
      );
    } catch (_) {}
  }

  Future<void> startVoiceCommand(
    String companionId, {
    String languageCode = 'gu',
  }) async {
    try {
      await _channel.invokeMethod('startVoiceCommand', {
        'companion': companionId,
        'language': languageCode,
      });
    } catch (_) {}
  }

  Future<bool> startLocalVoiceCommand(String companionId) async {
    try {
      return await _channel.invokeMethod<bool>('startLocalVoiceCommand', {
            'companion': companionId,
          }) ??
          false;
    } catch (e) {
      debugPrint('startLocalVoiceCommand error: $e');
      return false;
    }
  }

  Future<void> stopVoiceCommand() async {
    try {
      await _channel.invokeMethod('stopVoiceCommand');
    } catch (_) {}
  }

  Future<void> stopLocalVoiceCommand() async {
    try {
      await _channel.invokeMethod('stopLocalVoiceCommand');
    } catch (e) {
      debugPrint('stopLocalVoiceCommand error: $e');
    }
  }

  Future<void> pauseVoiceForTts() async {
    try {
      await _channel.invokeMethod('pauseVoiceForTts');
    } catch (_) {}
  }

  Future<void> resumeWakeWord() async {
    try {
      await _channel.invokeMethod('resumeWakeWord');
    } catch (_) {}
  }

  Future<bool> playLocalWav(String path) async {
    try {
      final res =
          await _channel.invokeMethod<bool>('playLocalWav', {'path': path});
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopLocalWav() async {
    try {
      await _channel.invokeMethod('stopLocalWav');
    } catch (_) {}
  }

  Future<bool> startLiveAudio() async {
    try {
      return await _channel.invokeMethod<bool>('startLiveAudio') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startLiveVoiceKeepAlive() async {
    try {
      return await _channel.invokeMethod<bool>('startLiveVoiceKeepAlive') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> feedLiveAudio(Uint8List pcm) async {
    try {
      await _channel.invokeMethod<void>('feedLiveAudio', {'pcm': pcm});
    } catch (_) {}
  }

  Future<void> interruptLiveAudio() async {
    try {
      await _channel.invokeMethod<void>('interruptLiveAudio');
    } catch (_) {}
  }

  Future<bool> saveImageToGallery(
    Uint8List bytes, {
    String? fileName,
    String mimeType = 'image/jpeg',
  }) async {
    try {
      final name =
          fileName ?? 'spedo_${DateTime.now().millisecondsSinceEpoch}.jpg';
      return await _channel.invokeMethod<bool>('saveImageToGallery', {
            'bytes': bytes,
            'fileName': name,
            'mimeType': mimeType,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  void _dispatchOverlayQuickAction(String action, String companion) {
    final callback = onOverlayQuickAction;
    if (callback == null) {
      _pendingOverlayQuickActions.add(MapEntry(action, companion));
      return;
    }
    callback(action, companion);
  }

  Future<void> dispatchPendingOverlayQuickAction() async {
    final callback = onOverlayQuickAction;
    if (callback != null && _pendingOverlayQuickActions.isNotEmpty) {
      final queued = List<MapEntry<String, String>>.from(
        _pendingOverlayQuickActions,
      );
      _pendingOverlayQuickActions.clear();
      for (final request in queued) {
        callback(request.key, request.value);
      }
    }

    try {
      final pending = await _channel.invokeMapMethod<String, dynamic>(
        'consumePendingOverlayQuickAction',
      );
      if (pending == null) return;
      final action = (pending['action'] ?? '').toString();
      if (action != 'overlay_toggle_live' &&
          action != 'overlay_toggle_normal_mic') {
        return;
      }
      final companion = (pending['companion'] ?? '23').toString();
      onOverlayQuickAction?.call(action, companion);
    } catch (error) {
      debugPrint('dispatchPendingOverlayQuickAction error: $error');
    }
  }

  Future<void> updateOverlayQuickState({
    required bool liveActive,
    String? reply,
  }) async {
    try {
      await _channel.invokeMethod('updateOverlayQuickState', {
        'liveActive': liveActive,
        if (reply != null) 'reply': reply,
      });
    } catch (_) {}
  }

  Future<void> updateOverlayQuickReply(String reply) async {
    try {
      await _channel.invokeMethod('updateOverlayQuickReply', {'reply': reply});
    } catch (_) {}
  }

  Future<void> stopLiveAudio() async {
    try {
      await _channel.invokeMethod<void>('stopLiveAudio');
    } catch (_) {}
  }
}
