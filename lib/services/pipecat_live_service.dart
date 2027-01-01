import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';

/// Connects Spedo AI Android directly to Pratik's Pipecat Live Voice Server
/// over bidirectional PCM WebSocket (zero APK bloat, zero new pub packages!).
///
/// Reuses SpedoLiveAudioService + GeminiLiveAudioBridge (16kHz in / 24kHz out,
/// hardware AEC + MODE_IN_COMMUNICATION + pendingPcmQueue).
class PipecatLiveService {
  final NativeBridgeService nativeBridge;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  bool _active = false;
  bool _ready = false;
  String _lastError = '';

  ValueChanged<String>? onStatus;
  ValueChanged<String>? onError;
  void Function(String role, String text)? onTranscript;
  VoidCallback? onUnexpectedDisconnect;
  Future<String> Function(String command)? onToolCommand;
  Future<bool> Function(String navAction)? onNavigateDevice;
  Future<void> Function(String companionId)? onSwitchCompanion;
  Future<void> Function()? onStopLive;

  PipecatLiveService({required this.nativeBridge});

  bool get isActive => _active;
  String get lastError => _lastError;

  /// Wakes a sleeping free-tier server (e.g. Render 15-min idle sleep) via /health
  /// before opening the WebSocket so users don't get spurious connection failures.
  Future<void> _warmUpServer(String wsUrl) async {
    try {
      final parsed = Uri.parse(wsUrl);
      final healthScheme = parsed.scheme == 'wss' ? 'https' : 'http';
      final healthUri = Uri(
        scheme: healthScheme,
        host: parsed.host,
        port: parsed.hasPort ? parsed.port : null,
        path: '/health',
      );
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 40);
      try {
        final req = await client.getUrl(healthUri).timeout(const Duration(seconds: 40));
        final res = await req.close().timeout(const Duration(seconds: 40));
        await res.drain<void>();
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      // Proceed to WebSocket attempt even if /health ping fails
    }
  }

  Future<bool> start({
    required String wsUrl,
    required String jwt,
    required String companionId,
    required String languageCode,
    String userName = '',
  }) async {
    await stop();
    final url = wsUrl.trim();
    if (url.isEmpty || (!url.startsWith('ws://') && !url.startsWith('wss://'))) {
      _lastError = 'Invalid Pipecat server URL (must start with ws:// or wss://).';
      onError?.call(_lastError);
      return false;
    }

    _lastError = '';
    onStatus?.call('waking');
    await _warmUpServer(url);
    onStatus?.call('connecting');

    for (int attempt = 0; attempt < 2; attempt++) {
      final completer = Completer<bool>();
      try {
        _ws = await WebSocket.connect(url).timeout(const Duration(seconds: 25));
        // Keep Jio/Airtel 4G NAT and Render proxy alive cleanly!
        _ws!.pingInterval = const Duration(seconds: 15);
        _ready = false;

        _wsSub = _ws!.listen(
          (raw) {
            _handleMessage(raw, completer);
          },
          onError: (Object err) {
            _lastError = 'Pipecat socket error: $err';
            debugPrint('PipecatLive onError: $_lastError');
            if (!completer.isCompleted) {
              completer.complete(false);
            } else {
              final wasActive = _active;
              onError?.call(_lastError);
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
              _lastError = 'Pipecat closed ($code): $reason';
              debugPrint('PipecatLive onDone: $_lastError');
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

        _ws!.add(jsonEncode({
          'type': 'setup',
          'companionId': companionId == '29' ? '29' : '23',
          'language': languageCode,
          'userName': userName,
          'jwt': jwt.trim(),
        }));

        final ok = await completer.future.timeout(
          const Duration(seconds: 25),
          onTimeout: () {
            _lastError = 'Pipecat server did not respond in time (server may be waking up).';
            return false;
          },
        );
        if (!ok) {
          await _closeSocketOnly();
          if (attempt == 0 && !_lastError.contains('Unauthorized')) {
            await Future.delayed(const Duration(milliseconds: 1200));
            continue;
          }
          if (_lastError.isNotEmpty) {
            onError?.call(_lastError);
          }
          onStatus?.call('idle');
          return false;
        }

        final audioOk = await nativeBridge.startLiveAudio();
        if (!audioOk) {
          _lastError = 'Microphone audio could not start.';
          onError?.call(_lastError);
          await stop();
          return false;
        }
        nativeBridge.onLiveMicChunk = _sendMicChunk;
        _active = true;
        onStatus?.call('listening');
        return true;
      } catch (err) {
        _lastError = 'Pipecat connect failed: $err';
        debugPrint('PipecatLive start error (attempt ${attempt + 1}): $_lastError');
        await _closeSocketOnly();
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 1200));
          continue;
        }
        onError?.call(_lastError);
        onStatus?.call('idle');
        return false;
      }
    }
    onStatus?.call('idle');
    return false;
  }

  void _handleMessage(dynamic raw, Completer<bool> readyCompleter) {
    // Raw binary frame = 24kHz 16-bit mono PCM audio straight from Edge-TTS!
    if (raw is List<int>) {
      if (raw.isNotEmpty) {
        onStatus?.call('speaking');
        nativeBridge.feedLiveAudio(
          raw is Uint8List ? raw : Uint8List.fromList(raw),
        );
      }
      return;
    }

    if (raw is! String) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final type = (data['type'] ?? '').toString();

      switch (type) {
        case 'ready':
          _ready = true;
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(true);
          }
          break;
        case 'error':
          final msg = (data['message'] ?? 'Pipecat server error').toString();
          _lastError = msg;
          onError?.call(msg);
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(false);
          }
          break;
        case 'interrupt':
          nativeBridge.interruptLiveAudio();
          onStatus?.call('listening');
          break;
        case 'status':
          final st = (data['state'] ?? '').toString();
          if (st.isNotEmpty) {
            onStatus?.call(st);
          }
          break;
        case 'transcript':
          final role = (data['role'] ?? 'assistant').toString();
          final text = (data['text'] ?? '').toString().trim();
          if (text.isNotEmpty) {
            onTranscript?.call(role, text);
          }
          break;
        case 'tool_call':
          unawaited(_handleToolCall(data));
          break;
      }
    } catch (_) {}
  }

  Future<void> _handleToolCall(Map<String, dynamic> data) async {
    final name = (data['name'] ?? '').toString();
    final args = data['args'] is Map ? data['args'] as Map : const {};
    if (name == 'switch_companion') {
      final target = args['companion_id']?.toString().contains('29') == true
          ? '29'
          : '23';
      await onSwitchCompanion?.call(target);
      return;
    }
    if (name == 'stop_live') {
      await onStopLive?.call();
      return;
    }
    if (name == 'navigate_device') {
      final act = (args['action'] ?? 'back').toString().toLowerCase().trim();
      await onNavigateDevice?.call(act);
      return;
    }
    if (name == 'run_spedo_command') {
      final cmd = (args['command'] ?? '').toString().trim();
      if (cmd.isNotEmpty) {
        await onToolCommand?.call(cmd);
      }
    }
  }

  void _sendMicChunk(Uint8List pcm) {
    if (!_active || !_ready || _ws == null || pcm.isEmpty) return;
    try {
      _ws!.add(pcm);
    } catch (_) {}
  }

  Future<void> _closeSocketOnly() async {
    _ready = false;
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
