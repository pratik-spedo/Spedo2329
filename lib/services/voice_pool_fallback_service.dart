import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:spedo_ai/models/voice_pool_account.dart';

class VoicePoolRequestException implements Exception {
  final int statusCode;
  final String message;

  const VoicePoolRequestException(this.statusCode, this.message);

  bool get isRateLimited => statusCode == 429;

  @override
  String toString() => message;
}

class VoicePoolReply {
  final String text;
  final String provider;
  final String model;

  const VoicePoolReply({
    required this.text,
    required this.provider,
    required this.model,
  });
}

class VoicePoolFallbackService {
  static const List<String> groqModels = [
    'openai/gpt-oss-20b',
    'openai/gpt-oss-120b',
    'qwen/qwen3.8-27b',
  ];
  static const List<String> nvidiaModels = [
    'nvidia/nemotron-3.5-lightning-30b-a3b',
    'nvidia/nemotron-3.5-bolt-e4b',
    'z-ai/glm-5.3-flash',
    'nvidia/nemotron-3.5-super-vl-120b-a12b',
  ];
  static const String _openRouterModel = 'openrouter/free';
  final http.Client _client;
  final List<Map<String, String>> _history = [];
  int _groqModelIndex = 0;
  void Function(VoicePoolAccount account, String reason)? onQuotaLimit;
  void Function(VoicePoolAccount account, String model, int? remaining,
      int? limit, DateTime? resetAt)? onProviderQuotaSnapshot;
  void Function(VoicePoolAccount account)? onTurnCompleted;
  void Function(VoicePoolAccount account, String reason, Duration duration)?
      onAccountFailure;

  VoicePoolFallbackService({http.Client? client})
      : _client = client ?? http.Client();

  /// Checks provider authentication without generating a paid response.
  /// Returns null when accepted, or a user-safe explanation when not verified.
  Future<String?> verifyApiKey(
      VoicePoolProvider provider, String apiKey) async {
    final key = apiKey.trim();
    try {
      late final http.Response response;
      if (provider == VoicePoolProvider.gemini) {
        response = await _client
            .get(
              Uri.https('generativelanguage.googleapis.com', '/v1beta/models', {
                'key': key,
                'pageSize': '1',
              }),
            )
            .timeout(const Duration(seconds: 12));
      } else {
        final endpoint = switch (provider) {
          VoicePoolProvider.groq => 'https://api.groq.com/openai/v1/models',
          VoicePoolProvider.nvidia =>
            'https://integrate.api.nvidia.com/v1/models',
          VoicePoolProvider.openRouter => 'https://openrouter.ai/api/v1/models',
          VoicePoolProvider.gemini =>
            throw StateError('Unexpected Gemini route.'),
        };
        response = await _client.get(
          Uri.parse(endpoint),
          headers: {'Authorization': 'Bearer $key'},
        ).timeout(const Duration(seconds: 12));
      }
      if (response.statusCode >= 200 && response.statusCode < 300) return null;
      if (response.statusCode == 401 || response.statusCode == 403) {
        return 'Provider rejected this key (${response.statusCode}). Check that the key is correct and enabled.';
      }
      if (response.statusCode == 429) {
        return 'Provider rate-limited the check. The key was saved, but could not be verified yet.';
      }
      return 'Provider verification returned HTTP ${response.statusCode}. The key was saved; check provider access and try a chat request.';
    } on TimeoutException {
      return 'Verification timed out. The key was saved, but its provider connection is unconfirmed.';
    } on http.ClientException {
      return 'Could not reach the provider. The key was saved, but its connection is unconfirmed.';
    } catch (_) {
      return 'Could not verify the key right now. It was saved securely; try again with a chat request.';
    }
  }

  Future<VoicePoolReply> reply({
    required String text,
    required String companionId,
    required String languageCode,
    required String userName,
    required List<VoicePoolAccount> accounts,
    String bondContext = '',
    String masterSystemPrompt = '',
  }) async {
    final basePrompt = masterSystemPrompt.trim().isNotEmpty
        ? masterSystemPrompt.trim()
        : _systemPrompt(companionId, languageCode, userName);
    final prompt =
        masterSystemPrompt.trim().isNotEmpty || bondContext.trim().isEmpty
            ? basePrompt
            : '$basePrompt\n\nPersonal bond context:\n$bondContext';
    final turns = <Map<String, String>>[
      {'role': 'system', 'content': prompt},
      ..._history.take(10).map((turn) => {
            'role': turn['role'] ?? 'user',
            'content': turn['text'] ?? '',
          }),
      {'role': 'user', 'content': text},
    ];
    final result = await completeWithAccounts(
      messages: turns,
      accounts: accounts,
      maxTokens: 1024,
    );
    _remember(text, result.text);
    return result;
  }

