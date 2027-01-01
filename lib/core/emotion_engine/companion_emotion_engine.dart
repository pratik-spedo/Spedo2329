import 'dart:async';
import 'dart:math';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';

class CompanionEmotionEngine extends ChangeNotifier {
  final NativeBridgeService nativeBridge;
  final Battery _battery = Battery();
  final Random _rng = Random();

  Timer? _lifeLoopTimer;
  Timer? _eyeTrackTimer;
  bool _autonomousEnabled = true;
  bool _busyWithTask = false;

  EmotionSnapshot _snapshot = EmotionSnapshot(
    emotion: CompanionEmotion.normal,
    updatedAt: DateTime.now(),
  );

  CompanionEmotionEngine({required this.nativeBridge});

  EmotionSnapshot get snapshot => _snapshot;
  bool get autonomousEnabled => _autonomousEnabled;

  void start() {
    _lifeLoopTimer?.cancel();
    _eyeTrackTimer?.cancel();

    _lifeLoopTimer = Timer.periodic(
      const Duration(seconds: 9),
      (_) => _runAutonomousTick(),
    );
    _eyeTrackTimer = Timer.periodic(
      const Duration(milliseconds: 3400),
      (_) => _runEyeLookTick(),
    );
  }

  void setAutonomousEnabled(bool enabled) {
    _autonomousEnabled = enabled;
    notifyListeners();
  }

  Future<void> triggerEmotion(
    CompanionEmotion emotion, {
    String reason = 'manual',
    bool lockTask = false,
    Duration? revertAfter,
  }) async {
    _busyWithTask = lockTask;
    _snapshot = EmotionSnapshot(
      emotion: emotion,
      eyeX: _snapshot.eyeX,
      eyeY: _snapshot.eyeY,
      reason: reason,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
    await nativeBridge.updateOverlayEmotion(emotion.jsKey);

    if (revertAfter != null) {
      Future<void>.delayed(revertAfter, () {
        _busyWithTask = false;
        triggerEmotion(CompanionEmotion.normal, reason: 'auto_revert');
      });
    }
  }

  Future<void> _runEyeLookTick() async {
    if (!_autonomousEnabled || _busyWithTask) return;
    final x = (_rng.nextDouble() * 1.6) - 0.8;
    final y = (_rng.nextDouble() * 1.0) - 0.5;
    _snapshot = EmotionSnapshot(
      emotion: _snapshot.emotion,
      eyeX: x,
      eyeY: y,
      reason: _snapshot.reason,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
    await nativeBridge.setOverlayLook(x, y);
  }

  Future<void> _runAutonomousTick() async {
    if (!_autonomousEnabled || _busyWithTask) return;

    final ctx = await nativeBridge.getForegroundContext();
    final pkg = (ctx['package'] ?? '').toLowerCase();
    if (pkg.contains('youtube') ||
        pkg.contains('netflix') ||
        pkg.contains('vlc') ||
        pkg.contains('mxtech')) {
      await triggerEmotion(CompanionEmotion.movieMode, reason: 'watching_video');
      return;
    }
    if (pkg.contains('kindle') ||
        pkg.contains('reader') ||
        pkg.contains('docs')) {
      await triggerEmotion(CompanionEmotion.readingBook, reason: 'reading_app');
      return;
    }

    try {
      final level = await _battery.batteryLevel;
      final state = await _battery.batteryState;
      if (state == BatteryState.charging && level < 98) {
        await triggerEmotion(CompanionEmotion.charging, reason: 'charging');
        return;
      }
      // Tired/Zzz ONLY when battery is critically low (<= 12%), never during normal use!
      if (level > 0 && level <= 12) {
        await triggerEmotion(
          CompanionEmotion.tiredResting,
          reason: 'critical_battery',
        );
        return;
      }
    } catch (_) {}

    final roll = _rng.nextInt(100);
    if (roll < 28) {
      await triggerEmotion(
        CompanionEmotion.miniJumps,
        reason: 'playful_idle',
        revertAfter: const Duration(milliseconds: 2300),
      );
    } else if (roll < 48) {
      await triggerEmotion(
        CompanionEmotion.happy,
        reason: 'cheerful_idle',
        revertAfter: const Duration(milliseconds: 2600),
      );
    } else if (_snapshot.emotion != CompanionEmotion.normal) {
      await triggerEmotion(CompanionEmotion.normal, reason: 'idle_calm');
    }
  }

  @override
  void dispose() {
    _lifeLoopTimer?.cancel();
    _eyeTrackTimer?.cancel();
    super.dispose();
  }
}
