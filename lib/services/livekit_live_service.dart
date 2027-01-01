import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LiveKitLiveService {
  Room? _room;
  Future<void> Function()? _cancelRoomEvents;
  bool _active = false;
  bool _stopping = false;
  bool _micMuted = false;
  String _lastError = '';

  ValueChanged<String>? onStatus;
  ValueChanged<String>? onError;
  VoidCallback? onUnexpectedDisconnect;
  Future<bool> Function(Map<String, dynamic> fields)? onUpdateUserProfile;

  bool get isActive => _active;
  bool get isMicMuted => _micMuted;
  String get lastError => _lastError;

  Future<bool> start({
    required String companionId,
    required String languageCode,
    required String userName,
    String systemPromptOverride = '',
    String bondContext = '',
  }) async {
    await stop();
    _lastError = '';
    onStatus?.call('connecting');

    try {
      final prompt = systemPromptOverride.trim();
      final livePrompt =
          prompt.length > 4000 ? prompt.substring(0, 4000) : prompt;
      final roomName =
          'spedo-${DateTime.now().toUtc().microsecondsSinceEpoch.toRadixString(36)}';
      final response = await Supabase.instance.client.functions.invoke(
        'livekit-token',
        body: {
          'roomName': roomName,
          'participantName':
              userName.trim().isEmpty ? 'Spedo User' : userName.trim(),
          'companionId': companionId == '29' ? '29' : '23',
          'languageCode': languageCode,
          'userName': userName,
          'livePrompt': livePrompt,
          if (bondContext.trim().isNotEmpty) 'bondContext': bondContext,
        },
      ).timeout(const Duration(seconds: 20));

      if (response.status < 200 || response.status >= 300) {
        final data = response.data;
        final message = data is Map ? data['error']?.toString() : null;
        throw StateError(message?.isNotEmpty == true
            ? message!
            : 'LiveKit token request failed (${response.status}).');
      }

      final data = response.data;
      if (data is! Map) {
        throw const FormatException('Invalid LiveKit token response.');
      }
      final liveKitUrl = (data['url'] ?? '').toString().trim();
      final token = (data['token'] ?? '').toString().trim();
      if (liveKitUrl.isEmpty || token.isEmpty) {
        throw const FormatException('LiveKit token response is incomplete.');
      }

      final room = Room(
        roomOptions: const RoomOptions(
          defaultAudioCaptureOptions: AudioCaptureOptions(
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true,
          ),
        ),
      );
      _room = room;
      final listener = room.createListener();
      _cancelRoomEvents = listener.listen(_handleRoomEvent);

      await room
          .connect(liveKitUrl, token)
          .timeout(const Duration(seconds: 30));
      final localParticipant = room.localParticipant;
      if (localParticipant == null) {
        throw StateError('LiveKit connected without a local participant.');
      }
      await localParticipant
          .setMicrophoneEnabled(
            true,
            audioCaptureOptions: const AudioCaptureOptions(
              echoCancellation: true,
              noiseSuppression: true,
              autoGainControl: true,
            ),
          )
          .timeout(const Duration(seconds: 15));

      _micMuted = false;
      _active = true;
      onStatus?.call('listening');
      return true;
    } catch (error) {
      _lastError = error is StateError || error is FormatException
          ? error.toString().replaceFirst('Bad state: ', '')
          : 'LiveKit could not connect. Check your internet and LiveKit setup.';
      debugPrint('LiveKitLiveService start failed: $error');
      await stop();
      onError?.call(_lastError);
      return false;
    }
  }

  Future<void> setMicrophoneMuted(bool muted) async {
    final participant = _room?.localParticipant;
    if (!_active || participant == null) return;
    await participant.setMicrophoneEnabled(
      !muted,
      audioCaptureOptions: const AudioCaptureOptions(
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
      ),
    );
    _micMuted = muted;
    onStatus?.call(muted ? 'muted' : 'listening');
  }

  void _handleRoomEvent(RoomEvent event) {
    if (event is DataReceivedEvent) {
      unawaited(_handleDataReceived(event));
      return;
    }

    if (event is RoomReconnectingEvent || event is RoomResumingEvent) {
      onStatus?.call('connecting');
      return;
    }

    if (event is ParticipantConnectedEvent) {
      onStatus?.call('listening');
      return;
    }

    if (event is ActiveSpeakersChangedEvent && _active) {
      final localIdentity = _room?.localParticipant?.identity;
      final remoteSpeaking = event.speakers.any(
        (participant) => participant.identity != localIdentity,
      );
      onStatus?.call(remoteSpeaking ? 'speaking' : 'listening');
      return;
    }

    if (event is RoomDisconnectedEvent && !_stopping) {
      final wasActive = _active;
      _active = false;
      onStatus?.call('idle');
      if (wasActive) onUnexpectedDisconnect?.call();
    }
  }

  Future<void> _handleDataReceived(DataReceivedEvent event) async {
    try {
      final decoded = jsonDecode(utf8.decode(event.data));
      if (decoded is! Map) return;
      final payload = Map<String, dynamic>.from(decoded);
      final eventName =
          (payload['event'] ?? payload['type'] ?? payload['name'] ?? '')
              .toString()
              .trim();
      if (event.topic != 'update_user_profile' &&
          eventName != 'update_user_profile') {
        return;
      }

      final rawFields = payload['fields'];
      final fields = rawFields is Map
          ? Map<String, dynamic>.from(rawFields)
          : Map<String, dynamic>.from(payload)
        ..remove('event')
        ..remove('type')
        ..remove('tool');
      if (rawFields is! Map &&
          event.topic != 'update_user_profile' &&
          payload['name'] == 'update_user_profile') {
        fields.remove('name');
      }
      if (fields.isEmpty) return;
      await onUpdateUserProfile?.call(fields);
    } catch (error) {
      debugPrint('Ignoring invalid LiveKit profile update event: $error');
    }
  }

  Future<void> stop() async {
    _stopping = true;
    _active = false;
    _micMuted = false;
    final room = _room;
    _room = null;

    try {
      await _cancelRoomEvents?.call();
    } catch (_) {}
    _cancelRoomEvents = null;

    if (room != null) {
      try {
        await room.localParticipant?.setMicrophoneEnabled(false);
      } catch (_) {}
      try {
        await room.disconnect();
      } catch (_) {}
    }

    _stopping = false;
    onStatus?.call('idle');
  }
}
