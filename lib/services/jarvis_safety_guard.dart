class PendingJarvisAction {
  final String kind; // 'notification_reply' | 'whatsapp_send'
  final String summary;
  final Future<bool> Function() execute;
  final DateTime expiresAt;

  const PendingJarvisAction({
    required this.kind,
    required this.summary,
    required this.execute,
    required this.expiresAt,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class JarvisSafetyGuard {
  JarvisSafetyGuard._();
  static final JarvisSafetyGuard instance = JarvisSafetyGuard._();

  PendingJarvisAction? _pending;

  PendingJarvisAction? get pending {
    if (_pending != null && _pending!.isExpired) {
      _pending = null;
    }
    return _pending;
  }

  void setPending({
    required String kind,
    required String summary,
    required Future<bool> Function() execute,
    Duration ttl = const Duration(seconds: 45),
  }) {
    _pending = PendingJarvisAction(
      kind: kind,
      summary: summary,
      execute: execute,
      expiresAt: DateTime.now().add(ttl),
    );
  }

  PendingJarvisAction? consumePending() {
    final current = pending;
    _pending = null;
    return current;
  }

  void clearPending() {
    _pending = null;
  }

  bool isConfirmationYes(String lower) {
    final clean = lower.replaceAll(RegExp(r'[.,!?]+$'), '').trim();
    const yesWords = {
      'yes',
      'yeah',
      'yep',
      'confirm',
      'ok',
      'okay',
      'sure',
      'send',
      'send it',
      'do it',
      'ha',
      'haa',
      'han',
      'haan',
      'ha moklo',
      'moklo',
      'mokli de',
      'chale',
      'હા',
      'હા મોકલો',
      'મોકલો',
      'મોકલી દે',
      'કરી દે',
      'हां',
      'हाँ',
      'भेजो',
      'भेज दो',
      'ठीक है',
    };
    return yesWords.contains(clean);
  }

  bool isConfirmationNo(String lower) {
    final clean = lower.replaceAll(RegExp(r'[.,!?]+$'), '').trim();
    const noWords = {
      'no',
      'nope',
      'cancel',
      'stop',
      'abort',
      'dont',
      "don't",
      'never mind',
      'na',
      'naa',
      'nahi',
      'nako',
      'rad',
      'rad kar',
      'rehne do',
      'rehvade',
      'ના',
      'નહીં',
      'રદ',
      'રદ કરો',
      'ન મોકલો',
      'રહેવા દે',
      'नहीं',
      'ना',
      'रद्द',
      'मत भेजो',
    };
    return noWords.contains(clean);
  }

  /// Blocks high-risk financial/credential voice commands for user safety.
  bool isBlockedSensitiveCommand(String lower) {
    const blockedPhrases = [
      'transfer money',
      'send money',
      'upi pay',
      'upi transfer',
      'pay via upi',
      'gpay send',
      'phonepe pay',
      'paytm send',
      'enter otp',
      'submit otp',
      'read otp',
      'enter pin',
      'upi pin',
      'bank password',
      'atm pin',
      'cvv',
      'પૈસા મોકલ',
      'પૈસા ટ્રાન્સફર',
      'ઓટીપી વાંચ',
      'ઓટીપી નાખ',
      'પિન નાખ',
      'पैसे भेजो',
      'पैसे ट्रांसफर',
      'ओटीपी डालो',
      'पिन डालो',
    ];
    return blockedPhrases.any((p) => lower.contains(p));
  }
}
