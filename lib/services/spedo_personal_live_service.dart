import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/core/config/app_config.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/services/live_duo_service.dart';
import 'package:spedo_ai/services/local_knowledge_service.dart';
import 'package:spedo_ai/services/local_memory_learner.dart';
import 'package:spedo_ai/services/voice_service.dart';

class PersonalLiveTurn {
  final String transcript;
  final String reply;
  final String emotion;
  final String action;
  final String target;
  final String source;

  const PersonalLiveTurn({
    this.transcript = '',
    required this.reply,
    this.emotion = 'speaking',
    this.action = 'none',
    this.target = '',
    this.source = 'spedo_live',
  });
}

/// Spedo's Own Gemini-Live-Style Conversational Engine for 23 & 29:
/// - Exact same studio voices as Gemini Live (Charon for 23, Aoede for 29)
/// - Parallel sentence-by-sentence voice prefetch for snappy ~1s turn feel
/// - Rolling 10-turn conversation memory (persists even across 23 <-> 29 handoffs!)
/// - 0-API local knowledge & auto-memory learner
/// - Instant barge-in cancellation
class SpedoPersonalLiveService {
  static const String _memoryPrefsKey = 'spedo_personal_memories_v1';
  final LiveDuoService _duoTts = const LiveDuoService();
  final LocalMemoryLearner _memoryLearner = const LocalMemoryLearner();

  final List<Map<String, String>> _history = [];
  int _turnToken = 0;

  void clearHistory() {
    _history.clear();
  }

  void cancelCurrentTurn() {
    _turnToken++;
  }

