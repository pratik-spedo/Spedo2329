class ChatMessage {
  final String id;
  final String role; // 'user' | 'assistant'
  final String text;
  final DateTime timestamp;
  final String source; // 'local' | 'cloud'
  final String emotion;
  final String? imagePath;

  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.timestamp,
    this.source = 'local',
    this.emotion = 'normal',
    this.imagePath,
  });
}
