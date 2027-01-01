import 'dart:convert';

import 'package:spedo_ai/providers/spedo_provider.dart';

class StudioAiDirectorException implements Exception {
  final String message;
  const StudioAiDirectorException(this.message);

  @override
  String toString() => message;
}

class StudioAiAction {
  final String type;
  final Map<String, Object?> params;

  const StudioAiAction(this.type, this.params);
}

class StudioAiPlan {
  final String summary;
  final List<StudioAiAction> actions;

  const StudioAiPlan({required this.summary, required this.actions});
}

class StudioAiDirectorService {
  static const _photoAdjustments = {
    'Exposure',
    'Contrast',
    'Highlights',
    'Shadows',
    'Whites',
    'Blacks',
    'Sharpen / Clarity',
    'Vignette',
    'Temperature',
    'Tint',
    'Vibrance',
    'Saturation'
  };
  static const _photoRatios = {
    'Free',
    'Original',
    '1:1',
    '4:3',
    '3:2',
    '16:9',
    '9:16'
  };
  static const _photoPresets = {
    'Vivid Daylight',
    'Golden Hour',
    'Pastel Pop',
    'Teal & Orange',
    'Crisp B&W',
    'Warm Film',
    'Studio Portrait',
    'Fresh Mint',
    'Soft Matte',
    'Cinematic Blue',
    'Rose Glow',
    'Clean Neutral'
  };

  Future<StudioAiPlan> createPlan({
    required SpedoProvider provider,
    required String studio,
    required String prompt,
    required Map<String, Object?> snapshot,
  }) async {
    final text = prompt.trim();
    if (text.isEmpty) {
      throw const StudioAiDirectorException(
          'Type an editing instruction first.');
    }
    final isPhoto = studio == 'photo';
    final accounts = provider.voicePoolRouter.accounts;
    if (!accounts.any(
        (a) => a.enabled && !a.isCoolingDown && a.apiKey.trim().isNotEmpty)) {
      throw const StudioAiDirectorException(
          'Connect an AI API Pool key to use Spedo AI Director.');
    }
    final supported = isPhoto
        ? 'Photo actions: adjustment {name,value} where name is one of Exposure, Contrast, Highlights, Shadows, Whites, Blacks, Sharpen / Clarity, Vignette, Temperature, Tint, Vibrance, Saturation and value is -100 to 100; preset {name} from Vivid Daylight, Golden Hour, Pastel Pop, Teal & Orange, Crisp B&W, Warm Film, Studio Portrait, Fresh Mint, Soft Matte, Cinematic Blue, Rose Glow, Clean Neutral; preset_intensity {value} 0 to 1; crop_ratio {value} from Free, Original, 1:1, 4:3, 3:2, 16:9, 9:16; rotate {degrees} one of 90,180,270; flip {axis} horizontal or vertical; add_text {text}.'
        : 'Video actions: speed {value} from 0.5,0.75,1,1.25,1.5,2; trim {startMs,endMs} between 0 and 10000 with at least 500ms duration; brightness {-1 to 1}; contrast {0.5 to 1.8}; saturation {0 to 2}; volume {0 to 1}; add_text {text}; auto_captions {}. Only emit these action types.';
    final messages = <Map<String, String>>[
      {
        'role': 'system',
        'content':
            'You are Spedo AI Director for a $studio editor. Understand Gujarati, Hindi, Hinglish and English. Return only strict JSON with shape {"summary":"...","actions":[{"type":"...","params":{}}]}. Use only the listed real actions. Do not invent controls. Keep summary short in the user\'s language. If the instruction cannot be represented, return an empty actions array and explain briefly. $supported'
      },
      {
        'role': 'user',
        'content': jsonEncode({'instruction': text, 'editorState': snapshot})
      }
    ];
    try {
      final result =
          await provider.voicePoolRouter.fallbackService.completeWithAccounts(
        accounts: accounts,
        maxTokens: 500,
        messages: messages,
      );
      final plan = _parse(result.text, isPhoto: isPhoto);
      if (plan.actions.isNotEmpty) {
        await provider.firebaseService.logSearchHistory(
          query: text,
          reply: plan.summary,
          language: provider.languageCode,
          source: isPhoto ? 'photo_studio_ai' : 'video_studio_ai',
          companion: provider.activeCompanionId,
        );
      }
      return plan;
    } on StudioAiDirectorException {
      rethrow;
    } catch (error) {
      throw StudioAiDirectorException(
          'Spedo AI Director could not create a safe edit plan: $error');
    }
  }

