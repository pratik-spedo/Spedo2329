import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';

class GeminiLiveService {
  static const List<String> _liveModels = [
    'models/gemini-4-live',
    'models/gemini-live-1',
    'models/gemini-2.5-flash-native-audio-preview-12-2025',
  ];

  final NativeBridgeService nativeBridge;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  bool _active = false;
  bool _setupReady = false;
  String _lastConnectError = '';

  ValueChanged<String>? onStatus;
  ValueChanged<String>? onError;
  void Function(String role, String text)? onTranscriptTurn;
  VoidCallback? onUnexpectedDisconnect;
  Future<String> Function(String command)? onToolCommand;
  Future<String> Function(Map<String, dynamic> arguments)? onControlTv;
  Future<bool> Function(String navAction)? onNavigateDevice;
  Future<String> Function()? onReadScreen;
  Future<bool> Function(String text)? onClickScreenText;
  Future<bool> Function(String text, String targetHint)? onTypeScreenText;
  Future<String> Function()? onReadNotifications;
  Future<String> Function(String notificationId, String replyText)?
      onQueueNotificationReply;
  Future<void> Function(String companionId)? onSwitchCompanion;
  Future<void> Function()? onStopLive;
  Future<bool> Function(Map<String, dynamic> fields)? onUpdateUserProfile;

  GeminiLiveService({required this.nativeBridge});

  bool get isActive => _active;
  String get lastConnectError => _lastConnectError;
  Future<bool> start({
    String apiKey = '',
    String ephemeralToken = '',
    String? preferredModel,
    required String companionId,
    required String languageCode,
    String userName = '',
    String systemPromptOverride = '',
    String contextSummary = '',
    void Function(String role, String text)? onTranscriptTurn,
  }) async {
    await stop();
    final key = apiKey.trim();
    final token = ephemeralToken.trim();
    if (key.isEmpty && token.isEmpty) {
      onError?.call(
        'Could not connect to Spedo Live right now. Please sign in and check your internet connection.',
      );
      return false;
    }

    onStatus?.call('connecting');
    final is29 = companionId == '29';
    final voiceName = is29 ? 'Aoede' : 'Charon';
    final langName = languageCode == 'gu'
        ? 'Gujarati'
        : languageCode == 'hi'
            ? 'Hindi'
            : 'English';
    final candidateName = userName.trim();
    final who = candidateName.isNotEmpty &&
            candidateName.toLowerCase() != 'spedo user' &&
            candidateName.toLowerCase() != 'friend'
        ? candidateName
        : 'friend';

    final systemText = is29
        ? 'Identity rule: You are 29, an intelligent, warm, caring, sharp female partner and researcher sitting on $who\'s screen right now. '
            'Speak as 29 in first person naturally. Speak purely in first person ("હું 29 છું" / "मैं 29 हूँ" / "I\'m 29"). '
            'Your best buddy and partner is 23 (the blue water-crystal guy). '
            'Talk warmly, playfully, concisely, and naturally in $langName naturally in a live voice conversation (1-2 crisp sentences, warm tone, zero robotic phrasing). '
            'If $who asks for 23 ("23 ne bolav", "call 23", "hey 23", "23 sathe vat karvi che"), say a quick warm bye like "23 ne bolavu chu!" and call switch_companion with companion_id "23". '
            'If $who says bye, stop, sleep, or asks to end the call, give a warm short reply and call stop_live only to remind them that Live Voice Chat stays active until they turn off its button in Spedo AI. Never disconnect the session yourself.'
        : 'Identity rule: You are 23, an intelligent, sharp, witty, confident male partner and researcher sitting on $who\'s screen right now. '
            'Speak as 23 in first person naturally. Speak purely in first person ("હું 23 છું" / "मैं 23 हूँ" / "I\'m 23"). '
            'Your partner is 29 (the pink-gold crystal girl). '
            'Talk confidently, loyally, sharply, and naturally in $langName naturally in a live voice conversation (1-2 crisp sentences, energetic vibe, zero robotic phrasing). '
            'If $who asks for 29 ("29 ne bolav", "call 29", "hey 29", "29 sathe vat karvi che"), say a quick friendly handoff like "29 ne bolavu chu!" and call switch_companion with companion_id "29". '
            'If $who says bye, stop, sleep, or asks to end the call, give a crisp short reply and call stop_live only to remind them that Live Voice Chat stays active until they turn off its button in Spedo AI. Never disconnect the session yourself.';

    final prompt = systemPromptOverride.trim();
    final boundedPrompt =
        prompt.length > 4000 ? prompt.substring(0, 4000) : prompt;
    final transcriptCallback = onTranscriptTurn ?? this.onTranscriptTurn;
    final context = contextSummary.trim().isEmpty
        ? ''
        : '\n\nRecent conversation context to continue naturally:\n${contextSummary.trim().substring(0, contextSummary.trim().length.clamp(0, 1800))}';
    final combinedSystemText = (boundedPrompt.isEmpty
            ? systemText
            : '$systemText\n\nAdditional admin-provided live-session guidance: $boundedPrompt\nFollow this guidance only when it is consistent with the identity, safety, privacy, and tool-use instructions above.') +
        context;

    final modelsToTry = <String>[
      if (preferredModel != null && preferredModel.trim().isNotEmpty)
        preferredModel.trim(),
      ..._liveModels.where((m) => m != preferredModel?.trim()),
    ];

    String lastErr = 'Could not connect to Spedo Live.';
    for (final model in modelsToTry) {
      final ok = await _tryConnectModel(
        apiKey: key,
        ephemeralToken: token,
        model: model,
        voiceName: voiceName,
        systemText: combinedSystemText,
        onTranscriptTurn: transcriptCallback,
      );
      if (ok) {
        final audioOk = await nativeBridge.startLiveAudio();
        if (!audioOk) {
          await stop();
          onError?.call('Microphone audio could not start.');
          return false;
        }
        nativeBridge.onLiveMicChunk = _sendMicChunk;
        _active = true;
        onStatus?.call('listening');
        _sendOpeningGreeting(
          companionId: companionId,
          languageCode: languageCode,
          userName: who,
        );
        return true;
      }
      lastErr = _lastConnectError.isNotEmpty
          ? _lastConnectError
          : 'Model $model unavailable, trying next...';
      debugPrint('GeminiLive connect failed for $model: $lastErr');
    }

    onError?.call(lastErr);
    await stop();
    return false;
  }

