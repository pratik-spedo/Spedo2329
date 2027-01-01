import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/services/voice_pool_fallback_service.dart';
import 'package:spedo_ai/services/voice_pool_store.dart';

enum ImageProviderKind { cloudflare }

class ImageCreation {
  final String path;
  final String prompt;
  final String provider;
  final DateTime createdAt;

  const ImageCreation({
    required this.path,
    required this.prompt,
    required this.provider,
    required this.createdAt,
  });

  Map<String, Object?> toJson() => {
        'path': path,
        'prompt': prompt,
        'provider': provider,
        'createdAt': createdAt.toIso8601String(),
      };

  factory ImageCreation.fromJson(Map<String, Object?> json) => ImageCreation(
        path: json['path']?.toString() ?? '',
        prompt: json['prompt']?.toString() ?? '',
        provider: json['provider']?.toString() ?? '',
        createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now(),
      );
}

class ImageCreatorService {
  static const _cfTokenKey = 'spedo_image_cf_token_v1';
  static const _cfAccountKey = 'spedo_image_cf_account_v1';
  static const _historyKey = 'spedo_image_history_v1';
  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _cfModel = '@cf/black-forest-labs/flux-1-schnell';

  final http.Client _client;
  final VoicePoolStore _voicePoolStore;

  ImageCreatorService({http.Client? client, VoicePoolStore? voicePoolStore})
      : _client = client ?? http.Client(),
        _voicePoolStore = voicePoolStore ?? VoicePoolStore();

  Future<bool> hasCredentials(ImageProviderKind provider) async {
    final token = await _secureStorage.read(key: _cfTokenKey);
    final account = await _secureStorage.read(key: _cfAccountKey);
    return token?.isNotEmpty == true && account?.isNotEmpty == true;
  }

  Future<void> saveCredentials({
    required ImageProviderKind provider,
    required String token,
    String accountId = '',
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const ImageCreatorException('Paste your API token first.');
    }
    if (accountId.trim().isEmpty) {
      throw const ImageCreatorException('Enter your Cloudflare Account ID.');
    }
    await _secureStorage.write(key: _cfTokenKey, value: cleanToken);
    await _secureStorage.write(key: _cfAccountKey, value: accountId.trim());
  }

  Future<void> clearCredentials(ImageProviderKind provider) async {
    await _secureStorage.delete(key: _cfTokenKey);
    await _secureStorage.delete(key: _cfAccountKey);
  }

  Future<String> enhancePrompt({
    required String prompt,
    required String companionId,
    required VoicePoolFallbackService fallbackService,
  }) async {
    final accounts = await _voicePoolStore.load();
    if (!accounts.any((account) => account.enabled && !account.isCoolingDown)) {
      throw const ImageCreatorException(
        'Connect an active key in AI API Pool to enhance prompts.',
      );
    }

    final persona = companionId == '29'
        ? 'You are 29, Spedo AI\'s sharp, warm female creative researcher.'
        : 'You are 23, Spedo AI\'s sharp, witty male creative researcher.';
    try {
      final result = await fallbackService.completeWithAccounts(
        accounts: accounts,
        maxTokens: 360,
        messages: [
          {
            'role': 'system',
            'content':
                '$persona Translate the user idea into one vivid, detailed English image-generation prompt. Preserve the subject and intent. Include composition, lighting, color, camera or rendering detail, and atmosphere. Return only the prompt, with no quotes or commentary.',
          },
          {'role': 'user', 'content': prompt.trim()},
        ],
      );
      return result.text;
    } catch (_) {
      throw const ImageCreatorException(
        'Prompt enhancement failed. Check your connected AI API Pool keys and connection.',
      );
    }
  }

