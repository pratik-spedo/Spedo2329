import 'package:shared_preferences/shared_preferences.dart';

/// Zero-API-Key Auto-Memory Learner: quietly captures personal facts, goals,
/// exam dates, birthdays, and preferences into Spedo's local memory list.
class LocalMemoryLearner {
  static const String _memoryPrefsKey = 'spedo_personal_memories_v1';
  static const int _maxMemories = 60;

  const LocalMemoryLearner();

  Future<String?> tryAutoLearn(String rawText) async {
    final text = rawText.trim();
    if (text.length < 6 || text.length > 180) return null;
    final lower = text.toLowerCase();

    // Ignore questions — only capture declarative personal statements
    if (text.endsWith('?') ||
        lower.startsWith('what ') ||
        lower.startsWith('when ') ||
        lower.startsWith('where ') ||
        lower.startsWith('who ') ||
        lower.contains('શું છે') ||
        lower.contains('ક્યારે છે')) {
      return null;
    }

    final patterns = <String>[
      'my exam is',
      'my birthday is',
      'my goal is',
      'my favorite',
      'my favourite',
      'i like ',
      'i love ',
      'my name is ',
      'મારી પરીક્ષા',
      'મારો બર્થડે',
      'મારો જન્મદિવસ',
      'મારો ગોલ',
      'મારું નામ',
      'મને ગમે છે',
      'मेरी परीक्षा',
      'मेरा जन्मदिन',
      'मेरा लक्ष्य',
      'मेरा नाम',
      'मुझे पसंद है',
    ];

    final matched = patterns.any((p) => lower.contains(p));
    if (!matched) return null;

    try {
      final prefs = await SharedPreferences.getInstance();
      final list = List<String>.from(
        prefs.getStringList(_memoryPrefsKey) ?? const <String>[],
      );
      final normalized = lower.replaceAll(RegExp(r'\s+'), ' ');
      final alreadyExists = list.any(
        (m) => m.toLowerCase().replaceAll(RegExp(r'\s+'), ' ') == normalized,
      );
      if (alreadyExists) return null;

      list.insert(0, text);
      if (list.length > _maxMemories) {
        list.removeRange(_maxMemories, list.length);
      }
      await prefs.setStringList(_memoryPrefsKey, list);
      return text;
    } catch (_) {
      return null;
    }
  }
}