  StudioAiPlan _parse(String raw, {required bool isPhoto}) {
    var value = raw.trim();
    if (value.startsWith('```')) {
      value = value.replaceFirst(
          RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
      value = value.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final decoded = jsonDecode(value);
    if (decoded is! Map) {
      throw const FormatException('The AI response was not a JSON object.');
    }
    final summary = (decoded['summary'] ?? '').toString().trim();
    final rawActions = decoded['actions'];
    if (rawActions is! List) {
      throw const FormatException(
          'The AI response did not include an action list.');
    }
    final actions = <StudioAiAction>[];
    for (final rawAction in rawActions.take(12)) {
      if (rawAction is! Map || rawAction['params'] is! Map) continue;
      final type = rawAction['type']?.toString() ?? '';
      final params = Map<String, Object?>.from(rawAction['params'] as Map);
      final action =
          isPhoto ? _photoAction(type, params) : _videoAction(type, params);
      if (action != null) actions.add(action);
    }
    return StudioAiPlan(
        summary: summary.isEmpty ? 'Edit plan ready.' : summary,
        actions: actions);
  }

  StudioAiAction? _photoAction(String type, Map<String, Object?> p) {
    switch (type) {
      case 'adjustment':
        final name = p['name']?.toString() ?? '';
        final value = _number(p['value']);
        if (!_photoAdjustments.contains(name) || value == null) return null;
        return StudioAiAction(
            type, {'name': name, 'value': value.clamp(-100, 100).toDouble()});
      case 'preset':
        final name = p['name']?.toString() ?? '';
        return _photoPresets.contains(name)
            ? StudioAiAction(type, {'name': name})
            : null;
      case 'preset_intensity':
        final value = _number(p['value']);
        return value == null
            ? null
            : StudioAiAction(type, {'value': value.clamp(0, 1).toDouble()});
      case 'crop_ratio':
        final value = p['value']?.toString() ?? '';
        return _photoRatios.contains(value)
            ? StudioAiAction(type, {'value': value})
            : null;
      case 'rotate':
        final degrees = _number(p['degrees']);
        if (degrees == null) return null;
        final normalized = ((degrees.round() % 360) + 360) % 360;
        return {90, 180, 270}.contains(normalized)
            ? StudioAiAction(type, {'degrees': normalized})
            : null;
      case 'flip':
        final axis = p['axis']?.toString() ?? '';
        return {'horizontal', 'vertical'}.contains(axis)
            ? StudioAiAction(type, {'axis': axis})
            : null;
      case 'add_text':
        final text = p['text']?.toString().trim() ?? '';
        return text.isEmpty
            ? null
            : StudioAiAction(type,
                {'text': text.substring(0, text.length.clamp(0, 120).toInt())});
      default:
        return null;
    }
  }

  StudioAiAction? _videoAction(String type, Map<String, Object?> p) {
    switch (type) {
      case 'speed':
        final value = _number(p['value']);
        if (value == null) return null;
        const valid = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
        final nearest = valid
            .reduce((a, b) => (a - value).abs() <= (b - value).abs() ? a : b);
        return StudioAiAction(type, {'value': nearest});
      case 'brightness':
        return _numericAction(type, p, -1, 1);
      case 'contrast':
        return _numericAction(type, p, 0.5, 1.8);
      case 'saturation':
        return _numericAction(type, p, 0, 2);
      case 'volume':
        return _numericAction(type, p, 0, 1);
      case 'trim':
        final start = _number(p['startMs']);
        final end = _number(p['endMs']);
        if (start == null || end == null) return null;
        final safeStart = start.round().clamp(0, 9500);
        final safeEnd = end.round().clamp(safeStart + 500, 10000);
        return StudioAiAction(type, {'startMs': safeStart, 'endMs': safeEnd});
      case 'add_text':
        final text = p['text']?.toString().trim() ?? '';
        return text.isEmpty
            ? null
            : StudioAiAction(type,
                {'text': text.substring(0, text.length.clamp(0, 120).toInt())});
      case 'auto_captions':
        return StudioAiAction(type, const {});
      default:
        return null;
    }
  }

  StudioAiAction? _numericAction(
      String type, Map<String, Object?> params, double min, double max) {
    final value = _number(params['value']);
    return value == null
        ? null
        : StudioAiAction(type, {'value': value.clamp(min, max).toDouble()});
  }

  double? _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value');
}
