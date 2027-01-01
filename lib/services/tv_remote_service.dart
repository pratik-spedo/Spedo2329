import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/services/firebase_service.dart';
import 'package:spedo_ai/services/voice_pool_router.dart';

class TvRemoteDevice {
  final String name;
  final String address;

  const TvRemoteDevice({required this.name, required this.address});

  factory TvRemoteDevice.fromMap(Map<dynamic, dynamic> map) => TvRemoteDevice(
        name: map['name']?.toString() ?? 'Bluetooth device',
        address: map['address']?.toString() ?? '',
      );
}

class TvCommandResult {
  final String reply;
  final bool usedAi;
  final List<Map<String, Object?>> steps;

  const TvCommandResult({
    required this.reply,
    required this.usedAi,
    required this.steps,
  });
}

class TvRemoteService extends ChangeNotifier {
  TvRemoteService._() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static final TvRemoteService instance = TvRemoteService._();
  static const MethodChannel _channel = MethodChannel('com.spedo.ai/tv_remote');
  static const String _voiceControlPreference = 'spedo_tv_voice_control_v1';

  bool _isSupported = false;
  bool _permissionsGranted = false;
  bool _isConnected = false;
  bool _isConnecting = false;
  bool _voiceControlEnabled = false;
  bool _initialized = false;
  String _connectedDeviceName = '';
  String _connectedAddress = '';
  String _lastActionFeedback = '';
  List<TvRemoteDevice> _bondedDevices = const [];
  VoicePoolRouter? _router;
  FirebaseService? _firebase;
  String Function()? _language;
  String Function()? _companion;

  bool get isSupported => _isSupported;
  bool get permissionsGranted => _permissionsGranted;
  bool get isConnected => _isConnected;
  bool get isConnecting => _isConnecting;
  bool get voiceControlEnabled => _voiceControlEnabled;
  String get connectedDeviceName => _connectedDeviceName;
  String get connectedAddress => _connectedAddress;
  String get lastActionFeedback => _lastActionFeedback;
  List<TvRemoteDevice> get bondedDevices => List.unmodifiable(_bondedDevices);

