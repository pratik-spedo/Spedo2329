import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:spedo_ai/core/config/app_config.dart';

class DuoTurn {
  final String speaker; // '23' or '29'
  final String text;
  final String emotion;
  final String action;
  final String target;

  const DuoTurn({
    required this.speaker,
    required this.text,
    this.emotion = 'happy',
    this.action = 'none',
    this.target = '',
  });
}

class StudioTtsAudio {
  final String audioBase64;
  final int sampleRate;
  final String voiceName;

  const StudioTtsAudio({
    required this.audioBase64,
    this.sampleRate = 24000,
    this.voiceName = '',
  });
}

class LiveDuoResult {
  final List<DuoTurn> turns;
  final bool isOfflineFallback;

  const LiveDuoResult({
    required this.turns,
    this.isOfflineFallback = false,
  });
}

class LiveDuoService {
  const LiveDuoService();

  /// Generates 1–3 unscripted, realistic 3-way hangout turns (user speech OR spontaneous idle banter)
  /// with independent action execution for BOTH 23 and 29.
  Future<LiveDuoResult> requestDuoLiveTurn({
    required String trigger, // 'user' | 'idle_banter'
    required String userText,
    required List<Map<String, String>> history,
    required String languageCode,
    required String userName,
    required String deviceContext,
    String? authToken,
  }) async {
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();

    if (baseUrl.isNotEmpty && anonKey.isNotEmpty && jwt.isNotEmpty) {
      final uri = Uri.parse('$baseUrl/functions/v1/spedo-ai-brain');
      try {
        final res = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'apikey': anonKey,
                'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'mode': 'duo_live',
                'trigger': trigger,
                'query': userText.trim(),
                'history': history.length > 10
                    ? history.sublist(history.length - 10)
                    : history,
                'language': languageCode,
                'userName': userName,
                'deviceContext': deviceContext,
                'preferFastKnowledge': true,
              }),
            )
            .timeout(const Duration(seconds: 18));

        if (res.statusCode == 200) {
          final data = jsonDecode(
            utf8.decode(res.bodyBytes, allowMalformed: true),
          );
          if (data is Map && data['turns'] is List) {
            final turns = <DuoTurn>[];
            for (final item in data['turns'] as List) {
              if (item is Map) {
                final spk = (item['speaker'] ?? '').toString().contains('29')
                    ? '29'
                    : '23';
                final txt = (item['text'] ?? '').toString().trim();
                final emo = (item['emotion'] ?? 'happy').toString().trim();
                final act = (item['action'] ?? 'none').toString().trim();
                final tgt = (item['target'] ?? '').toString().trim();
                if (txt.isNotEmpty) {
                  turns.add(
                    DuoTurn(
                      speaker: spk,
                      text: txt,
                      emotion: emo,
                      action: act,
                      target: tgt,
                    ),
                  );
                }
              }
            }
            if (turns.isNotEmpty) {
              return LiveDuoResult(turns: turns);
            }
          }
        }
      } catch (_) {}
    }

    // Minimal graceful fallback when offline
    if (trigger == 'idle_banter') {
      return const LiveDuoResult(turns: [], isOfflineFallback: true);
    }
    return LiveDuoResult(
      isOfflineFallback: true,
      turns: [
        DuoTurn(
          speaker: '23',
          text: languageCode == 'gu'
              ? 'અત્યારે ઇન્ટરનેટ નથી લાગતું — ચાલો કનેક્ટ થાય એટલે ફરી લાઇવ મસ્તી કરીએ!'
              : languageCode == 'hi'
                  ? 'अभी इंटरनेट नहीं मिल रहा — कनेक्ट होते ही फिर लाइव बात करेंगे!'
                  : 'Looks like we are offline right now — once connected we will jump straight back in!',
          emotion: 'thinking',
        ),
      ],
    );
  }

  /// Circuit breaker: when Gemini TTS returns 429/503 or times out, skip it
  /// for 3 minutes so live replies speak in ~50ms via Google TTS instead of stalling!
  static DateTime? _studioTtsCooldownUntil;

  /// Requests REAL studio-quality male (Charon for 23) or female (Aoede for 29)
  /// speech audio via Gemini TTS through the secured Supabase Edge Function.
  Future<StudioTtsAudio?> fetchStudioVoiceAudio({
    required String text,
    required String speaker, // '23' | '29'
    String? authToken,
  }) async {
    final cooldown = _studioTtsCooldownUntil;
    if (cooldown != null && DateTime.now().isBefore(cooldown)) {
      return null;
    }
    final clean = text.trim();
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();
    if (clean.isEmpty || baseUrl.isEmpty || anonKey.isEmpty || jwt.isEmpty) {
      return null;
    }

    try {
      final uri = Uri.parse('$baseUrl/functions/v1/spedo-ai-brain');
      final res = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'apikey': anonKey,
              'Authorization': 'Bearer $jwt',
            },
            body: jsonEncode({
              'mode': 'tts_voice',
              'query': clean,
              'speaker': speaker == '29' ? '29' : '23',
            }),
          )
          .timeout(const Duration(milliseconds: 4000));
      if (res.statusCode == 200) {
        final data = jsonDecode(
          utf8.decode(res.bodyBytes, allowMalformed: true),
        );
        if (data is Map) {
          final b64 = (data['audioBase64'] ?? '').toString().trim();
          final rate = (data['sampleRate'] as num?)?.toInt() ?? 24000;
          final vName = (data['voiceName'] ?? '').toString();
          if (b64.isNotEmpty) {
            _studioTtsCooldownUntil = null;
            return StudioTtsAudio(
              audioBase64: b64,
              sampleRate: rate,
              voiceName: vName,
            );
          }
        }
      } else if (res.statusCode == 429 || res.statusCode == 503) {
        _studioTtsCooldownUntil = DateTime.now().add(const Duration(minutes: 3));
      }
    } catch (_) {
      _studioTtsCooldownUntil = DateTime.now().add(const Duration(minutes: 2));
    }
    return null;
  }
}