  /// Shared provider route for user-key-first chat and tool-like text tasks.
  /// Provider order is stable, then account priority decides among same-provider keys.
  Future<VoicePoolReply> completeWithAccounts({
    required List<Map<String, String>> messages,
    required List<VoicePoolAccount> accounts,
    int maxTokens = 1024,
  }) async {
    final eligible = accounts
        .where((account) =>
            account.enabled &&
            !account.isCoolingDown &&
            account.apiKey.trim().isNotEmpty)
        .toList()
      ..sort((a, b) {
        final rank =
            _providerRank(a.provider).compareTo(_providerRank(b.provider));
        return rank != 0 ? rank : a.priority.compareTo(b.priority);
      });

    VoicePoolRequestException? lastError;
    for (final account in eligible) {
      try {
        late final VoicePoolReply result;
        switch (account.provider) {
          case VoicePoolProvider.gemini:
            result = await _requestGemini(account, messages);
            break;
          case VoicePoolProvider.groq:
            result = await _requestOpenAiCompatible(
              account: account,
              endpoint: 'https://api.groq.com/openai/v1/chat/completions',
              models: groqModels,
              maxTokens: maxTokens,
              messages: messages,
              groq: true,
            );
            break;
          case VoicePoolProvider.nvidia:
            result = await _requestOpenAiCompatible(
              account: account,
              endpoint: 'https://integrate.api.nvidia.com/v1/chat/completions',
              models: nvidiaModels,
              maxTokens: maxTokens,
              messages: messages,
            );
            break;
          case VoicePoolProvider.openRouter:
            result = await _requestOpenAiCompatible(
              account: account,
              endpoint: 'https://openrouter.ai/api/v1/chat/completions',
              models: const [_openRouterModel],
              maxTokens: maxTokens,
              messages: messages,
              openRouter: true,
            );
            break;
        }
        onTurnCompleted?.call(account);
        return result;
      } on VoicePoolRequestException catch (error) {
        lastError = error;
        if (error.statusCode == 429) {
          onQuotaLimit?.call(
              account, '${account.provider.name} HTTP 429 rate limit');
        }
        if (error.statusCode != 429 &&
            (error.statusCode == 401 ||
                error.statusCode == 403 ||
                account.provider == VoicePoolProvider.nvidia ||
                account.provider == VoicePoolProvider.gemini)) {
          onAccountFailure?.call(
            account,
            error.message,
            _cooldownFor(error.statusCode),
          );
        }
      } on TimeoutException {
        lastError =
            const VoicePoolRequestException(408, 'Provider request timed out.');
        if (account.provider == VoicePoolProvider.nvidia) {
          onAccountFailure?.call(
            account,
            'NVIDIA request timed out',
            const Duration(minutes: 5),
          );
        }
      } on http.ClientException catch (error) {
        lastError = VoicePoolRequestException(503, error.message);
      } on FormatException {
        lastError = const VoicePoolRequestException(
            502, 'Provider returned invalid data.');
      }
    }
    throw lastError ??
        const VoicePoolRequestException(
          503,
          'No active user API account is available.',
        );
  }

  int _providerRank(VoicePoolProvider provider) => switch (provider) {
        VoicePoolProvider.gemini => 0,
        VoicePoolProvider.groq => 1,
        VoicePoolProvider.nvidia => 2,
        VoicePoolProvider.openRouter => 3,
      };

  Duration _cooldownFor(int statusCode) => switch (statusCode) {
        401 || 403 => const Duration(hours: 24),
        429 => const Duration(minutes: 60),
        408 || 504 => const Duration(minutes: 5),
        >= 500 => const Duration(minutes: 10),
        _ => const Duration(minutes: 30),
      };

