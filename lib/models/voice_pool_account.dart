enum VoicePoolProvider { gemini, groq, nvidia, openRouter }

class VoicePoolAccount {
  final String id;
  final VoicePoolProvider provider;
  final String label;
  final String apiKey;
  final bool enabled;
  final int priority;
  final DateTime addedAt;
  final DateTime? cooldownUntil;
  final String lastError;
  final int usedTodaySeconds;
  final int usedTodayTurns;
  final String? usageDayKey;
  final int? remainingRequests;
  final int? dailyRequestLimit;
  final DateTime? quotaResetAt;
  final DateTime? lastQuotaSyncAt;

  const VoicePoolAccount({
    required this.id,
    required this.provider,
    required this.label,
    required this.apiKey,
    required this.enabled,
    required this.priority,
    required this.addedAt,
    this.cooldownUntil,
    this.lastError = '',
    this.usedTodaySeconds = 0,
    this.usedTodayTurns = 0,
    this.usageDayKey,
    this.remainingRequests,
    this.dailyRequestLimit,
    this.quotaResetAt,
    this.lastQuotaSyncAt,
  });

  bool get isCoolingDown =>
      cooldownUntil != null && cooldownUntil!.isAfter(DateTime.now());

  int get estimatedRemainingMinutes {
    if (!enabled || isCoolingDown) return 0;
    switch (provider) {
      case VoicePoolProvider.gemini:
        return (25 - usedTodaySeconds / 60).floor().clamp(0, 25);
      case VoicePoolProvider.groq:
      case VoicePoolProvider.nvidia:
      case VoicePoolProvider.openRouter:
        final limit = dailyRequestLimit ??
            (provider == VoicePoolProvider.groq ? 300 : 50);
        final remaining = remainingRequests ?? (limit - usedTodayTurns);
        return (remaining.clamp(0, limit) * 25 / 60).round();
    }
  }

  String get resetCountdownLabel {
    final now = DateTime.now();
    if (!enabled) return 'Disabled';
    if (isCoolingDown) {
      return 'Cooldown ${_durationLabel(cooldownUntil!.difference(now))}';
    }
    final reset = quotaResetAt ?? _nextPacificMidnight();
    if (!reset.isAfter(now)) return 'Reset soon';
    return 'Reset in ${_durationLabel(reset.difference(now))}';
  }

  static String _durationLabel(Duration duration) {
    final minutes = (duration.inSeconds / 60).ceil().clamp(0, 999999);
    if (minutes >= 60) return '${minutes ~/ 60}h ${minutes % 60}m';
    return '${minutes}m';
  }

  static String currentPacificDayKey([DateTime? instant]) {
    final utc = (instant ?? DateTime.now()).toUtc();
    final year = utc.year;
    final marchFirst = DateTime.utc(year, 3, 1);
    final firstSundayMarch = 1 + ((7 - marchFirst.weekday) % 7);
    final secondSundayMarch = firstSundayMarch + 7;
    final novFirst = DateTime.utc(year, 11, 1);
    final firstSundayNov = 1 + ((7 - novFirst.weekday) % 7);
    final isDst = !utc.isBefore(DateTime.utc(year, 3, secondSundayMarch, 10)) &&
        utc.isBefore(DateTime.utc(year, 11, firstSundayNov, 9));
    final pacific = utc.add(Duration(hours: isDst ? -7 : -8));
    return '${pacific.year.toString().padLeft(4, '0')}-${pacific.month.toString().padLeft(2, '0')}-${pacific.day.toString().padLeft(2, '0')}';
  }

