import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

class FirstLaunchSetupGate extends StatefulWidget {
  final Widget child;

  const FirstLaunchSetupGate({super.key, required this.child});

  @override
  State<FirstLaunchSetupGate> createState() => _FirstLaunchSetupGateState();
}

class _FirstLaunchSetupGateState extends State<FirstLaunchSetupGate>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _orbitCtrl;
  late final AnimationController _pulseCtrl;
  bool _checking = true;
  bool _showPermissions = false;
  bool _ready = false;
  double _progress = 0.05;
  String _status = 'Loading .. AI';
  Map<String, dynamic> _diag = {};
  bool _refreshingPerms = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _orbitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    unawaited(_runFirstLaunchCheck());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _showPermissions && !_ready) {
      unawaited(_refreshPermissions(autoEnter: true));
    }
  }

  bool _allGranted(Map<String, dynamic> d) {
    return d['overlayGranted'] == true &&
        d['micGranted'] == true &&
        d['notificationGranted'] == true &&
        d['batteryUnrestricted'] == true &&
        d['exactAlarmGranted'] == true &&
        d['accessibilityEnabled'] == true &&
        d['notificationAccessEnabled'] == true &&
        d['phoneCallGranted'] == true;
  }

  int _grantedCount(Map<String, dynamic> d) {
    int c = 0;
    if (d['overlayGranted'] == true) c++;
    if (d['micGranted'] == true) c++;
    if (d['notificationGranted'] == true) c++;
    if (d['batteryUnrestricted'] == true) c++;
    if (d['exactAlarmGranted'] == true) c++;
    if (d['accessibilityEnabled'] == true) c++;
    if (d['notificationAccessEnabled'] == true) c++;
    if (d['phoneCallGranted'] == true) c++;
    return c;
  }

  Future<void> _refreshPermissions({bool autoEnter = false}) async {
    if (_refreshingPerms || !mounted) return;
    _refreshingPerms = true;
    try {
      final provider = context.read<SpedoProvider>();
      final d = await provider.nativeBridge.getSystemDiagnostics();
      if (!mounted) return;
      final ok = _allGranted(d);
      setState(() {
        _diag = d;
        _refreshingPerms = false;
      });
      if (ok && autoEnter) {
        // Ensure compulsory overlay & living config start right away!
        await provider.syncOverlayOnResume();
        unawaited(
          provider.nativeBridge.setOverlayLivingConfig(
            livingEnabled: true,
            proactiveVoiceEnabled: true,
            language: provider.languageCode,
          ),
        );
        await Future.delayed(const Duration(milliseconds: 350));
        if (mounted) {
          setState(() => _ready = true);
        }
      }
    } catch (_) {
      if (mounted) setState(() => _refreshingPerms = false);
    }
  }

  Future<void> _runFirstLaunchCheck() async {
    final provider = context.read<SpedoProvider>();
    try {
      await provider.voiceService.initTts().timeout(const Duration(seconds: 3));
    } catch (_) {}

    final d = await provider.nativeBridge.getSystemDiagnostics();
    if (!mounted) return;
    setState(() {
      _diag = d;
      _progress = 1.0;
      _status = _allGranted(d)
          ? 'Spedo AI is Ready!'
          : 'Turn ON Required Permissions';
      _checking = false;
    });

    if (_allGranted(d)) {
      await provider.syncOverlayOnResume();
      await Future.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      setState(() => _ready = true);
    } else {
      setState(() => _showPermissions = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _orbitCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  Widget _buildPermissionRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool granted,
    required VoidCallback onAllow,
    required String lang,
  }) {
    const pink = Color(0xFFFF4DA6);
    const violet = Color(0xFF9656F6);
    const cyan = Color(0xFF00D4FF);
    final accent = granted ? const Color(0xFF34D399) : cyan;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xB3060914),
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
          color: accent.withValues(alpha: granted ? .31 : .17),
        ),
        boxShadow: [
          BoxShadow(
              color: accent.withValues(alpha: granted ? .08 : .035),
              blurRadius: 16),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(color: accent.withValues(alpha: .1), blurRadius: 12),
              ],
            ),
            child: Icon(
              granted ? Icons.check_rounded : icon,
              color: accent,
              size: 20,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .58),
                    fontSize: 10.5,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: granted
                ? Container(
                    key: const ValueKey('permission-on'),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF34D399), cyan],
                      ),
                      boxShadow: [
                        BoxShadow(
                            color:
                                const Color(0xFF34D399).withValues(alpha: .18),
                            blurRadius: 12),
                      ],
                    ),
                    child: const Text(
                      '✓ ON',
                      style: TextStyle(
                        color: Color(0xFF03120E),
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: .4,
                      ),
                    ),
                  )
                : Container(
                    key: const ValueKey('permission-allow'),
                    padding: const EdgeInsets.all(1.2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      gradient:
                          const LinearGradient(colors: [pink, violet, cyan]),
                    ),
                    child: Material(
                      color: const Color(0xFF080B15),
                      borderRadius: BorderRadius.circular(29),
                      child: InkWell(
                        onTap: onAllow,
                        borderRadius: BorderRadius.circular(29),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 7),
                          child: Text(
                            lang == 'gu'
                                ? 'ચાલુ કરો'
                                : lang == 'hi'
                                    ? 'चालू करें'
                                    : 'Allow',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _permissionGradientText(String text, {double size = 27}) {
    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        colors: [Color(0xFFFF4DA6), Color(0xFF9656F6), Color(0xFF00D4FF)],
      ).createShader(bounds),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: size,
          height: 1.15,
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black, blurRadius: 18)],
        ),
      ),
    );
  }

  Widget _permissionLanguageChoice(
    SpedoProvider provider,
    String lang,
    String code,
    String label,
  ) {
    final selected = lang == code || (code == 'en' && lang == 'hi');
    return GestureDetector(
      onTap: () => provider.setLanguage(code),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: selected
              ? Colors.white.withValues(alpha: .12)
              : Colors.transparent,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white54,
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildPermissionSetup(SpedoProvider provider, String lang) {
    const cyan = Color(0xFF00D4FF);
    const pink = Color(0xFFFF4DA6);
    final grantedCount = _grantedCount(_diag);
    final remaining = 8 - grantedCount;
    final allOk = _allGranted(_diag);
    final gu = lang == 'gu';
    final hi = lang == 'hi';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(19, 12, 19, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          ShaderMask(
                            shaderCallback: (bounds) => const LinearGradient(
                              colors: [pink, Color(0xFF9656F6), cyan],
                            ).createShader(bounds),
                            child: const Text(
                              'SPEDO AI',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 3.1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: .07),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: cyan.withValues(alpha: .22)),
                            ),
                            child: Text(
                              '$grantedCount / 8 ON',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                letterSpacing: .5,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.all(2.5),
                            decoration: BoxDecoration(
                              color: const Color(0xB3060914),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: .12)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _permissionLanguageChoice(
                                    provider, lang, 'en', 'EN'),
                                _permissionLanguageChoice(
                                    provider, lang, 'gu', 'ગુજ'),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 13),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          height: 3,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Color(0x22FFFFFF)),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: grantedCount / 8,
                                  child: const DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(colors: [
                                        pink,
                                        Color(0xFF9656F6),
                                        cyan
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                    children: [
                      const SizedBox(height: 8),
                      Text(
                        gu
                            ? 'Spedo AI માટે'
                            : hi
                                ? 'Spedo AI के लिए'
                                : 'Unlock',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                          shadows: [
                            Shadow(color: Colors.black, blurRadius: 16)
                          ],
                        ),
                      ),
                      _permissionGradientText(
                        gu
                            ? 'જરૂરી પરમિશન'
                            : hi
                                ? 'ज़रूरी अनुमतियाँ'
                                : 'Spedo AI Powers',
                        size: 27,
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          gu
                              ? '23 અને 29 બરાબર કામ કરી શકે તે માટે નીચેની પરમિશન ચાલુ કરો'
                              : hi
                                  ? '23 और 29 को ठीक से चलाने के लिए नीचे दी गई अनुमतियाँ चालू करें'
                                  : 'Turn on these permissions so 23 & 29 work smoothly everywhere',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .66),
                            fontSize: 11.5,
                            height: 1.4,
                            shadows: const [
                              Shadow(color: Colors.black, blurRadius: 12)
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      _buildPermissionRow(
                        icon: Icons.layers_rounded,
                        title: gu
                            ? 'Floating Companion Overlay'
                            : 'Floating Companion Overlay',
                        subtitle: gu
                            ? 'સ્ક્રીન પર 23/29 બતાવવા.'
                            : 'Display floating 23/29 over other apps.',
                        granted: _diag['overlayGranted'] == true,
                        lang: lang,
                        onAllow: () async =>
                            provider.nativeBridge.requestOverlayPermission(),
                      ),
                      _buildPermissionRow(
                        icon: Icons.mic_rounded,
                        title: gu ? 'Microphone' : 'Microphone',
                        subtitle: gu
                            ? 'વૉઇસ વાતચીત અને Live Mode માટે.'
                            : 'For live voice chat and wake word.',
                        granted: _diag['micGranted'] == true,
                        lang: lang,
                        onAllow: () async {
                          await provider.voiceService.ensureMicPermission();
                          await _refreshPermissions();
                        },
                      ),
                      _buildPermissionRow(
                        icon: Icons.notifications_active_rounded,
                        title: gu ? 'Notifications' : 'Notifications',
                        subtitle: gu
                            ? 'રિમાઇન્ડર અને બૅકગ્રાઉન્ડ સેવા માટે.'
                            : 'For reminders and background service.',
                        granted: _diag['notificationGranted'] == true,
                        lang: lang,
                        onAllow: () async {
                          await provider.nativeBridge
                              .requestNotificationPermission();
                          await Future.delayed(
                              const Duration(milliseconds: 500));
                          await _refreshPermissions();
                        },
                      ),
                      _buildPermissionRow(
                        icon: Icons.battery_charging_full_rounded,
                        title: gu
                            ? 'Unrestricted Battery'
                            : 'Unrestricted Battery',
                        subtitle: gu
                            ? 'Android Spedo ને બૅકગ્રાઉન્ડમાં બંધ ન કરે તે માટે.'
                            : 'Keep Spedo active without battery kill.',
                        granted: _diag['batteryUnrestricted'] == true,
                        lang: lang,
                        onAllow: () async {
                          await provider.nativeBridge
                              .requestBatteryUnrestricted();
                          await Future.delayed(
                              const Duration(milliseconds: 500));
                          await _refreshPermissions();
                        },
                      ),
                      _buildPermissionRow(
                        icon: Icons.alarm_rounded,
                        title: gu ? 'Exact Alarms' : 'Exact Alarms',
                        subtitle: gu
                            ? 'ચોક્કસ સમયે અલાર્મ અને રિમાઇન્ડર માટે.'
                            : 'For on-time alarms and reminders.',
                        granted: _diag['exactAlarmGranted'] == true,
                        lang: lang,
                        onAllow: () async =>
                            provider.nativeBridge.requestExactAlarmPermission(),
                      ),
                      _buildPermissionRow(
                        icon: Icons.accessibility_new_rounded,
                        title: gu
                            ? 'Accessibility Service'
                            : 'Accessibility Service',
                        subtitle: gu
                            ? 'Back, Home અને Scroll જેવા ફોન કંટ્રોલ માટે.'
                            : 'For Back, Home, and Scroll voice controls.',
                        granted: _diag['accessibilityEnabled'] == true,
                        lang: lang,
                        onAllow: () async =>
                            provider.nativeBridge.openAccessibilitySettings(),
                      ),
                      _buildPermissionRow(
                        icon: Icons.mark_chat_read_rounded,
                        title:
                            gu ? 'Notification Reader' : 'Notification Reader',
                        subtitle: gu
                            ? 'મેસેજ વાંચવા અને વૉઇસથી જવાબ આપવા.'
                            : 'Read incoming messages and reply by voice.',
                        granted: _diag['notificationAccessEnabled'] == true,
                        lang: lang,
                        onAllow: () async => provider.nativeBridge
                            .openNotificationAccessSettings(),
                      ),
                      _buildPermissionRow(
                        icon: Icons.call_rounded,
                        title: gu ? 'Phone Calls' : 'Phone Calls',
                        subtitle: gu
                            ? 'વૉઇસથી કૉલ કરવા અને ઉપાડવા.'
                            : 'Place and answer phone calls by voice.',
                        granted: _diag['phoneCallGranted'] == true,
                        lang: lang,
                        onAllow: () async {
                          await provider.nativeBridge
                              .requestPhoneCallPermissions();
                          await Future.delayed(
                              const Duration(milliseconds: 600));
                          await _refreshPermissions();
                        },
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                    child: SizedBox(
                      width: double.infinity,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        padding: const EdgeInsets.all(1.5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(25),
                          gradient: allOk
                              ? const LinearGradient(
                                  colors: [pink, Color(0xFF9656F6), cyan])
                              : null,
                          color: allOk
                              ? null
                              : Colors.white.withValues(alpha: .08),
                          boxShadow: allOk
                              ? [
                                  BoxShadow(
                                      color: pink.withValues(alpha: .2),
                                      blurRadius: 22),
                                  BoxShadow(
                                      color: cyan.withValues(alpha: .16),
                                      blurRadius: 22),
                                ]
                              : null,
                        ),
                        child: Material(
                          color: const Color(0xE0060914),
                          borderRadius: BorderRadius.circular(23.5),
                          child: InkWell(
                            onTap: allOk
                                ? () async {
                                    await provider.syncOverlayOnResume();
                                    if (mounted) setState(() => _ready = true);
                                  }
                                : null,
                            borderRadius: BorderRadius.circular(23.5),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              child: Text(
                                allOk
                                    ? (gu
                                        ? '✨ આગળ વધો →'
                                        : hi
                                            ? '✨ आगे बढ़ें →'
                                            : '✨ Continue →')
                                    : (gu
                                        ? '$remaining પરમિશન બાકી છે'
                                        : hi
                                            ? '$remaining अनुमतियाँ बाकी हैं'
                                            : '$remaining permissions remaining'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: allOk ? Colors.white : Colors.white60,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;
    if (_checking) {
      return const Scaffold(
        backgroundColor: Color(0xFF04060F),
        body: SizedBox.shrink(),
      );
    }

    final provider = context.watch<SpedoProvider>();
    final lang = provider.languageCode;
    final pct = (_progress * 100).round();
    final grantedTotal = _grantedCount(_diag);
    final allOk = _allGranted(_diag);
    if (_showPermissions) return _buildPermissionSetup(provider, lang);
    final overlayOk = _diag['overlayGranted'] == true;
    final micOk = _diag['micGranted'] == true;
    final notifOk = _diag['notificationGranted'] == true;
    final batteryOk = _diag['batteryUnrestricted'] == true;
    final exactAlarmOk = _diag['exactAlarmGranted'] == true;
    final accessOk = _diag['accessibilityEnabled'] == true;
    final notifAccessOk = _diag['notificationAccessEnabled'] == true;
    final phoneCallOk = _diag['phoneCallGranted'] == true;

    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.35),
            radius: 1.25,
            colors: [
              Color(0xFF0F1E3D),
              Color(0xFF070C1D),
              Color(0xFF04060F),
            ],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!_showPermissions) const SizedBox(height: 52),
                SizedBox(
                  width: _showPermissions ? 128 : 204,
                  height: _showPermissions ? 128 : 204,
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_orbitCtrl, _pulseCtrl]),
                    builder: (_, __) {
                      final angle = _orbitCtrl.value * 2 * math.pi;
                      final pulse = _pulseCtrl.value;
                      final scale = 1.0 + (pulse * 0.045);
                      final coreSize = _showPermissions ? 70.0 : 112.0;
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: Size(
                              _showPermissions ? 128 : 204,
                              _showPermissions ? 128 : 204,
                            ),
                            painter: _ReactorRingsPainter(
                              angle: angle,
                              pulse: pulse,
                              compact: _showPermissions,
                            ),
                          ),
                          Transform.scale(
                            scale: scale,
                            child: Container(
                              width: coreSize,
                              height: coreSize,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF070C1D),
                                border: Border.all(
                                  color: const Color(0xFF38BDF8)
                                      .withValues(alpha: 0.55),
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF38BDF8)
                                        .withValues(alpha: 0.30 + pulse * 0.25),
                                    blurRadius: 24,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              padding: const EdgeInsets.all(4),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/icon/app_icon.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Center(
                                    child: Icon(
                                      Icons.auto_awesome_rounded,
                                      color: Color(0xFF38BDF8),
                                      size: 36,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [
                      Color(0xFFE0F2FE),
                      Color(0xFF38BDF8),
                      Color(0xFFC084FC),
                      Color(0xFFF472B6),
                    ],
                  ).createShader(bounds),
                  child: Text(
                    'SPEDO AI',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: _showPermissions ? 20 : 24,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 4.0,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _showPermissions
                      ? (lang == 'gu'
                          ? 'એપ ખોલવા માટે બધી પરમિશન ચાલુ કરો ($grantedTotal / 8)'
                          : lang == 'hi'
                              ? 'ऐप खोलने के लिए सभी अनुमति चालू करें ($grantedTotal / 8)'
                              : 'Enable all required permissions to launch ($grantedTotal / 8)')
                      : 'One-time Setup | Optimizing Core',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.66),
                    fontSize: 12.2,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: const Color(0xFF38BDF8).withValues(alpha: 0.24),
                    ),
                  ),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 8,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF38BDF8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              _showPermissions
                                  ? (allOk
                                      ? 'All Systems Active!'
                                      : 'Core Ready • Permissions Pending')
                                  : _status,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF7DD3FC),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '$pct%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_showPermissions) ...[
                  const SizedBox(height: 14),
                  _buildPermissionRow(
                    icon: Icons.layers_rounded,
                    title: 'Floating Companion Overlay (23 & 29)',
                    subtitle: lang == 'gu'
                        ? 'સ્ક્રીન પર 23/29 અને બોલતા reactions માટે'
                        : 'Display 23 & 29 with living voice reactions',
                    granted: overlayOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge.requestOverlayPermission();
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.mic_rounded,
                    title: 'Microphone (Voice & Live Mode)',
                    subtitle: lang == 'gu'
                        ? 'વાત કરવા અને Live Mode માટે'
                        : 'Speak with 23 & 29 and hands-free commands',
                    granted: micOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.voiceService.ensureMicPermission();
                      await _refreshPermissions(autoEnter: true);
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.notifications_active_rounded,
                    title: 'Notifications (Reminders & Active)',
                    subtitle: lang == 'gu'
                        ? 'રિમાઇન્ડર અને બેકગ્રાઉન્ડ સર્વિસ માટે'
                        : 'Keep reminders and living service active',
                    granted: notifOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge
                          .requestNotificationPermission();
                      await Future.delayed(const Duration(milliseconds: 500));
                      await _refreshPermissions(autoEnter: true);
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.battery_charging_full_rounded,
                    title: 'Unrestricted Battery (Never Sleep)',
                    subtitle: lang == 'gu'
                        ? 'ચાર્જિંગ અને અનલોક વખતે હંમેશા બોલે તે માટે'
                        : 'Ensures charging & unlock voice never stops',
                    granted: batteryOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge.requestBatteryUnrestricted();
                      await Future.delayed(const Duration(milliseconds: 500));
                      await _refreshPermissions(autoEnter: true);
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.alarm_rounded,
                    title: 'Exact Alarms (Reminders)',
                    subtitle: lang == 'gu'
                        ? 'સમયસર અલાર્મ અને રિમાઇન્ડર માટે'
                        : 'Accurate time-based reminders',
                    granted: exactAlarmOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge.requestExactAlarmPermission();
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.accessibility_new_rounded,
                    title: 'Accessibility Service (Screen Control)',
                    subtitle: lang == 'gu'
                        ? 'Back/Home/Scroll — Android 13+: App Info → ⋮ → Allow restricted'
                        : 'Back/Home/Scroll • Android 13+: Allow restricted settings',
                    granted: accessOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge.openAccessibilitySettings();
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.mark_chat_read_rounded,
                    title: 'Notification Reader (Voice Reply)',
                    subtitle: lang == 'gu'
                        ? 'મેસેજ વાંચવા અને વોઇસ રિપ્લાય માટે'
                        : 'Read messages & reply by voice (OTP/bank blocked)',
                    granted: notifAccessOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge
                          .openNotificationAccessSettings();
                    },
                  ),
                  _buildPermissionRow(
                    icon: Icons.call_rounded,
                    title: 'Phone Calls (Make & Answer)',
                    subtitle: lang == 'gu'
                        ? 'વોઇસથી કૉલ કરવા અને ઉપાડવા માટે'
                        : 'Dial and answer calls by voice',
                    granted: phoneCallOk,
                    lang: lang,
                    onAllow: () async {
                      await provider.nativeBridge.requestPhoneCallPermissions();
                      await Future.delayed(const Duration(milliseconds: 600));
                      await _refreshPermissions(autoEnter: true);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _refreshPermissions(autoEnter: true),
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const Text('Recheck'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF7DD3FC),
                          side: BorderSide(
                            color:
                                const Color(0xFF38BDF8).withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: allOk
                              ? () async {
                                  await provider.syncOverlayOnResume();
                                  if (mounted) setState(() => _ready = true);
                                }
                              : null,
                          icon: Icon(
                            allOk
                                ? Icons.rocket_launch_rounded
                                : Icons.lock_rounded,
                            size: 18,
                          ),
                          label: Text(
                            allOk
                                ? (lang == 'gu'
                                    ? 'Spedo AI ખોલો'
                                    : 'Enter Spedo AI')
                                : '$grantedTotal / 8 Required',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF34D399),
                            foregroundColor: const Color(0xFF04060F),
                            disabledBackgroundColor:
                                Colors.white.withValues(alpha: 0.12),
                            disabledForegroundColor: Colors.white54,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    lang == 'gu'
                        ? 'Emotion Engine, ચાર્જિંગ & અનલોક બોલતા Reactions હંમેશા ON રહેશે.'
                        : 'Emotion Engine, Charging & Unlock Voice Reactions stay always ON.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.48),
                      fontSize: 10.5,
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 24),
                  Text(
                    'Please wait a few seconds - this only runs once after install.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.42),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReactorRingsPainter extends CustomPainter {
  final double angle;
  final double pulse;
  final bool compact;

  _ReactorRingsPainter({
    required this.angle,
    required this.pulse,
    this.compact = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final scale = compact ? 0.63 : 1.0;

    // 1. Expanding Sonar Pulse Wave
    final waveRadius = (66 + (pulse * 32)) * scale;
    final wavePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF38BDF8).withValues(alpha: (1.0 - pulse) * 0.45);
    canvas.drawCircle(center, waveRadius, wavePaint);

    // 2. Outer Dashed Radar Ring (Clockwise)
    final outerR = 92.0 * scale;
    final dashPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.35);
    const int dashes = 28;
    const double step = (2 * math.pi) / dashes;
    for (int i = 0; i < dashes; i++) {
      final start = angle + i * step;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: outerR),
        start,
        step * 0.48,
        false,
        dashPaint,
      );
    }

    // Orbiting Neon Cyan & Magenta Nodes on Outer Ring
    final node1 = Offset(
      center.dx + outerR * math.cos(angle),
      center.dy + outerR * math.sin(angle),
    );
    final node2 = Offset(
      center.dx + outerR * math.cos(angle + math.pi),
      center.dy + outerR * math.sin(angle + math.pi),
    );
    canvas.drawCircle(
        node1, compact ? 3.2 : 4.5, Paint()..color = const Color(0xFF38BDF8));
    canvas.drawCircle(
        node2, compact ? 2.8 : 4.0, Paint()..color = const Color(0xFFEC4899));

    // 3. Middle Aurora Energy Arc (Counter-Clockwise, 2.5x speed)
    final midR = 76.0 * scale;
    final midRect = Rect.fromCircle(center: center, radius: midR);
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2.4 : 3.2
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: 2 * math.pi,
        colors: const [
          Color(0xFF38BDF8),
          Color(0xFFA855F7),
          Color(0xFFEC4899),
          Color(0xFF10B981),
          Color(0xFF38BDF8),
        ],
        transform: GradientRotation(-angle * 2.5),
      ).createShader(midRect);
    canvas.drawArc(midRect, -angle * 2.5, math.pi * 1.35, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _ReactorRingsPainter oldDelegate) {
    return oldDelegate.angle != angle ||
        oldDelegate.pulse != pulse ||
        oldDelegate.compact != compact;
  }
}