  /// Splits short reply into 1–3 crisp spoken sentences so audio starts ASAP
  /// while the next sentence's Charon/Aoede studio audio prefetches in parallel!
  List<String> _splitIntoSentences(String text) {
    final cleaned = text.trim();
    if (cleaned.length < 70) return [cleaned];
    final parts = cleaned
        .split(RegExp(r'(?<=[.!?।])\s+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return [cleaned];
    if (parts.length <= 3) return parts;
    return [parts[0], parts[1], parts.sublist(2).join(' ')];
  }

  Future<String> _loadMemorySummary() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_memoryPrefsKey) ?? const <String>[];
      if (list.isEmpty) return '';
      return list.take(8).join(' | ');
    } catch (_) {
      return '';
    }
  }

  String buildOpeningGreeting({
    required CompanionType companion,
    required String languageCode,
    required String userName,
  }) {
    final name = (userName.trim().isEmpty || userName == 'Spedo User')
        ? ''
        : ' ${userName.trim().split(' ').first}';
    if (companion == CompanionType.c29) {
      if (languageCode == 'gu') {
        return 'હેલો$name! હું 29 છું, બોલ શું ચાલે છે?';
      }
      if (languageCode == 'hi') {
        return 'हेलो$name! मैं 29 हूँ, बताओ क्या चल रहा है?';
      }
      return 'Hey$name! It is 29 — what is on your mind?';
    }
    if (languageCode == 'gu') return 'હા બોલ$name! 23 હાજર છે, શું કામ છે?';
    if (languageCode == 'hi') return 'हाँ बोल$name! 23 हाजिर हूँ, क्या काम है?';
    return 'Hey$name! 23 right here — what can I do for you?';
  }

  /// Generates a fast conversational reply (0-API offline pack -> Groq-first personal_live -> fallback).
  Future<PersonalLiveTurn> requestTurn({
    required String query,
    required CompanionType companion,
    required String languageCode,
    required String userName,
    required String deviceContext,
    required String authToken,
    String bondContext = '',
  }) async {
    final cleanQuery = query.trim();
    final compId = companion == CompanionType.c29 ? '29' : '23';

    // Silently learn personal facts / goals / exam dates offline
    final learned = await _memoryLearner.tryAutoLearn(cleanQuery);
    if (learned != null) {
      final ack = companion == CompanionType.c29
          ? (languageCode == 'gu'
              ? 'યાદ રાખી લીધું! હવે હું એ ક્યારેય નહીં ભૂલું.'
              : languageCode == 'hi'
                  ? 'याद रख लिया! अब मैं यह कभी नहीं भूलूँगी।'
                  : 'Got it, I will remember that!')
          : (languageCode == 'gu'
              ? 'સેવ કરી લીધું! હવે હું એ યાદ રાખીશ.'
              : languageCode == 'hi'
                  ? 'सेव कर लिया! अब मैं यह याद रखूँगा।'
                  : 'Saved to my memory — got your back!');
      _recordTurn('user', cleanQuery);
      _recordTurn(compId, ack);
      return PersonalLiveTurn(reply: ack, emotion: 'happy', source: 'memory');
    }

    // 0-API instant knowledge hit (exact same Charon/Aoede voice will speak it!)
    final localHit = await LocalKnowledgeService.instance.lookup(
      lowerQuery: cleanQuery.toLowerCase(),
      languageCode: languageCode,
    );
    if (localHit != null) {
      _recordTurn('user', cleanQuery);
      _recordTurn(compId, localHit.text);
      return PersonalLiveTurn(
        reply: localHit.text,
        emotion: 'happy',
        source: 'offline_knowledge',
      );
    }

    // Fast Groq-first personal_live Edge Function with rolling 10-turn memory
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = authToken.trim();
    if (baseUrl.isNotEmpty && anonKey.isNotEmpty && jwt.isNotEmpty) {
      final memSummary = await _loadMemorySummary();
      try {
        final res = await http
            .post(
              Uri.parse('$baseUrl/functions/v1/spedo-ai-brain'),
              headers: {
                'Content-Type': 'application/json',
                'apikey': anonKey,
                'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'mode': 'personal_live',
                'query': cleanQuery,
                'companionId': compId,
                'language': languageCode,
                'userName': userName,
                'memoryContext': memSummary,
                if (bondContext.trim().isNotEmpty) 'bondContext': bondContext,
                'deviceContext': deviceContext,
                'history': _history.length > 10
                    ? _history.sublist(_history.length - 10)
                    : _history,
              }),
            )
            .timeout(const Duration(seconds: 8));

        if (res.statusCode == 200) {
          final data = jsonDecode(
            utf8.decode(res.bodyBytes, allowMalformed: true),
          );
          if (data is Map) {
            final reply = (data['reply'] ?? '').toString().trim();
            if (reply.isNotEmpty) {
              _recordTurn('user', cleanQuery);
              _recordTurn(compId, reply);
              return PersonalLiveTurn(
                reply: reply,
                emotion: (data['emotion'] ?? 'speaking').toString(),
                action: (data['action'] ?? 'none').toString(),
                target: (data['target'] ?? '').toString(),
                source: 'spedo_live',
              );
            }
          }
        }
      } catch (_) {}
    }

    return const PersonalLiveTurn(
      reply: '',
      emotion: 'thinking',
      source: 'fallback_needed',
    );
  }

  void _recordTurn(String role, String text) {
    _history.add({'role': role, 'text': text.trim()});
    if (_history.length > 14) {
      _history.removeRange(0, _history.length - 14);
    }
  }

  /// Speaks text using the EXACT same voices as Gemini Live (Charon for 23, Aoede for 29),
  /// prefetching sentence i+1 in parallel while sentence i plays, with clean barge-in support!
  Future<void> speakWithCompanionVoice({
    required String text,
    required CompanionType companion,
    required String languageCode,
    required String authToken,
    required VoiceService voiceService,
  }) async {
    final token = ++_turnToken;
    final spk = companion == CompanionType.c29 ? '29' : '23';
    final chunks = _splitIntoSentences(text);
    if (chunks.isEmpty) return;

    Future<StudioTtsAudio?>? nextAudio = authToken.trim().isNotEmpty
        ? _duoTts.fetchStudioVoiceAudio(
            text: chunks.first,
            speaker: spk,
            authToken: authToken,
          )
        : null;

    for (int i = 0; i < chunks.length; i++) {
      if (token != _turnToken) return;
      final currentAudioFuture = nextAudio;
      if (authToken.trim().isNotEmpty && i + 1 < chunks.length) {
        nextAudio = _duoTts.fetchStudioVoiceAudio(
          text: chunks[i + 1],
          speaker: spk,
          authToken: authToken,
        );
      } else {
        nextAudio = null;
      }

      StudioTtsAudio? audio;
      if (currentAudioFuture != null) {
        audio = await currentAudioFuture;
      }
      if (token != _turnToken) return;

      await voiceService.speakStudioOrFallback(
        text: chunks[i],
        languageCode: languageCode,
        companion: companion,
        studioAudioBase64: audio?.audioBase64,
        sampleRate: audio?.sampleRate ?? 24000,
        resumeWakeAfter: false,
      );
    }
  }
}