  void configure({
    required VoicePoolRouter router,
    required FirebaseService firebase,
    required String Function() language,
    required String Function() companion,
  }) {
    _router = router;
    _firebase = firebase;
    _language = language;
    _companion = companion;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _voiceControlEnabled = prefs.getBool(_voiceControlPreference) ?? false;
      final state = await _channel.invokeMapMethod<String, dynamic>(
            'checkSupportAndPermissions',
          ) ??
          const <String, dynamic>{};
      _isSupported = state['supported'] == true;
      _permissionsGranted = state['permissionsGranted'] == true;
      _applyNativeState(state);
      if (_permissionsGranted) {
        await refreshBondedDevices();
      }
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'Bluetooth remote is unavailable.';
    } on MissingPluginException {
      _lastActionFeedback = 'Bluetooth remote is unavailable on this platform.';
    }
    notifyListeners();
  }

  Future<bool> requestBluetoothPermissions() async {
    await initialize();
    if (!_isSupported) {
      _lastActionFeedback = 'Bluetooth HID remote requires Android 9 or newer.';
      notifyListeners();
      return false;
    }
    try {
      final response = await _channel.invokeMapMethod<String, dynamic>(
        'requestBluetoothPermissions',
      );
      _permissionsGranted = response?['granted'] == true;
      if (_permissionsGranted) await refreshBondedDevices();
      notifyListeners();
      return _permissionsGranted;
    } on PlatformException catch (error) {
      _lastActionFeedback =
          error.message ?? 'Bluetooth permission request failed.';
      notifyListeners();
      return false;
    }
  }

  Future<void> prepareRemote() async {
    await initialize();
    if (!_isSupported) {
      _lastActionFeedback = 'Bluetooth HID remote requires Android 9 or newer.';
      notifyListeners();
      return;
    }
    if (!_permissionsGranted && !await requestBluetoothPermissions()) return;
    try {
      await _channel.invokeMethod<bool>('startHidService');
      await refreshBondedDevices();
    } on PlatformException catch (error) {
      _lastActionFeedback =
          error.message ?? 'Could not start Bluetooth remote.';
    }
    notifyListeners();
  }

  Future<void> setVoiceControlEnabled(bool enabled) async {
    _voiceControlEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_voiceControlPreference, enabled);
    notifyListeners();
  }

  Future<void> makeDiscoverable() async {
    await prepareRemote();
    if (!_permissionsGranted || !_isSupported) return;
    try {
      await _channel.invokeMethod<bool>('makeDiscoverable');
      _lastActionFeedback =
          'Allow pairing, then select Spedo AI Remote on your TV.';
    } on PlatformException catch (error) {
      _lastActionFeedback =
          error.message ?? 'Could not make this phone discoverable.';
    }
    notifyListeners();
  }

  Future<void> refreshBondedDevices() async {
    if (!_permissionsGranted && _isSupported) return;
    try {
      final values =
          await _channel.invokeListMethod<dynamic>('getBondedDevices');
      _bondedDevices = (values ?? const [])
          .whereType<Map<dynamic, dynamic>>()
          .map(TvRemoteDevice.fromMap)
          .where((device) => device.address.isNotEmpty)
          .toList();
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'Could not read paired devices.';
    }
    notifyListeners();
  }

  Future<void> connectDevice(String address) async {
    await prepareRemote();
    if (!_permissionsGranted || address.isEmpty) return;
    _isConnecting = true;
    _lastActionFeedback = 'Connecting to Bluetooth TV…';
    notifyListeners();
    try {
      await _channel.invokeMethod<bool>('connectDevice', {'address': address});
    } on PlatformException catch (error) {
      _isConnecting = false;
      _lastActionFeedback =
          error.message ?? 'Could not connect to this device.';
      notifyListeners();
    }
  }

  Future<void> reconnectLastDevice() async {
    await prepareRemote();
    if (!_permissionsGranted) return;
    try {
      _isConnecting = true;
      notifyListeners();
      await _channel.invokeMethod<bool>('reconnectLastDevice');
    } on PlatformException catch (error) {
      _isConnecting = false;
      _lastActionFeedback =
          error.message ?? 'No recent TV connection is available.';
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    try {
      await _channel.invokeMethod<bool>('disconnectDevice');
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'Could not disconnect.';
      notifyListeners();
    }
  }

  Future<void> stopService() async {
    try {
      await _channel.invokeMethod<bool>('stopHidService');
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'Could not stop Bluetooth remote.';
      notifyListeners();
    }
  }

  Future<bool> sendKey(String action, {int repeat = 1}) async {
    if (!_isConnected) return _notConnected();
    try {
      await _channel.invokeMethod<bool>('sendKey', {
        'action': action,
        'repeat': repeat.clamp(1, 15),
      });
      _lastActionFeedback = _actionLabel(action);
      notifyListeners();
      return true;
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'TV command failed.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> typeText(String text, {bool submitEnter = false}) async {
    if (!_isConnected) return _notConnected();
    try {
      await _channel.invokeMethod<bool>('typeText', {
        'text': text,
        'submitEnter': submitEnter,
      });
      _lastActionFeedback = 'Sent text to TV.';
      notifyListeners();
      return true;
    } on PlatformException catch (error) {
      _lastActionFeedback = error.message ?? 'Could not type on TV.';
      notifyListeners();
      return false;
    }
  }

  bool _notConnected() {
    _lastActionFeedback = 'Connect a TV or Jio set-top box first.';
    notifyListeners();
    return false;
  }

  Future<TvCommandResult?> executeNaturalTvCommand(
    String userPrompt, {
    bool explicit = false,
  }) async {
    final prompt = userPrompt.trim();
    if (prompt.isEmpty || !_isConnected) return null;
    if (!explicit && (!_voiceControlEnabled || !_looksLikeTvCommand(prompt))) {
      return null;
    }

    final localSteps = _matchLocalCommand(prompt);
    if (localSteps != null && localSteps.isNotEmpty) {
      final valid = _validateSteps(localSteps);
      if (valid.isEmpty) return null;
      await _channel.invokeMethod<bool>('sendSequence', {'steps': valid});
      final reply = _localReply(prompt, valid);
      _lastActionFeedback = reply;
      notifyListeners();
      return TvCommandResult(reply: reply, usedAi: false, steps: valid);
    }

    if (!_looksLikeTvCommand(prompt) && !explicit) return null;
    final router = _router;
    if (router == null) return null;
    final accounts = router.accounts;
    if (!accounts.any((account) =>
        account.enabled &&
        !account.isCoolingDown &&
        account.apiKey.trim().isNotEmpty)) {
      return null;
    }

    final result = await router.fallbackService.completeWithAccounts(
      accounts: accounts,
      maxTokens: 320,
      messages: [
        {
          'role': 'system',
          'content':
              '''You control a connected Bluetooth TV or set-top box. Understand Gujarati, Hindi, Hinglish, and English. Return strict JSON only with shape {"reply":"short confirmation in the user's language","steps":[{"action":"...","repeat":1,"text":"","submit":false}]}. Allowed actions: volume_up, volume_down, mute, play_pause, next, previous, fast_forward, rewind, home, back, search, menu, channel_up, channel_down, power, sleep, up, down, left, right, ok, enter, escape, backspace, tab, type_text. Use type_text with submit true for search text. Never claim an action that is not in steps. Return empty steps if the request is unrelated or unsupported.''',
        },
        {
          'role': 'user',
          'content': jsonEncode(
              {'request': prompt, 'connectedDevice': _connectedDeviceName}),
        },
      ],
    );
    final decoded = _decodePlan(result.text);
    final steps = _validateSteps(decoded['steps']);
    if (steps.isEmpty) {
      if (!explicit) return null;
      return TvCommandResult(
        reply: decoded['reply']?.toString().trim().isNotEmpty == true
            ? decoded['reply'].toString().trim()
            : 'I could not map that to a TV control.',
        usedAi: true,
        steps: const [],
      );
    }
    await _channel.invokeMethod<bool>('sendSequence', {'steps': steps});
    final reply = decoded['reply']?.toString().trim().isNotEmpty == true
        ? decoded['reply'].toString().trim()
        : 'Done on $_connectedDeviceName.';
    _lastActionFeedback = reply;
    notifyListeners();
    await _firebase?.logSearchHistory(
      query: prompt,
      reply: reply,
      language: _language?.call() ?? 'en',
      source: 'tv_remote_ai',
      companion: _companion?.call() ?? '23',
    );
    return TvCommandResult(reply: reply, usedAi: true, steps: steps);
  }

  Map<String, dynamic> _decodePlan(String raw) {
    var source = raw.trim();
    if (source.startsWith('```')) {
      source = source.replaceFirst(
          RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
      source = source.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final decoded = jsonDecode(source);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
  }

  List<Map<String, Object?>>? _matchLocalCommand(String prompt) {
    final text = prompt.toLowerCase().trim();
    final number = int.tryParse(
            RegExp(r'\b(\d{1,2})\b').firstMatch(text)?.group(1) ?? '') ??
        1;
    final count = number.clamp(1, 15);

    if (RegExp(r'(youtube|netflix|prime video|search|શોધ|खोज)')
        .hasMatch(text)) {
      final query = text
          .replaceAll(
              RegExp(r'\b(youtube|netflix|prime video|search|find|ma|में)\b',
                  caseSensitive: false),
              ' ')
          .replaceAll(
              RegExp(r'(search kar|search karo|શોધ|खोजो|खोज कर|खोजें)',
                  caseSensitive: false),
              ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (query.isNotEmpty) {
        return [
          {'action': 'search', 'repeat': 1},
          {'action': 'type_text', 'text': query, 'submit': true},
        ];
      }
      return [
        {'action': 'search', 'repeat': 1}
      ];
    }

    if (RegExp(r'\b(volume|awaj|awaaj|sound|વોલ્યુમ|અવાજ|आवाज़|आवाज)\b')
            .hasMatch(text) ||
        text.contains('અવાજ') ||
        text.contains('आवाज')) {
      if (RegExp(r'(mute|મ્યૂટ|બંધ કર|चुप|म्यूट)').hasMatch(text)) {
        return [
          {'action': 'mute', 'repeat': 1}
        ];
      }
      final down = RegExp(r'(down|lower|reduce|less|ochho|ઓછો|ઘટાડ|कम|धीमा)')
          .hasMatch(text);
      final up = RegExp(r'(up|raise|increase|more|vadhar|વધાર|વધુ|ज्यादा|बढ़ा)')
          .hasMatch(text);
      if (down || up) {
        return [
          {'action': down ? 'volume_down' : 'volume_up', 'repeat': count}
        ];
      }
    }

    if (RegExp(r'(channel|ચેનલ|चैनल)').hasMatch(text)) {
      final up = RegExp(r'(up|next|વધાર|આગળ|ऊपर|अगला)').hasMatch(text);
      final down =
          RegExp(r'(down|previous|નીચે|પાછળ|नीचे|पिछला)').hasMatch(text);
      if (up || down) {
        return [
          {'action': up ? 'channel_up' : 'channel_down', 'repeat': count}
        ];
      }
    }

    final directions = <String, List<String>>{
      'up': ['up', ' ઉપર', 'ऊपर'],
      'down': ['down', 'niche', 'નીચે', ' नीचे'],
      'left': ['left', 'ડાબે', 'बाएं'],
      'right': ['right', 'જમણે', 'दाएं'],
    };
    for (final entry in directions.entries) {
      if (entry.value.any(text.contains)) {
        final steps = <Map<String, Object?>>[
          {'action': entry.key, 'repeat': count},
        ];
        if (RegExp(r'(then|pachi|પછી|फिर).*(ok|enter|dabav|દબાવ|दबाओ)')
            .hasMatch(text)) {
          steps.add({'action': 'ok', 'repeat': 1});
        }
        return steps;
      }
    }

    final actions = <String, List<String>>{
      'mute': ['mute', 'મ્યૂટ', 'म्यूट'],
      'play_pause': ['pause', 'play', 'રોક', 'ચાલુ', 'પોઝ', 'चलाओ', 'रोक'],
      'back': ['back', 'પાછા', 'પાછળ', 'वापस'],
      'home': ['home', 'ઘર', 'होम'],
      'menu': ['menu', 'મેનુ', 'मेनू'],
      'power': ['power', 'sleep', 'સ્લીપ', 'બંધ કર', 'पावर', 'सुला'],
      'ok': ['ok', 'enter', 'confirm', 'દબાવ', 'ओके', 'एंटर'],
      'next': ['next', 'આગળનું', 'अगला'],
      'previous': ['previous', 'પાછલું', 'पिछला'],
      'fast_forward': ['fast forward', 'ઝડપથી આગળ', 'तेज़ आगे'],
      'rewind': ['rewind', 'પાછું ચલાવ', 'पीछे चलाओ'],
    };
    for (final entry in actions.entries) {
      if (entry.value.any(text.contains)) {
        return [
          {'action': entry.key, 'repeat': 1}
        ];
      }
    }
    return null;
  }

  List<Map<String, Object?>> _validateSteps(Object? raw) {
    if (raw is! List) return const [];
    const allowed = {
      'volume_up',
      'volume_down',
      'mute',
      'play_pause',
      'next',
      'previous',
      'fast_forward',
      'rewind',
      'home',
      'back',
      'search',
      'menu',
      'channel_up',
      'channel_down',
      'power',
      'sleep',
      'up',
      'down',
      'left',
      'right',
      'ok',
      'enter',
      'escape',
      'backspace',
      'tab',
      'type_text',
    };
    final steps = <Map<String, Object?>>[];
    for (final item in raw.take(40)) {
      if (item is! Map) continue;
      final action = item['action']?.toString() ?? '';
      if (!allowed.contains(action)) continue;
      final repeat =
          item['repeat'] is num ? (item['repeat'] as num).round() : 1;
      final step = <String, Object?>{
        'action': action,
        'repeat': repeat.clamp(1, 15),
      };
      if (action == 'type_text') {
        final text = item['text']?.toString() ?? '';
        final ascii = String.fromCharCodes(
            text.runes.where((rune) => rune >= 32 && rune <= 126));
        if (ascii.isEmpty) continue;
        step['text'] = ascii.substring(0, ascii.length.clamp(0, 160).toInt());
        step['submit'] = item['submit'] == true;
      }
      steps.add(step);
    }
    return steps;
  }

  bool _looksLikeTvCommand(String prompt) {
    final text = prompt.toLowerCase();
    return RegExp(
      r'(\btv\b|television|jio|set.?top|remote|youtube|netflix|prime video|volume|awaj|awaaj|channel|ચેનલ|વોલ્યુમ|અવાજ|આવાજ|आवाज़|आवाज|play|pause|mute|channel|power|sleep|menu|search|શોધ|खोज|back|home|left|right|up|down|niche|નીચે|ऊपर|वापस|દબાવ|दबाओ)',
    ).hasMatch(text);
  }

  String _localReply(String prompt, List<Map<String, Object?>> steps) {
    if (prompt.contains('કરી') ||
        prompt.contains('વધાર') ||
        prompt.contains('ઘટાડ')) {
      return 'ટીવી પર કરી દીધું.';
    }
    if (RegExp(r'[\u0900-\u097F]').hasMatch(prompt)) return 'टीवी पर कर दिया।';
    return 'Done on $_connectedDeviceName.';
  }

  String _actionLabel(String action) => action.replaceAll('_', ' ');

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method != 'onConnectionStateChanged' || call.arguments is! Map) {
      return;
    }
    _applyNativeState(Map<dynamic, dynamic>.from(call.arguments as Map));
    notifyListeners();
  }

  void _applyNativeState(Map<dynamic, dynamic> state) {
    final status = state['status']?.toString() ?? 'disconnected';
    _isConnected = status == 'connected';
    _isConnecting = status == 'connecting';
    _connectedDeviceName =
        _isConnected ? state['deviceName']?.toString() ?? 'TV' : '';
    _connectedAddress =
        _isConnected ? state['deviceAddress']?.toString() ?? '' : '';
  }
}
