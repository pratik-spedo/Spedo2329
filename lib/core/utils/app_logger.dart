import 'package:flutter/foundation.dart';

class AppLogger {
  static void info(String tag, String message) {
    debugPrint('[Spedo][$tag] $message');
  }

  static void error(
    String tag,
    String message, [
    Object? err,
    StackTrace? stackTrace,
  ]) {
    debugPrint('[Spedo][ERROR][$tag] $message${err != null ? ' -> $err' : ''}');
    if (stackTrace != null && kDebugMode) {
      debugPrint(stackTrace.toString());
    }
  }
}
