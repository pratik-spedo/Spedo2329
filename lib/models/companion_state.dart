enum CompanionType { c23, c29 }

enum CompanionEmotion {
  normal,
  listening,
  thinking,
  working,
  speaking,
  happy,
  celebrating,
  excited,
  greeting,
  care,
  proud,
  surprised,
  curious,
  searching,
  readingScreen,
  readingBook,
  advanceSearch,
  movieMode,
  charging,
  hot,
  dizzy,
  tiredResting,
  miniJumps,
}

extension CompanionEmotionKey on CompanionEmotion {
  String get jsKey {
    switch (this) {
      case CompanionEmotion.normal:
        return 'normal';
      case CompanionEmotion.listening:
        return 'listening';
      case CompanionEmotion.thinking:
        return 'thinking';
      case CompanionEmotion.working:
        return 'working';
      case CompanionEmotion.speaking:
        return 'speaking';
      case CompanionEmotion.happy:
        return 'happy';
      case CompanionEmotion.celebrating:
        return 'celebrating';
      case CompanionEmotion.excited:
        return 'excited';
      case CompanionEmotion.greeting:
        return 'greeting';
      case CompanionEmotion.care:
        return 'care';
      case CompanionEmotion.proud:
        return 'proud';
      case CompanionEmotion.surprised:
        return 'surprised';
      case CompanionEmotion.curious:
        return 'curious';
      case CompanionEmotion.searching:
        return 'searching';
      case CompanionEmotion.readingScreen:
        return 'reading_screen';
      case CompanionEmotion.readingBook:
        return 'reading_book';
      case CompanionEmotion.advanceSearch:
        return 'advance_search';
      case CompanionEmotion.movieMode:
        return 'movie_mode';
      case CompanionEmotion.charging:
        return 'charging';
      case CompanionEmotion.hot:
        return 'hot';
      case CompanionEmotion.dizzy:
        return 'dizzy';
      case CompanionEmotion.tiredResting:
        return 'tired_resting';
      case CompanionEmotion.miniJumps:
        return 'mini_jumps';
    }
  }
}

class EmotionSnapshot {
  final CompanionEmotion emotion;
  final double eyeX;
  final double eyeY;
  final String reason;
  final DateTime updatedAt;

  const EmotionSnapshot({
    required this.emotion,
    this.eyeX = 0.0,
    this.eyeY = 0.0,
    this.reason = 'idle',
    required this.updatedAt,
  });
}
