class AppConfig {
  static const String appName = 'Spedo AI';
  static const String appVersion = '1.6.1';
  static const String netlifyDownloadUrl = 'https://spedo2329.netlify.app';
  static const bool isLaunchSuiteEnabled = false;
  static const bool showTextBubble = false;

  // Connected to Pratik's Spedo AI Supabase Project
  static const String supabaseUrl = 'https://uqkiaekeihbbndyjmmru.supabase.co';
  static const String supabaseAnonKey =
      'sb_publishable_5hgKoJAIi9ltZoV0016E0w_lzStG3-4';

  static const String defaultProxyEndpoint = '';
  // Optional Pipecat Live WebSocket server URL (override via --dart-define=PIPECAT_WS_URL=...
  // or remotely from Supabase app_config.pipecat_ws_url without rebuilding APK!)
  static const String pipecatWsUrl = String.fromEnvironment(
    'PIPECAT_WS_URL',
    defaultValue: '',
  );
  static const String geminiFlashBaseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent';
  static const int dailyFreeCloudLimit = 30;
}
