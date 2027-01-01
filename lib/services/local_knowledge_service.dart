import 'dart:convert';
import 'package:flutter/services.dart';

class KnowledgeHit {
  final String id;
  final String category;
  final String text;

  const KnowledgeHit({
    required this.id,
    required this.category,
    required this.text,
  });
}

/// 100% Offline, 0-API-Key Knowledge & Small-Talk Pack for Spedo Own Live Mode.
class LocalKnowledgeService {
  LocalKnowledgeService._();
  static final LocalKnowledgeService instance = LocalKnowledgeService._();

  List<Map<String, dynamic>>? _entries;

  Future<void> _ensureLoaded() async {
    if (_entries != null) return;
    try {
      final raw = await rootBundle.loadString(
        'assets/knowledge/spedo_knowledge.json',
      );
      final decoded = jsonDecode(raw) as List<dynamic>;
      _entries = decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    } catch (_) {
      _entries = const [];
    }
  }

  Future<KnowledgeHit?> lookup({
    required String lowerQuery,
    required String languageCode,
  }) async {
    await _ensureLoaded();
    final entries = _entries;
    if (entries == null || entries.isEmpty) return null;

    final cleaned = lowerQuery.replaceAll(RegExp(r'[.,!?]+$'), '').trim();
    if (cleaned.isEmpty) return null;

    for (final entry in entries) {
      final keywords = (entry['keywords'] as List<dynamic>?) ?? const [];
      bool matched = false;
      for (final kw in keywords) {
        final k = kw.toString().toLowerCase().trim();
        if (k.isNotEmpty && cleaned.contains(k)) {
          matched = true;
          break;
        }
      }
      if (!matched) continue;

      final langKey = languageCode == 'gu'
          ? 'gu'
          : (languageCode == 'hi' || languageCode == 'sa')
              ? 'hi'
              : 'en';
      final answer = (entry[langKey] ?? entry['en'] ?? '').toString().trim();
      if (answer.isNotEmpty) {
        return KnowledgeHit(
          id: (entry['id'] ?? '').toString(),
          category: (entry['category'] ?? 'knowledge').toString(),
          text: answer,
        );
      }
    }
    return null;
  }
}
