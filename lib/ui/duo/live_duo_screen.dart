import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/live_duo_service.dart';

class _HangoutMessage {
  final String role; // 'user' | '23' | '29'
  final String text;
  final String actionBadge;
  final bool isBanter;

  const _HangoutMessage({
    required this.role,
    required this.text,
    this.actionBadge = '',
    this.isBanter = false,
  });
}

class LiveDuoScreen extends StatefulWidget {
  final String initialTopic;
  final String initialStyle;
  final bool autoStart;

  const LiveDuoScreen({
    super.key,
    this.initialTopic = '',
    this.initialStyle = 'podcast',
    this.autoStart = false,
  });

  @override
  State<LiveDuoScreen> createState() => _LiveDuoScreenState();
}

class _LiveDuoScreenState extends State<LiveDuoScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final LiveDuoService _duoService = const LiveDuoService();

  late final AnimationController _pulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  )..repeat(reverse: true);

  SpedoProvider? _provider;
  Timer? _idleBanterTimer;

  bool _sessionActive = false;
  bool _dualOverlayOn = true;
  bool _startedOverlayForDuo = false;
  bool _idleBanterEnabled = true;
  bool _useStudioVoices = true;
  bool _thinking = false;
  bool _speaking = false;
  bool _listening = false;
  String _activeSpeaker = '';
  String _statusLine = '';
  int _runToken = 0;
  int _banterCountSinceUser = 0;

  final List<_HangoutMessage> _messages = [];
  final List<Map<String, String>> _history = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialTopic.trim().isNotEmpty) {
      _inputCtrl.text = widget.initialTopic.trim();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _provider = context.read<SpedoProvider>();
      _provider!.duoVoiceListener = _onUserSpoke;
      _provider!.duoTimeoutListener = _onMicTimeout;
      if (_dualOverlayOn) {
        if (!_provider!.overlayEnabled) _startedOverlayForDuo = true;
        unawaited(_provider!.nativeBridge.setDuoOverlayMode(true));
      }
      if (widget.autoStart) {
        _startThreeWaySession();
      }
    });
  }

  @override
  void dispose() {
    _runToken++;
    _idleBanterTimer?.cancel();
    _pulseCtrl.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    final p = _provider;
    if (p != null) {
      p.duoVoiceListener = null;
      p.duoTimeoutListener = null;
      unawaited(p.stopDuoMic());
      unawaited(p.voiceService.stopSpeaking());
      unawaited(p.nativeBridge.setDuoActiveSpeaker(''));
      unawaited(p.nativeBridge.setDuoOverlayMode(false));
      if (_startedOverlayForDuo && !p.overlayEnabled) {
        unawaited(p.nativeBridge.stopOverlay());
      }
    }
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  Future<String> _buildDeviceContext() async {
    final p = _provider;
    if (p == null) return '';
    try {
      final stats = await p.nativeBridge.getMobileDoctorStats();
      final pct = stats['batteryPct'] ?? 0;
      final now = DateTime.now();
      return 'time=${now.hour}:${now.minute.toString().padLeft(2, '0')}, battery=$pct%';
    } catch (_) {
      return '';
    }
  }

  Future<void> _toggleDualOverlay(bool enabled) async {
    setState(() => _dualOverlayOn = enabled);
    final p = _provider;
    if (p == null) return;
    if (enabled) {
      if (!p.overlayEnabled) _startedOverlayForDuo = true;
      await p.nativeBridge.setDuoOverlayMode(true);
    } else {
      await p.nativeBridge.setDuoOverlayMode(false);
      if (_startedOverlayForDuo && !p.overlayEnabled) {
        _startedOverlayForDuo = false;
        await p.nativeBridge.stopOverlay();
      }
    }
  }

  Future<void> _startThreeWaySession() async {
    final p = _provider;
    if (p == null) return;
    if (p.isLiveActive) {
      await p.toggleLiveConversation();
    }
    if (p.isFastVoiceActive) {
      await p.stopFastVoiceMode();
    }
    if (_dualOverlayOn) {
      unawaited(p.nativeBridge.setDuoOverlayMode(true));
    }
    setState(() {
      _sessionActive = true;
      _banterCountSinceUser = 0;
      _statusLine = p.languageCode == 'gu'
          ? '3-Way Live ચાલુ! તમે, 23 અને 29 બધા સાથે છો.'
          : p.languageCode == 'hi'
              ? '3-Way Live चालू! आप, 23 और 29 साथ हैं।'
              : '3-Way Live ON — You, 23 & 29 are live together!';
    });

    final initial = _inputCtrl.text.trim();
    if (initial.isNotEmpty) {
      _inputCtrl.clear();
      await _processUserTurn(initial);
    } else {
      await _triggerSpontaneousBanter();
    }
  }

  Future<void> _stopThreeWaySession() async {
    _runToken++;
    _idleBanterTimer?.cancel();
    final p = _provider;
    if (p != null) {
      await p.stopDuoMic();
      await p.voiceService.stopSpeaking();
      unawaited(p.nativeBridge.setDuoActiveSpeaker(''));
    }
    if (!mounted) return;
    setState(() {
      _sessionActive = false;
      _thinking = false;
      _speaking = false;
      _listening = false;
      _activeSpeaker = '';
      _statusLine = '';
    });
  }

  /// Instant Barge-In: immediately silences 23/29 and listens to the user!
  Future<void> _interruptAndListen() async {
    final p = _provider;
    if (p == null) return;
    _runToken++;
    _idleBanterTimer?.cancel();
    await p.voiceService.stopSpeaking();
    unawaited(p.nativeBridge.setDuoActiveSpeaker(''));
    if (!mounted) return;
    setState(() {
      _sessionActive = true;
      _thinking = false;
      _speaking = false;
      _activeSpeaker = '';
      _listening = true;
      _statusLine = p.languageCode == 'gu'
          ? 'બોલો — 23 અને 29 બંને સાંભળી રહ્યા છે!'
          : p.languageCode == 'hi'
              ? 'बोलिए — 23 और 29 दोनों सुन रहे हैं!'
              : 'Listening — both 23 & 29 are here!';
    });
    final ok = await p.listenOnceForDuo();
    if (!ok && mounted) {
      setState(() => _listening = false);
    }
  }

  void _onUserSpoke(String text) {
    final clean = text.trim();
    if (clean.isEmpty || !mounted) return;
    _banterCountSinceUser = 0;
    setState(() => _listening = false);
    unawaited(_processUserTurn(clean));
  }

  void _onMicTimeout() {
    if (!mounted) return;
    setState(() => _listening = false);
    if (_sessionActive && !_thinking && !_speaking) {
      _scheduleIdleBanter();
    }
  }

  void _scheduleIdleBanter() {
    _idleBanterTimer?.cancel();
    if (!_sessionActive || !_idleBanterEnabled) return;
    if (_banterCountSinceUser >= 2) {
      if (mounted) {
        setState(() {
          _statusLine = _provider?.languageCode == 'gu'
              ? 'તમારો વારો — બોલવા માટે માઇક ટેપ કરો!'
              : 'Your turn — tap mic or speak anytime!';
        });
      }
      return;
    }
    _idleBanterTimer = Timer(const Duration(seconds: 9), () {
      if (!mounted || !_sessionActive || _thinking || _speaking || _listening) {
        return;
      }
      unawaited(_triggerSpontaneousBanter());
    });
  }

  Future<void> _processUserTurn(String text) async {
    final p = _provider;
    if (p == null) return;
    final token = ++_runToken;
    _idleBanterTimer?.cancel();
    await p.voiceService.stopSpeaking();

    setState(() {
      _sessionActive = true;
      _thinking = true;
      _listening = false;
      _messages.add(_HangoutMessage(role: 'user', text: text));
      _history.add({'role': 'user', 'text': text});
      _statusLine = p.languageCode == 'gu'
          ? '23 & 29 વિચારી રહ્યા છે...'
          : '23 & 29 thinking...';
    });
    _scrollToBottom();

    final devCtx = await _buildDeviceContext();
    final res = await _duoService.requestDuoLiveTurn(
      trigger: 'user',
      userText: text,
      history: _history,
      languageCode: p.languageCode,
      userName: p.userName,
      deviceContext: devCtx,
      authToken: p.firebaseService.accessToken,
    );
    if (!mounted || token != _runToken) return;
    setState(() => _thinking = false);
    await _playTurns(res.turns, token, isBanter: false);
  }

  Future<void> _triggerSpontaneousBanter() async {
    final p = _provider;
    if (p == null || !_sessionActive || _thinking || _speaking) return;
    final token = ++_runToken;
    _banterCountSinceUser++;

    setState(() {
      _thinking = true;
      _statusLine = p.languageCode == 'gu'
          ? '23 અને 29 અંદરોઅંદર વાત કરી રહ્યા છે...'
          : '23 & 29 chatting...';
    });

    final devCtx = await _buildDeviceContext();
    final res = await _duoService.requestDuoLiveTurn(
      trigger: 'idle_banter',
      userText: '',
      history: _history,
      languageCode: p.languageCode,
      userName: p.userName,
      deviceContext: devCtx,
      authToken: p.firebaseService.accessToken,
    );
    if (!mounted || token != _runToken) return;
    setState(() => _thinking = false);
    if (res.turns.isEmpty) {
      _scheduleIdleBanter();
      return;
    }
    await _playTurns(res.turns, token, isBanter: true);
  }

  Future<void> _playTurns(
    List<DuoTurn> turns,
    int token, {
    required bool isBanter,
  }) async {
    final p = _provider;
    if (p == null || turns.isEmpty) return;

    // Kick off studio audio fetch for turn 0 immediately, then prefetch turn i+1 in parallel!
    Future<StudioTtsAudio?>? nextAudioFuture = _useStudioVoices
        ? _duoService.fetchStudioVoiceAudio(
            text: turns.first.text,
            speaker: turns.first.speaker,
            authToken: p.firebaseService.accessToken,
          )
        : null;

    setState(() => _speaking = true);

    for (int i = 0; i < turns.length; i++) {
      if (!mounted || token != _runToken) break;
      final turn = turns[i];

      // Prefetch next speaker's REAL studio audio while current speaker talks!
      final Future<StudioTtsAudio?>? currentAudioFuture = nextAudioFuture;
      if (_useStudioVoices && i + 1 < turns.length) {
        final nextTurn = turns[i + 1];
        nextAudioFuture = _duoService.fetchStudioVoiceAudio(
          text: nextTurn.text,
          speaker: nextTurn.speaker,
          authToken: p.firebaseService.accessToken,
        );
      } else {
        nextAudioFuture = null;
      }

      // Execute speaker's OWN assistant action right as they take the stage!
      String badge = '';
      if (turn.action != 'none' && turn.action.isNotEmpty) {
        final result = await p.executeCompanionAction(turn.action, turn.target);
        badge = result;
      }

      if (!mounted || token != _runToken) break;
      setState(() {
        _activeSpeaker = turn.speaker;
        _messages.add(
          _HangoutMessage(
            role: turn.speaker,
            text: turn.text,
            actionBadge: badge,
            isBanter: isBanter,
          ),
        );
        _history.add({'role': turn.speaker, 'text': turn.text});
        if (_history.length > 14) {
          _history.removeRange(0, _history.length - 14);
        }
        final moodTag = turn.emotion.isNotEmpty && turn.emotion != 'normal'
            ? turn.emotion.toUpperCase()
            : 'LIVE VOICE';
        _statusLine = '${turn.speaker} • $moodTag';
      });
      _scrollToBottom();

      unawaited(
        p.nativeBridge.setDuoActiveSpeaker(
          turn.speaker,
          emotion: turn.emotion.isNotEmpty ? turn.emotion : 'speaking',
        ),
      );

      StudioTtsAudio? studioAudio;
      if (currentAudioFuture != null) {
        studioAudio = await currentAudioFuture;
      }
      if (!mounted || token != _runToken) break;

      await p.voiceService.speakStudioOrFallback(
        text: turn.text,
        languageCode: p.languageCode,
        companion: turn.speaker == '29' ? CompanionType.c29 : CompanionType.c23,
        studioAudioBase64: studioAudio?.audioBase64,
        sampleRate: studioAudio?.sampleRate ?? 24000,
        resumeWakeAfter: false,
      );
    }

    if (!mounted || token != _runToken) return;
    setState(() {
      _speaking = false;
      _activeSpeaker = '';
    });
    unawaited(p.nativeBridge.setDuoActiveSpeaker(''));

    // Auto-rearm mic for seamless 3-way hangout!
    if (_sessionActive) {
      await _interruptAndListenSilent();
    }
  }

  Future<void> _interruptAndListenSilent() async {
    final p = _provider;
    if (p == null || !_sessionActive || _thinking || _speaking) return;
    setState(() {
      _listening = true;
      _statusLine = p.languageCode == 'gu'
          ? 'બોલો — હું સાંભળી રહ્યો છું...'
          : 'Listening...';
    });
    final ok = await p.listenOnceForDuo();
    if (!ok && mounted) {
      setState(() => _listening = false);
      _scheduleIdleBanter();
    }
  }

  Future<void> _sendTypedMessage() async {
    final txt = _inputCtrl.text.trim();
    if (txt.isEmpty) return;
    _inputCtrl.clear();
    _banterCountSinceUser = 0;
    await _processUserTurn(txt);
  }

  Future<void> _copyTranscript() async {
    if (_messages.isEmpty) return;
    final buf = StringBuffer();
    for (final m in _messages) {
      buf.writeln('${m.role.toUpperCase()}: ${m.text}');
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('3-Way Live transcript copied!')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<SpedoProvider>();
    final lang = p.languageCode;

    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.groups_rounded, color: Color(0xFF38BDF8), size: 22),
            SizedBox(width: 8),
            Text(
              '3-Way Live Duo',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ],
        ),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.copy_rounded, size: 20),
              tooltip: 'Copy Chat',
              onPressed: _copyTranscript,
            ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF04091A),
              Color(0xFF0B0A22),
              Color(0xFF1A0922),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Both 23 & 29 visible side-by-side simultaneously!
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    color: Colors.white.withValues(alpha: 0.04),
                    border: Border.all(
                      color: _activeSpeaker == '29'
                          ? const Color(0xFFF472B6).withValues(alpha: 0.65)
                          : _activeSpeaker == '23'
                              ? const Color(0xFF38BDF8).withValues(alpha: 0.65)
                              : Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          GestureDetector(
                            onTap: _interruptAndListen,
                            child: _LiveDuoAvatar(
                              label: '23',
                              asset: 'assets/companions/companion_23_3d.png',
                              accent: const Color(0xFF38BDF8),
                              speaking: _activeSpeaker == '23' && _speaking,
                              listening: _listening,
                              pulse: _pulseCtrl,
                            ),
                          ),
                          Column(
                            children: [
                              Icon(
                                _speaking
                                    ? Icons.graphic_eq_rounded
                                    : _listening
                                        ? Icons.mic_rounded
                                        : Icons.favorite_rounded,
                                color: _listening
                                    ? const Color(0xFF34D399)
                                    : _activeSpeaker == '29'
                                        ? const Color(0xFFF472B6)
                                        : const Color(0xFF38BDF8),
                                size: 28,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _thinking
                                    ? 'THINKING'
                                    : _speaking
                                        ? 'LIVE'
                                        : _listening
                                            ? 'YOU'
                                            : _sessionActive
                                                ? 'READY'
                                                : 'DUO',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.4,
                                  color: Colors.white.withValues(alpha: 0.78),
                                ),
                              ),
                            ],
                          ),
                          GestureDetector(
                            onTap: _interruptAndListen,
                            child: _LiveDuoAvatar(
                              label: '29',
                              asset: 'assets/companions/companion_29_3d.png',
                              accent: const Color(0xFFF472B6),
                              speaking: _activeSpeaker == '29' && _speaking,
                              listening: _listening,
                              pulse: _pulseCtrl,
                            ),
                          ),
                        ],
                      ),
                      if (_statusLine.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          _statusLine,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.76),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Compact Duo Feature Toggles (only active inside Duo Mode!)
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    FilterChip(
                      selected: _dualOverlayOn,
                      onSelected: _toggleDualOverlay,
                      label: const Text('Both Floating', style: TextStyle(fontSize: 11.5)),
                      selectedColor: const Color(0xFF38BDF8).withValues(alpha: 0.28),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      selected: _idleBanterEnabled,
                      onSelected: (v) {
                        setState(() => _idleBanterEnabled = v);
                        if (!v) _idleBanterTimer?.cancel();
                      },
                      label: const Text('Friend Banter', style: TextStyle(fontSize: 11.5)),
                      selectedColor: const Color(0xFFF472B6).withValues(alpha: 0.28),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      selected: _useStudioVoices,
                      onSelected: (v) => setState(() => _useStudioVoices = v),
                      label: const Text('Real Boy/Girl Voice', style: TextStyle(fontSize: 11.5)),
                      selectedColor: const Color(0xFF34D399).withValues(alpha: 0.28),
                    ),
                  ],
                ),
              ),

              // Live 3-Way Conversation Feed
              Expanded(
                child: _messages.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                lang == 'gu'
                                    ? '23 અને 29 બંને તમારી સાથે એકસાથે લાઇવ છે!\n\n• "23 YouTube ખોલ અને 29 ટોર્ચ ચાલુ કર"\n• તમે ચૂપ રહો ત્યારે બંને અંદરોઅંદર વાતો કરશે\n• ગમે ત્યારે માઇક/કેરેક્ટર ટેપ કરીને વચ્ચે બોલો'
                                    : lang == 'hi'
                                        ? '23 और 29 दोनों आपके साथ लाइव हैं!\n\n• "23 YouTube खोलो और 29 टॉर्च चालू करो"\n• चुप रहने पर दोनों आपस में बात करेंगे\n• कभी भी टैप करके बीच में बोलें'
                                        : 'Both 23 & 29 are live with you!\n\n• "23 open YouTube and 29 turn on torch"\n• When you are quiet, they chat with each other\n• Tap mic or either avatar to interrupt anytime',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 13.5,
                                  height: 1.55,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        itemCount: _messages.length,
                        itemBuilder: (_, idx) {
                          final m = _messages[idx];
                          final isUser = m.role == 'user';
                          final is29 = m.role == '29';
                          final accent = isUser
                              ? const Color(0xFF34D399)
                              : is29
                                  ? const Color(0xFFF472B6)
                                  : const Color(0xFF38BDF8);
                          return Align(
                            alignment: isUser
                                ? Alignment.center
                                : is29
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 9),
                              padding: const EdgeInsets.all(12),
                              constraints: BoxConstraints(
                                maxWidth: MediaQuery.of(context).size.width * 0.80,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: accent.withValues(alpha: isUser ? 0.14 : 0.12),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        isUser
                                            ? 'YOU'
                                            : m.isBanter
                                                ? '${m.role} • FRIEND CHAT'
                                                : m.role,
                                        style: TextStyle(
                                          color: accent,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                      if (m.actionBadge.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF34D399).withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            m.actionBadge,
                                            style: const TextStyle(
                                              color: Color(0xFF6EE7B7),
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    m.text,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),

              // Input + Live Controls Bar
              Container(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF060B1E),
                  border: Border(
                    top: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inputCtrl,
                            style: const TextStyle(fontSize: 14),
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendTypedMessage(),
                            decoration: InputDecoration(
                              hintText: lang == 'gu'
                                  ? '23 & 29 ને કંઈ પણ કહો...'
                                  : 'Talk to 23 & 29...',
                              filled: true,
                              fillColor: Colors.white.withValues(alpha: 0.06),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _thinking ? null : _sendTypedMessage,
                          icon: const Icon(Icons.send_rounded, size: 19),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF38BDF8),
                            foregroundColor: const Color(0xFF04060F),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        FilledButton.icon(
                          onPressed: _sessionActive
                              ? _stopThreeWaySession
                              : _startThreeWaySession,
                          style: FilledButton.styleFrom(
                            backgroundColor: _sessionActive
                                ? const Color(0xFFF43F5E)
                                : const Color(0xFF34D399),
                            foregroundColor: const Color(0xFF04060F),
                          ),
                          icon: Icon(
                            _sessionActive
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          label: Text(
                            _sessionActive ? 'End Live' : 'Start 3-Way Live',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _interruptAndListen,
                          icon: Icon(
                            _listening ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                          ),
                          label: Text(_speaking ? 'Interrupt' : 'Speak'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveDuoAvatar extends StatelessWidget {
  final String label;
  final String asset;
  final Color accent;
  final bool speaking;
  final bool listening;
  final Animation<double> pulse;

  const _LiveDuoAvatar({
    required this.label,
    required this.asset,
    required this.accent,
    required this.speaking,
    required this.listening,
    required this.pulse,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulse,
      builder: (_, child) {
        final scale = speaking
            ? (1.08 + pulse.value * 0.08)
            : listening
                ? (1.0 + pulse.value * 0.03)
                : 0.94;
        return Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: speaking || listening ? 1.0 : 0.72,
            child: Column(
              children: [
                Container(
                  width: 78,
                  height: 78,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: speaking ? 0.20 : 0.07),
                    border: Border.all(
                      color: accent.withValues(
                        alpha: speaking ? 0.95 : listening ? 0.55 : 0.28,
                      ),
                      width: speaking ? 2.6 : 1.2,
                    ),
                    boxShadow: speaking
                        ? [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.48),
                              blurRadius: 18 + pulse.value * 10,
                            ),
                          ]
                        : null,
                  ),
                  child: child,
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        );
      },
      child: Image.asset(asset, fit: BoxFit.contain),
    );
  }
}