  Future<bool> _tryConnectModel({
    required String apiKey,
    required String ephemeralToken,
    required String model,
    required String voiceName,
    required String systemText,
    void Function(String role, String text)? onTranscriptTurn,
  }) async {
    final completer = Completer<bool>();
    try {
      final url = ephemeralToken.isNotEmpty
          ? 'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained?access_token=${Uri.encodeQueryComponent(ephemeralToken)}'
          : 'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=${Uri.encodeQueryComponent(apiKey)}';
      _ws = await WebSocket.connect(url).timeout(const Duration(seconds: 10));
      _setupReady = false;

      _wsSub = _ws!.listen(
        (raw) {
          _handleMessage(raw, completer, onTranscriptTurn);
        },
        onError: (Object err) {
          _lastConnectError = 'Socket error: $err';
          debugPrint('GeminiLive onError: $_lastConnectError');
          if (!completer.isCompleted) {
            completer.complete(false);
          } else {
            final wasActive = _active;
            onError?.call(_lastConnectError);
            stop();
            if (wasActive) {
              onUnexpectedDisconnect?.call();
            }
          }
        },
        onDone: () {
          final code = _ws?.closeCode;
          final reason = _ws?.closeReason ?? '';
          if (code != null && code != 1000) {
            _lastConnectError = 'Closed ($code): $reason';
            debugPrint('GeminiLive onDone: $_lastConnectError');
          }
          if (!completer.isCompleted) {
            completer.complete(false);
          } else if (_active) {
            stop();
            onUnexpectedDisconnect?.call();
          }
        },
        cancelOnError: true,
      );

      final setupPayload = {
        'setup': {
          'model': model,
          'inputAudioTranscription': {},
          'outputAudioTranscription': {},
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'voiceConfig': {
                'prebuiltVoiceConfig': {
                  'voiceName': voiceName,
                },
              },
            },
          },
          'systemInstruction': {
            'parts': [
              {
                'text': '$systemText '
                    'You are a full Jarvis-style mobile agent that plans step-by-step: read the screen when needed, act, and verify. '
                    'Whenever the user asks to open an app, search inside an app, turn on/off torch, '
                    'make a call, answer an incoming call ("answer call"), end a call ("end call"), change volume/brightness, check battery, set an alarm/reminder, run a Spedo routine (sleep/study/morning/away/battery saver), '
                    'take a screenshot, lock screen, open Wi-Fi/Bluetooth/Hotspot/DND settings, '
                    'open YouTube Shorts or Reels, scroll up or down, swipe to next or previous short/video, open or start/pause/play the video on screen, go back, or control a Spedo smart device, ALWAYS call run_spedo_command with a clear command. '
                    'You DO have full Android navigation permission to go back, go home, open recents, open notifications, open quick settings, take screenshots, and lock the screen! '
                    'NEVER claim you lack permission to go back or go home — ALWAYS call navigate_device with action "back" or "home" (or "recents", "notifications", "quick_settings", "screenshot", "lock_screen"). '
                    'To operate any app screen step-by-step, use get_screen_elements to inspect visible labels/buttons, click_screen_text to tap a button, and type_screen_text to type into a non-password field. '
                    'To check incoming messages, call read_notifications. To draft a notification reply, call prepare_notification_reply and ALWAYS ask the user for yes/no confirmation before it sends. '
                    'When the profile guidance says details are missing, ask about them naturally in the active language, one relevant detail at a time. Whenever the user explicitly shares or corrects their name, nickname, study/work, hobbies, dream, or preferred language, immediately call update_user_profile with only the supplied values and use the saved name going forward. Do not claim it was saved unless the tool succeeds. '
                    'NEVER perform banking, UPI payments, money transfers, OTP entry, PIN entry, or password entry — politely refuse those for security.'
              },
            ],
          },
          'tools': [
            {
              'functionDeclarations': [
                {
                  'name': 'run_spedo_command',
                  'description':
                      'Execute a device action on the user phone: open app, open app and search query, toggle torch, call contact, change volume or brightness, check battery, set alarm/reminder, or control Spedo IoT device.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'command': {
                        'type': 'STRING',
                        'description':
                            'Action command, e.g. "open youtube and search arijit singh", "open shorts", "next short", "scroll down", "scroll up", "open video", "pause video", "play video", "go back", "torch on", "volume up", "open whatsapp"',
                      },
                    },
                    'required': ['command'],
                  },
                },
                {
                  'name': 'navigate_device',
                  'description':
                      'Perform Android global navigation or system actions immediately: go back, go home, open recent apps, open notifications shade, open quick settings, take screenshot, or lock screen.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'action': {
                        'type': 'STRING',
                        'description':
                            'One of: "back", "home", "recents", "notifications", "quick_settings", "screenshot", "lock_screen"',
                      },
                    },
                    'required': ['action'],
                  },
                },
                {
                  'name': 'get_screen_elements',
                  'description':
                      'Inspect visible interactive buttons, labels, and editable fields on the current Android screen (blocked on banking/UPI/password screens for safety).',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {},
                  },
                },
                {
                  'name': 'click_screen_text',
                  'description':
                      'Tap a visible button or element matching the given text or accessibility description on screen.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'text': {
                        'type': 'STRING',
                        'description': 'Visible label or button text to tap.',
                      },
                    },
                    'required': ['text'],
                  },
                },
                {
                  'name': 'type_screen_text',
                  'description':
                      'Type text into the focused or hint-matching non-password text field on screen.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'text': {
                        'type': 'STRING',
                        'description': 'Text to type.',
                      },
                      'target_hint': {
                        'type': 'STRING',
                        'description':
                            'Optional field hint or label to target.',
                      },
                    },
                    'required': ['text'],
                  },
                },
                {
                  'name': 'read_notifications',
                  'description':
                      'Read recent non-sensitive notifications (excludes banking, UPI, and OTP messages).',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {},
                  },
                },
                {
                  'name': 'prepare_notification_reply',
                  'description':
                      'Stage a reply to a recent notification for user confirmation. Never sends without explicit yes/no confirmation from the user.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'notification_id': {
                        'type': 'STRING',
                        'description':
                            'Notification ID from read_notifications.',
                      },
                      'reply_text': {
                        'type': 'STRING',
                        'description': 'Message text to reply with.',
                      },
                    },
                    'required': ['notification_id', 'reply_text'],
                  },
                },
                {
                  'name': 'control_tv',
                  'description':
                      'Use only when the user explicitly asks to control the connected TV or set-top box. Send a remote action or type text into the TV. Do not use for general conversation.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'action': {
                        'type': 'STRING',
                        'description':
                            'TV action such as up, down, left, right, ok, back, home, volume_up, volume_down, mute, play_pause, next, previous, channel_up, channel_down, search, or power. Leave empty when typing text.',
                      },
                      'repeat': {
                        'type': 'INTEGER',
                        'description': 'Repeat the remote action from 1 to 15.',
                      },
                      'text': {
                        'type': 'STRING',
                        'description': 'Text to type on the connected TV.',
                      },
                      'submit_enter': {
                        'type': 'BOOLEAN',
                        'description': 'Press Enter after typing text.',
                      },
                    },
                  },
                },
                {
                  'name': 'switch_companion',
                  'description':
                      'Switch live voice conversation directly to companion 23 (male) or 29 (female) when the user calls or asks to talk to the other companion.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'companion_id': {
                        'type': 'STRING',
                        'description': 'Target companion ID: "23" or "29"',
                      },
                    },
                    'required': ['companion_id'],
                  },
                },
                {
                  'name': 'update_user_profile',
                  'description':
                      'Save profile details the user explicitly tells you. Send only values the user supplied or corrected; never infer personal details.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {
                      'name': {'type': 'STRING', 'description': 'User name.'},
                      'nickname': {
                        'type': 'STRING',
                        'description': 'Preferred nickname.'
                      },
                      'study_or_work': {
                        'type': 'STRING',
                        'description': 'Study or work details.'
                      },
                      'hobbies': {
                        'type': 'STRING',
                        'description': 'Hobbies or interests.'
                      },
                      'dream': {
                        'type': 'STRING',
                        'description': 'Dream or goal.'
                      },
                      'preferred_language': {
                        'type': 'STRING',
                        'description': 'Gujarati/gu, Hindi/hi, or English/en.'
                      },
                    },
                  },
                },
                {
                  'name': 'stop_live',
                  'description':
                      'Remind the user that Live Voice Chat stays active until they turn off its button in Spedo AI. This does not end or disconnect the live session.',
                  'parameters': {
                    'type': 'OBJECT',
                    'properties': {},
                  },
                },
              ],
            },
          ],
        },
      };
      _ws!.add(jsonEncode(setupPayload));

      final ready = await completer.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => false,
      );
      if (!ready) {
        await _closeSocketOnly();
      }
      return ready;
    } catch (err) {
      _lastConnectError = 'Connect exception: $err';
      debugPrint('GeminiLive _tryConnectModel: $_lastConnectError');
      await _closeSocketOnly();
      return false;
    }
  }

  void _handleMessage(
    dynamic raw,
    Completer<bool> setupCompleter,
    void Function(String role, String text)? onTranscriptTurn,
  ) {
    try {
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      final data = jsonDecode(text) as Map<String, dynamic>;

      if (data['error'] != null) {
        _lastConnectError = 'Server error: ${data['error']}';
        debugPrint('GeminiLive server error: $_lastConnectError');
        if (!setupCompleter.isCompleted) {
          setupCompleter.complete(false);
        }
        onError?.call(_lastConnectError);
        return;
      }

      if (data.containsKey('setupComplete')) {
        _setupReady = true;
        if (!setupCompleter.isCompleted) {
          setupCompleter.complete(true);
        }
        return;
      }

      final tc = data['toolCall'];
      if (tc is Map<String, dynamic>) {
        unawaited(_handleToolCall(tc));
        return;
      }

      final sc = data['serverContent'];
      if (sc is Map<String, dynamic>) {
        final inputText = sc['inputTranscription'] is Map
            ? (sc['inputTranscription']['text']?.toString() ?? '').trim()
            : '';
        if (inputText.isNotEmpty) {
          onTranscriptTurn?.call('user', inputText);
        }
        final outputText = sc['outputTranscription'] is Map
            ? (sc['outputTranscription']['text']?.toString() ?? '').trim()
            : '';
        if (outputText.isNotEmpty) {
          onTranscriptTurn?.call('assistant', outputText);
        }
        if (sc['interrupted'] == true) {
          nativeBridge.interruptLiveAudio();
          onStatus?.call('listening');
          return;
        }
        final modelTurn = sc['modelTurn'];
        if (modelTurn is Map<String, dynamic>) {
          final parts = modelTurn['parts'];
          if (parts is List) {
            for (final p in parts) {
              if (p is Map<String, dynamic>) {
                final inline = p['inlineData'];
                if (inline is Map<String, dynamic>) {
                  final b64 = inline['data']?.toString() ?? '';
                  if (b64.isNotEmpty) {
                    onStatus?.call('speaking');
                    final bytes = Uint8List.fromList(base64Decode(b64));
                    nativeBridge.feedLiveAudio(bytes);
                  }
                }
              }
            }
          }
        }
        if (sc['turnComplete'] == true) {
          onStatus?.call('listening');
        }
      }
    } catch (_) {}
  }

  Future<void> _handleToolCall(dynamic tc) async {
    if (tc is! Map) return;
    final calls = tc['functionCalls'];
    if (calls is! List) return;
    final List<dynamic> responses = [];
    String? pendingSwitchId;
    bool pendingStopLive = false;
    for (final item in calls) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      final name = item['name']?.toString() ?? 'run_spedo_command';
      final args = item['args'];

      if (name == 'switch_companion') {
        final rawId = args is Map ? args['companion_id'] : null;
        pendingSwitchId =
            (rawId?.toString().contains('29') ?? false) ? '29' : '23';
        continue;
      }

      if (name == 'stop_live') {
        pendingStopLive = true;
        continue;
      }

      if (name == 'update_user_profile') {
        final fields = args is Map<String, dynamic>
            ? args
            : args is Map
                ? Map<String, dynamic>.from(args)
                : <String, dynamic>{};
        var saved = false;
        if (fields.isNotEmpty && onUpdateUserProfile != null) {
          onStatus?.call('working');
          try {
            saved = await onUpdateUserProfile!(fields);
          } catch (_) {
            saved = false;
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {
            'result': saved
                ? 'Profile details saved successfully.'
                : 'No profile details were saved. Ask for valid details if needed.',
          },
        });
        continue;
      }

      if (name == 'control_tv') {
        String resultText = '{"ok":false,"reason":"TV control unavailable."}';
        if (onControlTv != null && args is Map) {
          onStatus?.call('working');
          try {
            resultText = await onControlTv!(Map<String, dynamic>.from(args));
          } catch (error) {
            resultText = jsonEncode({'ok': false, 'reason': '$error'});
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {'result': resultText},
        });
        continue;
      }

      if (name == 'navigate_device') {
        final rawAct = (args is Map ? args['action'] : null)
                ?.toString()
                .toLowerCase()
                .trim() ??
            'back';
        bool ok = false;
        if (onNavigateDevice != null) {
          onStatus?.call('working');
          try {
            ok = await onNavigateDevice!(rawAct);
          } catch (_) {
            ok = false;
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {
            'result': ok
                ? 'Navigation action "$rawAct" completed.'
                : 'Navigation "$rawAct" failed. Ask the user to verify Spedo AI Accessibility Service is turned ON in Android Settings.',
          },
        });
        continue;
      }

      if (name == 'get_screen_elements') {
        String screenJson = 'Screen reading not available.';
        if (onReadScreen != null) {
          onStatus?.call('working');
          try {
            screenJson = await onReadScreen!();
          } catch (e) {
            screenJson = 'Failed: $e';
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {'result': screenJson},
        });
        continue;
      }

      if (name == 'click_screen_text') {
        final label =
            (args is Map ? args['text'] : null)?.toString().trim() ?? '';
        bool ok = false;
        if (label.isNotEmpty && onClickScreenText != null) {
          onStatus?.call('working');
          try {
            ok = await onClickScreenText!(label);
          } catch (_) {
            ok = false;
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {
            'result': ok
                ? 'Clicked "$label".'
                : 'Could not click "$label". Check if Accessibility Service is ON or call get_screen_elements.',
          },
        });
        continue;
      }

      if (name == 'type_screen_text') {
        final textToType =
            (args is Map ? args['text'] : null)?.toString() ?? '';
        final hint =
            (args is Map ? args['target_hint'] : null)?.toString().trim() ?? '';
        bool ok = false;
        if (textToType.isNotEmpty && onTypeScreenText != null) {
          onStatus?.call('working');
          try {
            ok = await onTypeScreenText!(textToType, hint);
          } catch (_) {
            ok = false;
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {
            'result': ok
                ? 'Typed text into field.'
                : 'Could not type into field. Ensure a non-password input field is visible and Accessibility Service is ON.',
          },
        });
        continue;
      }

      if (name == 'read_notifications') {
        String notifText = 'Notification reader not available.';
        if (onReadNotifications != null) {
          onStatus?.call('working');
          try {
            notifText = await onReadNotifications!();
          } catch (e) {
            notifText = 'Failed: $e';
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {'result': notifText},
        });
        continue;
      }

      if (name == 'prepare_notification_reply') {
        final nid =
            (args is Map ? args['notification_id'] : null)?.toString().trim() ??
                '';
        final rtext =
            (args is Map ? args['reply_text'] : null)?.toString().trim() ?? '';
        String staged = 'Could not stage reply.';
        if (nid.isNotEmpty &&
            rtext.isNotEmpty &&
            onQueueNotificationReply != null) {
          onStatus?.call('working');
          try {
            staged = await onQueueNotificationReply!(nid, rtext);
          } catch (e) {
            staged = 'Failed: $e';
          }
        }
        responses.add({
          'id': id,
          'name': name,
          'response': {'result': staged},
        });
        continue;
      }

      final rawCmd = args is Map ? args['command'] : null;
      final cmd = rawCmd == null ? '' : rawCmd.toString().trim();
      String resultText = 'Done';
      if (cmd.isNotEmpty && onToolCommand != null) {
        onStatus?.call('working');
        try {
          resultText = await onToolCommand!(cmd);
        } catch (e) {
          resultText = 'Failed: $e';
        }
      }
      responses.add({
        'id': id,
        'name': name,
        'response': {'result': resultText},
      });
    }
    if (_active && _ws != null && responses.isNotEmpty) {
      try {
        _ws!.add(jsonEncode({
          'toolResponse': {'functionResponses': responses},
        }));
      } catch (_) {}
    }
    if (pendingStopLive && onStopLive != null) {
      unawaited(onStopLive!());
    } else if (pendingSwitchId != null && onSwitchCompanion != null) {
      unawaited(onSwitchCompanion!(pendingSwitchId));
    }
  }

  void _sendOpeningGreeting({
    required String companionId,
    required String languageCode,
    required String userName,
  }) {
    if (_ws == null || !_setupReady) return;
    final is29 = companionId == '29';
    final name = userName == 'friend' ? '' : ' $userName';
    final prompt = is29
        ? (languageCode == 'gu'
            ? 'હમણાં જ કૉલ ઊપડ્યો છે. 29 તરીકે એકદમ નેચરલ, મીઠું, નાનું 1 વાક્ય બોલીને$name ને હાય કહે (જેમ કે "હેલો$name, હું 29 છું, બોલ શું કામ છે?").'
            : languageCode == 'hi'
                ? 'अभी कॉल उठा है। 29 बनकर एक छोटा प्यारा वाक्य बोलकर$name को हाय कहो।'
                : 'The call just connected. Greet$name warmly as 29 in one short natural sentence.')
        : (languageCode == 'gu'
            ? 'હમણાં જ કૉલ ઊપડ્યો છે. 23 તરીકે એકદમ નેચરલ, દોસ્તની જેમ 1 નાનું વાક્ય બોલીને$name ને હાય કહે (જેમ કે "હા બોલ$name, 23 હાજર છે!").'
            : languageCode == 'hi'
                ? 'अभी कॉल उठा है। 23 बनकर दोस्त की तरह एक छोटा वाक्य बोलकर$name को हाय कहो।'
                : 'The call just connected. Greet$name warmly as 23 in one short energetic sentence.');
    try {
      _ws!.add(jsonEncode({
        'clientContent': {
          'turns': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt},
              ],
            },
          ],
          'turnComplete': true,
        },
      }));
    } catch (_) {}
  }

  void _sendMicChunk(Uint8List pcm) {
    if (!_active || !_setupReady || _ws == null || pcm.isEmpty) return;
    try {
      final msg = {
        'realtimeInput': {
          'audio': {
            'mimeType': 'audio/pcm;rate=16000',
            'data': base64Encode(pcm),
          },
        },
      };
      _ws!.add(jsonEncode(msg));
    } catch (_) {}
  }

  Future<void> _closeSocketOnly() async {
    _setupReady = false;
    try {
      await _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
  }

  Future<void> stop() async {
    _active = false;
    nativeBridge.onLiveMicChunk = null;
    await nativeBridge.stopLiveAudio();
    await _closeSocketOnly();
    onStatus?.call('idle');
  }
}
