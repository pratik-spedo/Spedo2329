import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class ChatImageResult {
  final Uint8List? imageBytes;
  final String mimeType;
  final String replyText;

  const ChatImageResult({
    required this.imageBytes,
    required this.mimeType,
    required this.replyText,
  });
}

class ChatImageService {
  const ChatImageService();

  static const String _model = 'gemini-2.5-flash-image';
  static const String _safetyInstruction = '''
Create or edit the requested image while following the image model's safety rules.
Do not create sexual nudity, exposed intimate body parts, erotic sexual content,
or sexual content involving minors. Keep people fully clothed. If the request
asks for prohibited sexual content, refuse briefly and do not return an image.
''';

  Future<ChatImageResult> generateOrEdit({
    required String apiKey,
    required String prompt,
    String? sourceImagePath,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw const ChatImageException(
        'Settingsમાં તમારી Gemini API key ઉમેરો, પછી image command ફરી મોકલો.',
      );
    }
    final cleanPrompt = prompt.trim();
    if (cleanPrompt.isEmpty) {
      throw const ChatImageException('Image માટે શું કરવું છે તે લખો.');
    }

    final parts = <Map<String, dynamic>>[
      {'text': '$_safetyInstruction\nUser request: $cleanPrompt'},
    ];
    if (sourceImagePath != null && sourceImagePath.trim().isNotEmpty) {
      final file = File(sourceImagePath);
      if (!await file.exists()) {
        throw const ChatImageException(
            'પસંદ કરેલી image મળી નથી. ફરી પસંદ કરો.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw const ChatImageException('પસંદ કરેલી image ખાલી છે.');
      }
      final extension = sourceImagePath.split('.').last.toLowerCase();
      final mimeType = switch (extension) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        'heic' || 'heif' => 'image/heic',
        _ => 'image/jpeg',
      };
      parts.add({
        'inline_data': {
          'mime_type': mimeType,
          'data': base64Encode(bytes),
        },
      });
    }

    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/$_model:generateContent',
    );
    final response = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': key,
          },
          body: jsonEncode({
            'contents': [
              {'role': 'user', 'parts': parts},
            ],
            'generationConfig': {
              'responseModalities': ['TEXT', 'IMAGE'],
            },
          }),
        )
        .timeout(const Duration(seconds: 90));

    Map<String, dynamic> payload = {};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = payload['error'];
      final message = error is Map ? (error['message'] ?? '').toString() : '';
      throw ChatImageException(
        message.isNotEmpty
            ? 'Gemini image request failed: $message'
            : 'Gemini image request failed (${response.statusCode}). API key, model access અને quota તપાસો.',
      );
    }

    Uint8List? imageBytes;
    var mimeType = 'image/png';
    final reply = StringBuffer();
    final candidates = payload['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final content =
          candidates.first is Map ? (candidates.first as Map)['content'] : null;
      final responseParts = content is Map ? content['parts'] : null;
      if (responseParts is List) {
        for (final part in responseParts) {
          if (part is! Map) continue;
          final text = part['text'];
          if (text is String && text.trim().isNotEmpty) {
            if (reply.isNotEmpty) reply.writeln();
            reply.write(text.trim());
          }
          final inlineData = part['inlineData'] ?? part['inline_data'];
          if (inlineData is Map && inlineData['data'] is String) {
            imageBytes = base64Decode(inlineData['data'] as String);
            mimeType =
                (inlineData['mimeType'] ?? inlineData['mime_type'] ?? mimeType)
                    .toString();
          }
        }
      }
    }

    if ((imageBytes == null || imageBytes.isEmpty) && reply.isEmpty) {
      throw const ChatImageException(
        'Geminiએ image પરત આપી નથી. Prompt બદલીને ફરી પ્રયાસ કરો.',
      );
    }
    return ChatImageResult(
      imageBytes: imageBytes,
      mimeType: mimeType,
      replyText: reply.toString().trim(),
    );
  }
}

class ChatImageException implements Exception {
  final String message;
  const ChatImageException(this.message);

  @override
  String toString() => message;
}