  static DateTime _nextPacificMidnight() {
    final nowUtc = DateTime.now().toUtc();
    final year = nowUtc.year;
    final marchFirst = DateTime.utc(year, 3, 1);
    final firstSundayMarch = 1 + ((7 - marchFirst.weekday) % 7);
    final secondSundayMarch = firstSundayMarch + 7;
    final novFirst = DateTime.utc(year, 11, 1);
    final firstSundayNov = 1 + ((7 - novFirst.weekday) % 7);
    final dstStart = DateTime.utc(year, 3, secondSundayMarch, 10);
    final dstEnd = DateTime.utc(year, 11, firstSundayNov, 9);
    final isDst = !nowUtc.isBefore(dstStart) && nowUtc.isBefore(dstEnd);
    final offset =
        isDst ? const Duration(hours: -7) : const Duration(hours: -8);
    final pacific = nowUtc.add(offset);
    final nextDate = DateTime.utc(pacific.year, pacific.month, pacific.day + 1);
    return DateTime.utc(nextDate.year, nextDate.month, nextDate.day)
        .subtract(offset);
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'provider': provider.name,
        'label': label,
        'apiKey': apiKey,
        'enabled': enabled,
        'priority': priority,
        'addedAt': addedAt.toIso8601String(),
        'cooldownUntil': cooldownUntil?.toIso8601String(),
        'lastError': lastError,
        'usedTodaySeconds': usedTodaySeconds,
        'usedTodayTurns': usedTodayTurns,
        'usageDayKey': usageDayKey,
        'remainingRequests': remainingRequests,
        'dailyRequestLimit': dailyRequestLimit,
        'quotaResetAt': quotaResetAt?.toIso8601String(),
        'lastQuotaSyncAt': lastQuotaSyncAt?.toIso8601String(),
      };

  factory VoicePoolAccount.fromJson(Map<String, Object?> json) {
    final providerName = json['provider']?.toString() ?? 'gemini';
    final provider = VoicePoolProvider.values.firstWhere(
      (value) => value.name == providerName,
      orElse: () => VoicePoolProvider.gemini,
    );
    return VoicePoolAccount(
      id: json['id']?.toString() ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      provider: provider,
      label: json['label']?.toString() ?? provider.name,
      apiKey: json['apiKey']?.toString() ?? '',
      enabled: json['enabled'] != false,
      priority: (json['priority'] as num?)?.toInt() ?? 0,
      addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ??
          DateTime.now(),
      cooldownUntil: DateTime.tryParse(json['cooldownUntil']?.toString() ?? ''),
      lastError: json['lastError']?.toString() ?? '',
      usedTodaySeconds: (json['usedTodaySeconds'] as num?)?.toInt() ?? 0,
      usedTodayTurns: (json['usedTodayTurns'] as num?)?.toInt() ?? 0,
      usageDayKey: json['usageDayKey']?.toString(),
      remainingRequests: (json['remainingRequests'] as num?)?.toInt(),
      dailyRequestLimit: (json['dailyRequestLimit'] as num?)?.toInt(),
      quotaResetAt: DateTime.tryParse(json['quotaResetAt']?.toString() ?? ''),
      lastQuotaSyncAt:
          DateTime.tryParse(json['lastQuotaSyncAt']?.toString() ?? ''),
    );
  }

  VoicePoolAccount copyWith({
    String? label,
    String? apiKey,
    bool? enabled,
    int? priority,
    DateTime? cooldownUntil,
    bool clearCooldown = false,
    String? lastError,
    int? usedTodaySeconds,
    int? usedTodayTurns,
    String? usageDayKey,
    int? remainingRequests,
    int? dailyRequestLimit,
    DateTime? quotaResetAt,
    DateTime? lastQuotaSyncAt,
  }) =>
      VoicePoolAccount(
        id: id,
        provider: provider,
        label: label ?? this.label,
        apiKey: apiKey ?? this.apiKey,
        enabled: enabled ?? this.enabled,
        priority: priority ?? this.priority,
        addedAt: addedAt,
        cooldownUntil:
            clearCooldown ? null : cooldownUntil ?? this.cooldownUntil,
        lastError: lastError ?? this.lastError,
        usedTodaySeconds: usedTodaySeconds ?? this.usedTodaySeconds,
        usedTodayTurns: usedTodayTurns ?? this.usedTodayTurns,
        usageDayKey: usageDayKey ?? this.usageDayKey,
        remainingRequests: remainingRequests ?? this.remainingRequests,
        dailyRequestLimit: dailyRequestLimit ?? this.dailyRequestLimit,
        quotaResetAt: quotaResetAt ?? this.quotaResetAt,
        lastQuotaSyncAt: lastQuotaSyncAt ?? this.lastQuotaSyncAt,
      );
}