  Future<ImageCreation> generate({
    required String prompt,
    required ImageProviderKind provider,
    required String aspectRatio,
  }) async {
    final cleanPrompt = prompt.trim();
    if (cleanPrompt.isEmpty) {
      throw const ImageCreatorException(
          'Describe the image you want to create.');
    }
    final dimensions = _dimensions(aspectRatio);
    late final List<int> bytes;
    late final String providerLabel;
    try {
      final token = (await _secureStorage.read(key: _cfTokenKey) ?? '').trim();
      final accountId =
          (await _secureStorage.read(key: _cfAccountKey) ?? '').trim();
      if (token.isEmpty || accountId.isEmpty) {
        throw const ImageCreatorException(
            'Connect a Cloudflare token and Account ID to generate images.');
      }
      final response = await _client
          .post(
            Uri.https(
              'api.cloudflare.com',
              '/client/v4/accounts/$accountId/ai/run/$_cfModel',
            ),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'prompt': cleanPrompt,
              'width': dimensions.$1,
              'height': dimensions.$2,
              'num_steps': 4,
            }),
          )
          .timeout(const Duration(minutes: 2));
      bytes = await _imageBytes(response, 'Cloudflare');
      providerLabel = 'Cloudflare Workers AI · FLUX.1-schnell';
    } on ImageCreatorException {
      rethrow;
    } on SocketException {
      throw const ImageCreatorException(
          'No internet connection. Try again when you are online.');
    } on http.ClientException {
      throw const ImageCreatorException(
          'Could not reach the image provider. Check your connection.');
    } catch (error) {
      throw ImageCreatorException('Image generation failed: $error');
    }

    final now = DateTime.now();
    final directory = await getApplicationDocumentsDirectory();
    final imagesDirectory =
        Directory('${directory.path}${Platform.pathSeparator}spedo_creations');
    await imagesDirectory.create(recursive: true);
    final fileName =
        'spedo_${now.millisecondsSinceEpoch}_${Random().nextInt(9999)}.png';
    final file =
        File('${imagesDirectory.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    final creation = ImageCreation(
      path: file.path,
      prompt: cleanPrompt,
      provider: providerLabel,
      createdAt: now,
    );
    await _remember(creation);
    return creation;
  }

  Future<List<ImageCreation>> loadHistory() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getStringList(_historyKey) ?? const <String>[];
    final results = <ImageCreation>[];
    for (final item in raw) {
      try {
        final value = ImageCreation.fromJson(
          (jsonDecode(item) as Map)
              .map((key, value) => MapEntry(key.toString(), value)),
        );
        if (value.path.isNotEmpty && await File(value.path).exists()) {
          results.add(value);
        }
      } catch (_) {
        continue;
      }
    }
    return results;
  }

  Future<void> deleteCreation(ImageCreation creation) async {
    try {
      final file = File(creation.path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
    final history = await loadHistory();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _historyKey,
      history
          .where((item) => item.path != creation.path)
          .map((item) => jsonEncode(item.toJson()))
          .toList(),
    );
  }

  Future<void> _remember(ImageCreation creation) async {
    final preferences = await SharedPreferences.getInstance();
    final history = await loadHistory();
    final next = [
      creation,
      ...history.where((item) => item.path != creation.path)
    ].take(24);
    await preferences.setStringList(
      _historyKey,
      next.map((item) => jsonEncode(item.toJson())).toList(),
    );
  }

  (int, int) _dimensions(String aspectRatio) => switch (aspectRatio) {
        '9:16' => (768, 1360),
        '16:9' => (1360, 768),
        _ => (1024, 1024),
      };

  Future<List<int>> _imageBytes(http.Response response, String provider) async {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = _providerMessage(response.bodyBytes);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw ImageCreatorException(
            '$provider rejected this token. Check its permissions.');
      }
      if (response.statusCode == 429) {
        throw ImageCreatorException(
            '$provider rate limit reached. Wait a little and try again.');
      }
      throw ImageCreatorException(
          '$provider request failed (${response.statusCode})${detail.isEmpty ? '.' : ': $detail'}');
    }
    if (response.bodyBytes.isNotEmpty &&
        (response.headers['content-type'] ?? '')
            .toLowerCase()
            .startsWith('image/')) {
      return response.bodyBytes;
    }
    try {
      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is Map) {
        if (decoded['success'] == false) {
          final errors = decoded['errors'];
          throw ImageCreatorException(
              '$provider: ${errors is List && errors.isNotEmpty ? errors.first['message'] : 'request failed'}');
        }
        final result =
            decoded['result'] is Map ? decoded['result'] as Map : decoded;
        final encoded =
            result['image']?.toString() ?? result['data']?.toString() ?? '';
        if (encoded.isNotEmpty) return base64Decode(encoded);
        if (result['url'] is String) {
          final imageResponse = await _client
              .get(Uri.parse(result['url'] as String))
              .timeout(const Duration(seconds: 30));
          if (imageResponse.statusCode >= 200 &&
              imageResponse.statusCode < 300) {
            return imageResponse.bodyBytes;
          }
        }
        throw ImageCreatorException('$provider returned no image data.');
      }
    } on ImageCreatorException {
      rethrow;
    } catch (_) {}
    final message = _providerMessage(response.bodyBytes);
    throw ImageCreatorException(message.isEmpty
        ? '$provider returned an unreadable image response.'
        : '$provider: $message');
  }

  String _providerMessage(List<int> body) {
    try {
      final decoded = jsonDecode(utf8.decode(body, allowMalformed: true));
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is String) return error;
        if (error is Map) return error['message']?.toString() ?? '';
        final errors = decoded['errors'];
        if (errors is List && errors.isNotEmpty && errors.first is Map) {
          return errors.first['message']?.toString() ?? '';
        }
      }
    } catch (_) {}
    return '';
  }
}

class ImageCreatorException implements Exception {
  final String message;
  const ImageCreatorException(this.message);

  @override
  String toString() => message;
}
