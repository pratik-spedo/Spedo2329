import 'dart:convert';

class PersonalBondProfile {
  final String name;
  final String nickname;
  final String studyWork;
  final String hobbies;
  final String dream;
  final String dailyRoutine;
  final String speakingStyle;
  final String moodSupport;
  final String preferredLanguage;
  final String companionId;
  final List<String> styleRules;
  final bool completed;
  final DateTime updatedAt;

  const PersonalBondProfile({
    this.name = '',
    this.nickname = '',
    this.studyWork = '',
    this.hobbies = '',
    this.dream = '',
    this.dailyRoutine = '',
    this.speakingStyle = '',
    this.moodSupport = '',
    this.preferredLanguage = 'gu',
    this.companionId = '23',
    this.styleRules = const [],
    this.completed = false,
    required this.updatedAt,
  });

  factory PersonalBondProfile.empty() =>
      PersonalBondProfile(updatedAt: DateTime.now());

  factory PersonalBondProfile.fromJson(Map<String, dynamic> json) {
    return PersonalBondProfile(
      name: (json['name'] ?? '').toString(),
      nickname: (json['nickname'] ?? '').toString(),
      studyWork: (json['studyWork'] ?? '').toString(),
      hobbies: (json['hobbies'] ?? '').toString(),
      dream: (json['dream'] ?? '').toString(),
      dailyRoutine: (json['dailyRoutine'] ?? '').toString(),
      speakingStyle: (json['speakingStyle'] ?? '').toString(),
      moodSupport: (json['moodSupport'] ?? '').toString(),
      preferredLanguage: (json['preferredLanguage'] ?? 'gu').toString(),
      companionId:
          (json['companionId'] ?? '23').toString() == '29' ? '29' : '23',
      styleRules:
          (json['styleRules'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
      completed: json['completed'] == true,
      updatedAt: DateTime.tryParse((json['updatedAt'] ?? '').toString()) ??
          DateTime.now(),
    );
  }

  factory PersonalBondProfile.decode(String raw) =>
      PersonalBondProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);

  Map<String, dynamic> toJson() => {
        'name': name.trim(),
        'nickname': nickname.trim(),
        'studyWork': studyWork.trim(),
        'hobbies': hobbies.trim(),
        'dream': dream.trim(),
        'dailyRoutine': dailyRoutine.trim(),
        'speakingStyle': speakingStyle.trim(),
        'moodSupport': moodSupport.trim(),
        'preferredLanguage': preferredLanguage,
        'companionId': companionId,
        'styleRules': styleRules,
        'completed': completed,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  String encode() => jsonEncode(toJson());

  PersonalBondProfile copyWith({
    String? name,
    String? nickname,
    String? studyWork,
    String? hobbies,
    String? dream,
    String? dailyRoutine,
    String? speakingStyle,
    String? moodSupport,
    String? preferredLanguage,
    String? companionId,
    List<String>? styleRules,
    bool? completed,
    DateTime? updatedAt,
  }) =>
      PersonalBondProfile(
        name: name ?? this.name,
        nickname: nickname ?? this.nickname,
        studyWork: studyWork ?? this.studyWork,
        hobbies: hobbies ?? this.hobbies,
        dream: dream ?? this.dream,
        dailyRoutine: dailyRoutine ?? this.dailyRoutine,
        speakingStyle: speakingStyle ?? this.speakingStyle,
        moodSupport: moodSupport ?? this.moodSupport,
        preferredLanguage: preferredLanguage ?? this.preferredLanguage,
        companionId: companionId ?? this.companionId,
        styleRules: styleRules ?? this.styleRules,
        completed: completed ?? this.completed,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}