  Future<VoicePoolReply> _requestGemini(
      VoicePoolAccount account, List<Map<String, String>> messages) async {
    final system = messages
        .where((message) => message['role'] == 'system')
        .map((message) => message['content'] ?? '')
        .join('\n\n');
    final contents = messages
        .where((message) => message['role'] != 'system')
        .map((message) => {
              'role': message['role'] == 'assistant' ? 'model' : 'user',
              'parts': [
                {'text': message['content'] ?? ''}
              ],
            })
        .toList();
    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/gemini-2.5-flash:generateContent',
      {'key': account.apiKey},
    );
    final response = await _client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            if (system.isNotEmpty)
              'systemInstruction': {
                'parts': [
                  {'text': system}
                ]
              },
            'contents': contents,
          }),
        )
        .timeout(const Duration(seconds: 18));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VoicePoolRequestException(response.statusCode,
          'Gemini request failed (${response.statusCode}).');
    }
    final decoded =
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    final candidates = decoded is Map ? decoded['candidates'] : null;
    final candidate =
        candidates is List && candidates.isNotEmpty ? candidates.first : null;
    final content = candidate is Map ? candidate['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    final text = parts is List && parts.isNotEmpty
        ? parts.first['text']?.toString().trim() ?? ''
        : '';
    if (text.isEmpty) {
      throw const VoicePoolRequestException(
          502, 'Gemini returned an empty response.');
    }
    return VoicePoolReply(
        text: text, provider: 'Gemini', model: 'gemini-2.5-flash');
  }

  Future<VoicePoolReply> _requestOpenAiCompatible({
    required VoicePoolAccount account,
    required String endpoint,
    required List<String> models,
    required int maxTokens,
    required List<Map<String, String>> messages,
    bool openRouter = false,
    bool groq = false,
  }) async {
    VoicePoolRequestException? lastError;
    var rateLimitedModels = 0;
    for (var index = 0; index < models.length; index++) {
      final modelIndex =
          groq ? (_groqModelIndex + index) % models.length : index;
      final model = models[modelIndex];
      try {
        final headers = <String, String>{
          'Authorization': 'Bearer ${account.apiKey}',
          'Content-Type': 'application/json',
          if (openRouter) 'HTTP-Referer': 'https://spedo2329.netlify.app',
          if (openRouter) 'X-Title': 'Spedo AI',
        };
        final response = await _client
            .post(
              Uri.parse(endpoint),
              headers: headers,
              body: jsonEncode({
                'model': model,
                'messages': messages,
                'temperature': 0.7,
                'max_tokens': maxTokens,
              }),
            )
            .timeout(account.provider == VoicePoolProvider.nvidia
                ? const Duration(seconds: 20)
                : const Duration(seconds: 18));
        if (groq || account.provider == VoicePoolProvider.nvidia) {
          _readProviderQuota(account, model, response);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          lastError = VoicePoolRequestException(
            response.statusCode,
            '${account.provider.name} request failed (${response.statusCode}).',
          );
          if (response.statusCode == 429) rateLimitedModels++;
          if (account.provider == VoicePoolProvider.nvidia &&
              const {401, 403}.contains(response.statusCode)) {
            break;
          }
          if (account.provider == VoicePoolProvider.openRouter ||
              !const {401, 403, 404, 410, 429}.contains(response.statusCode) &&
                  response.statusCode < 500) {
            break;
          }
          continue;
        }
        final decoded =
            jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
        final choices = decoded is Map ? decoded['choices'] : null;
        final message = choices is List && choices.isNotEmpty
            ? choices.first['message']
            : null;
        final text =
            message is Map ? message['content']?.toString().trim() ?? '' : '';
        if (text.isEmpty) {
          lastError = const VoicePoolRequestException(
              502, 'Provider returned an empty response.');
          continue;
        }
        if (groq) _groqModelIndex = (modelIndex + 1) % models.length;
        return VoicePoolReply(
          text: text,
          provider: account.provider == VoicePoolProvider.nvidia
              ? 'NVIDIA NIM'
              : account.provider == VoicePoolProvider.groq
                  ? 'Groq'
                  : 'OpenRouter',
          model: model,
        );
      } on TimeoutException {
        lastError = VoicePoolRequestException(
          408,
          '${account.provider.name} request timed out for $model.',
        );
        if (account.provider != VoicePoolProvider.nvidia) break;
      } on http.ClientException catch (error) {
        lastError = VoicePoolRequestException(503, error.message);
        if (account.provider != VoicePoolProvider.nvidia) break;
      }
    }
    if (groq && rateLimitedModels == models.length) {
      onQuotaLimit?.call(account, '429 rate limit across Groq models');
    }
    throw lastError ??
        const VoicePoolRequestException(503, 'No provider model is available.');
  }

  void _readProviderQuota(
      VoicePoolAccount account, String model, http.Response response) {
    final headers = response.headers.map(
      (key, value) => MapEntry(key.toLowerCase(), value),
    );
    int? number(String key) => int.tryParse(headers[key]?.trim() ?? '');
    final resetAt = _groqResetAt(headers['x-ratelimit-reset-requests']);
    onProviderQuotaSnapshot?.call(
      account,
      model,
      number('x-ratelimit-remaining-requests'),
      number('x-ratelimit-limit-requests'),
      resetAt,
    );
  }

  DateTime? _groqResetAt(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final text = value.trim();
    final absolute = DateTime.tryParse(text);
    if (absolute != null) return absolute;
    var totalSeconds = 0.0;
    for (final match
        in RegExp(r'(\d+(?:\.\d+)?)\s*([hms])', caseSensitive: false)
            .allMatches(text)) {
      final amount = double.tryParse(match.group(1) ?? '') ?? 0;
      totalSeconds += amount *
          switch (match.group(2)!.toLowerCase()) {
            'h' => 3600,
            'm' => 60,
            _ => 1,
          };
    }
    return totalSeconds > 0
        ? DateTime.now().add(Duration(seconds: totalSeconds.ceil()))
        : null;
  }

  String _systemPrompt(
      String companionId, String languageCode, String userName) {
    final is29 = companionId == '29';
    final name = userName.trim().isEmpty ? 'friend' : userName.trim();
    final language = switch (languageCode) {
      'gu' => 'Gujarati',
      'hi' => 'Hindi',
      _ => 'English',
    };
    return is29
        ? 'You are companion 29, a warm female friend. Speak naturally and concisely in $language to $name. '
            'Always preserve the female voice identity for companion 29.'
        : 'You are companion 23, a confident male friend. Speak naturally and concisely in $language to $name. '
            'Always preserve the male voice identity for companion 23.';
  }

  void _remember(String userText, String replyText) {
    _history
      ..add({'role': 'user', 'text': userText})
      ..add({'role': 'assistant', 'text': replyText});
    if (_history.length > 10) _history.removeRange(0, _history.length - 10);
  }

  void clearHistory() => _history.clear();

  void close() => _client.close();
}
