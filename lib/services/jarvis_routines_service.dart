import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/models/spedo_device.dart';
import 'package:spedo_ai/services/iot_nodemcu_service.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';

class RoutineExecutionResult {
  final String routineId;
  final String messageGu;
  final String messageHi;
  final String messageEn;

  const RoutineExecutionResult({
    required this.routineId,
    required this.messageGu,
    required this.messageHi,
    required this.messageEn,
  });
}

class JarvisRoutinesService {
  static const String _customRoutinesKey = 'spedo_custom_routines_v1';

  const JarvisRoutinesService();

  Future<List<Map<String, dynamic>>> loadCustomRoutines() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_customRoutinesKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCustomRoutines(List<Map<String, dynamic>> routines) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customRoutinesKey, jsonEncode(routines));
  }

  Future<int> _setAllSmartDevices(
    IotNodeMcuService iotService,
    List<SpedoDevice> devices,
    bool turnOn, {
    required String authToken,
  }) async {
    int okCount = 0;
    for (final dev in devices) {
      final ok = await iotService.toggleDevice(
        dev,
        turnOn,
        authToken: authToken,
      );
      if (ok) okCount++;
    }
    return okCount;
  }

  Future<RoutineExecutionResult?> tryRunRoutine({
    required String lower,
    required NativeBridgeService nativeBridge,
    required IotNodeMcuService iotService,
    required List<SpedoDevice> devices,
    required String authToken,
  }) async {
    // 1. Night / Sleep Routine
    if (lower.contains('good night mode') ||
        lower.contains('night mode') ||
        lower.contains('sleep mode') ||
        lower.contains('sleep routine') ||
        lower.contains('suva jau') ||
        lower.contains('suvano samay') ||
        lower.contains('સૂવા જાઉં') ||
        lower.contains('સૂવાનો સમય') ||
        lower.contains('નાઇટ મોડ') ||
        lower.contains('सोने जा रहा') ||
        lower.contains('नाइट मोड')) {
      await nativeBridge.setBrightness(0.15);
      await nativeBridge.adjustVolume('mute');
      await nativeBridge.toggleTorch(false);
      final offCount = devices.isNotEmpty
          ? await _setAllSmartDevices(
              iotService,
              devices,
              false,
              authToken: authToken,
            )
          : 0;
      final iotNoteGu =
          offCount > 0 ? ' અને $offCount સ્માર્ટ ડિવાઇસ બંધ કર્યા' : '';
      final iotNoteHi =
          offCount > 0 ? ' और $offCount स्मार्ट डिवाइस बंद किए' : '';
      final iotNoteEn =
          offCount > 0 ? ' and turned OFF $offCount smart device(s)' : '';
      return RoutineExecutionResult(
        routineId: 'night_sleep',
        messageGu:
            'નાઇટ મોડ ચાલુ! બ્રાઇટનેસ ઓછી, વોલ્યુમ મ્યુટ, ટોર્ચ બંધ$iotNoteGu. શુભ રાત્રિ!',
        messageHi:
            'नाइट मोड चालू! ब्राइटनेस कम, वॉल्यूम म्यूट, टॉर्च बंद$iotNoteHi। शुभ रात्रि!',
        messageEn:
            'Sleep routine activated: low brightness, muted volume, torch OFF$iotNoteEn. Good night!',
      );
    }

    // 2. Study / Deep Focus Mode (45-min Pomodoro timer)
    if (lower.contains('study mode') ||
        lower.contains('focus mode') ||
        lower.contains('jee mode') ||
        lower.contains('padhai mode') ||
        lower.contains('abhyas mode') ||
        lower.contains('સ્ટડી મોડ') ||
        lower.contains('ફોકસ મોડ') ||
        lower.contains('અભ્યાસ મોડ') ||
        lower.contains('વાંચવા બેસું') ||
        lower.contains('पढ़ाई मोड') ||
        lower.contains('फोकस मोड')) {
      await nativeBridge.setBrightness(0.65);
      await nativeBridge.adjustVolume('mute');
      await nativeBridge.scheduleReminder(
        delaySeconds: 45 * 60,
        title: 'Spedo Focus Complete',
        message: '45-minute study session complete! Take a 5-minute break.',
      );
      return const RoutineExecutionResult(
        routineId: 'study_focus',
        messageGu:
            'સ્ટડી ફોકસ મોડ ચાલુ! બ્રાઇટનેસ 65%, વોલ્યુમ મ્યુટ અને 45 મિનિટનો બ્રેક રિમાઇન્ડર સેટ કર્યો છે. બેસ્ટ ઓફ લક!',
        messageHi:
            'स्टडी फोकस मोड चालू! ब्राइटनेस 65%, वॉल्यूम म्यूट और 45 मिनट का रिमाइंडर सेट कर दिया। शुभकामनाएँ!',
        messageEn:
            'Study Focus Mode ON: brightness 65%, volume muted, and a 45-minute focus reminder set. Stay sharp!',
      );
    }

    // 3. Morning Wake Routine
    if (lower.contains('morning mode') ||
        lower.contains('morning routine') ||
        lower.contains('wake up mode') ||
        lower.contains('savar nu routine') ||
        lower.contains('સવારનું રૂટીન') ||
        lower.contains('મોર્નિંગ મોડ') ||
        lower.contains('मॉर्निंग मोड')) {
      await nativeBridge.setBrightness(0.85);
      await nativeBridge.adjustVolume('up');
      final onCount = devices.isNotEmpty
          ? await _setAllSmartDevices(
              iotService,
              devices,
              true,
              authToken: authToken,
            )
          : 0;
      final stats = await nativeBridge.getMobileDoctorStats();
      final pct = stats['batteryPct'] ?? 0;
      final iotNoteGu = onCount > 0 ? ', $onCount સ્માર્ટ ડિવાઇસ ચાલુ' : '';
      final iotNoteHi = onCount > 0 ? ', $onCount स्मार्ट डिवाइस चालू' : '';
      final iotNoteEn = onCount > 0 ? ', $onCount smart device(s) ON' : '';
      return RoutineExecutionResult(
        routineId: 'morning_wake',
        messageGu:
            'ગુડ મોર્નિંગ રૂટીન ચાલુ! બ્રાઇટનેસ 85%, ફોન બેટરી $pct%$iotNoteGu. આજનો દિવસ શાનદાર જાય!',
        messageHi:
            'गुड मॉर्निंग रूटीन चालू! ब्राइटनेस 85%, बैटरी $pct%$iotNoteHi। आपका दिन शानदार रहे!',
        messageEn:
            'Morning routine ON: brightness 85%, battery $pct%$iotNoteEn. Have an awesome day!',
      );
    }

    // 4. Leaving Home Routine
    if (lower.contains('leaving home') ||
        lower.contains('leave home') ||
        lower.contains('away mode') ||
        lower.contains('bahar jau') ||
        lower.contains('બહાર જાઉં છું') ||
        lower.contains('ઘરની બહાર') ||
        lower.contains('बाहर जा रहा')) {
      await nativeBridge.setBrightness(1.0);
      await nativeBridge.toggleTorch(false);
      final offCount = devices.isNotEmpty
          ? await _setAllSmartDevices(
              iotService,
              devices,
              false,
              authToken: authToken,
            )
          : 0;
      final stats = await nativeBridge.getMobileDoctorStats();
      final pct = (stats['batteryPct'] as num?)?.toInt() ?? 0;
      final lowWarnGu = (pct > 0 && pct <= 30)
          ? ' ધ્યાન રાખજો, બેટરી $pct% છે.'
          : ' બેટરી $pct% છે.';
      final lowWarnHi = (pct > 0 && pct <= 30)
          ? ' ध्यान रखें, बैटरी $pct% है।'
          : ' बैटरी $pct% है।';
      final lowWarnEn = (pct > 0 && pct <= 30)
          ? ' Heads up, battery is at $pct%.'
          : ' Battery is at $pct%.';
      return RoutineExecutionResult(
        routineId: 'leave_home',
        messageGu:
            'અવે મોડ ચાલુ! $offCount સ્માર્ટ ડિવાઇસ બંધ અને આઉટડોર બ્રાઇટનેસ ફુલ.$lowWarnGu',
        messageHi:
            'अवे मोड चालू! $offCount स्मार्ट डिवाइस बंद और ब्राइटनेस फुल।$lowWarnHi',
        messageEn:
            'Away mode ON: turned OFF $offCount smart device(s) and set full brightness.$lowWarnEn',
      );
    }

    // 5. Battery Saver Routine
    if (lower.contains('battery saver') ||
        lower.contains('power saver') ||
        lower.contains('save battery') ||
        lower.contains('battery bachav') ||
        lower.contains('બેટરી બચાવ') ||
        lower.contains('પાવર સેવર') ||
        lower.contains('बैटरी बचा')) {
      await nativeBridge.setBrightness(0.20);
      await nativeBridge.toggleTorch(false);
      await nativeBridge.openSystemPanel('battery');
      final stats = await nativeBridge.getMobileDoctorStats();
      final pct = stats['batteryPct'] ?? 0;
      final temp = stats['batteryTempC'] ?? 0;
      return RoutineExecutionResult(
        routineId: 'battery_saver',
        messageGu:
            'પાવર સેવર મોડ! બ્રાઇટનેસ 20%, ટોર્ચ બંધ, અને Battery Saver સેટિંગ ખોલ્યું. બેટરી $pct% ($temp°C).',
        messageHi:
            'पावर सेवर मोड! ब्राइटनेस 20%, टॉर्च बंद और Battery Saver सेटिंग खोली। बैटरी $pct% ($temp°C)।',
        messageEn:
            'Power Saver active: brightness 20%, torch OFF, opened Battery Saver settings. Battery $pct% ($temp°C).',
      );
    }

    return null;
  }
}
