import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/screens/legal_policy_screen.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  static const _pink = Color(0xFFFF4DA6);
  static const _violet = Color(0xFF9656F6);
  static const _cyan = Color(0xFF00D4FF);

  static const _consentAcceptedKey = 'legal_consent_accepted_v3';
  static const _consentTimestampKey = 'legal_consent_accepted_at_v3';

  bool _loading = false;
  bool _consentAccepted = false;
  late final AnimationController _ambientController;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..repeat();
    _loadConsent();
  }

  @override
  void dispose() {
    _ambientController.dispose();
    super.dispose();
  }

  Future<void> _loadConsent() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(
        () => _consentAccepted = prefs.getBool(_consentAcceptedKey) ?? false);
  }

  Future<void> _setConsent(bool accepted) async {
    setState(() => _consentAccepted = accepted);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_consentAcceptedKey, accepted);
    if (accepted) {
      await prefs.setString(
        _consentTimestampKey,
        DateTime.now().toUtc().toIso8601String(),
      );
    } else {
      await prefs.remove(_consentTimestampKey);
    }
  }

  void _openLegalPolicy(LegalPolicyTab tab) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LegalPolicyScreen(initialTab: tab),
      ),
    );
  }

  Future<void> _handleGoogleSignIn(SpedoProvider provider) async {
    if (_loading) return;
    if (!_consentAccepted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: _pink.withValues(alpha: 0.4)),
          ),
          content: const Text(
            'Please accept the Terms & Conditions and Privacy Policy to continue.',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
      return;
    }
    setState(() => _loading = true);
    final launched = await provider.signInWithGoogle();
    if (!mounted) return;
    setState(() => _loading = false);
    if (!launched) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: _cyan.withValues(alpha: 0.35)),
          ),
          content: const Text(
            'Unable to start Google Sign-In. Please verify Supabase Google OAuth settings.',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final isGujarati = provider.languageCode == 'gu';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(25, 17, 25, 22),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildTopBar(provider, isGujarati),
                        const SizedBox(height: 42),
                        _buildHero(isGujarati),
                        const SizedBox(height: 42),
                        _buildActionArea(provider, isGujarati),
                      ],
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

  Widget _buildTopBar(SpedoProvider provider, bool isGujarati) {
    return Row(
      children: [
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            colors: [_pink, _violet, _cyan],
          ).createShader(bounds),
          child: const Text(
            'SPEDO AI',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: 4.2,
            ),
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xB3060914),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _languageChoice(provider, isGujarati, 'en', 'EN'),
              _languageChoice(provider, isGujarati, 'gu', 'ગુજ'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _languageChoice(
    SpedoProvider provider,
    bool isGujarati,
    String language,
    String label,
  ) {
    final selected = provider.languageCode == language ||
        (language == 'en' && !isGujarati && provider.languageCode != 'gu');
    return GestureDetector(
      onTap: () => provider.setLanguage(language),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: selected
              ? Colors.white.withValues(alpha: .11)
              : Colors.transparent,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white54,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: .35,
          ),
        ),
      ),
    );
  }

  Widget _buildHero(bool isGujarati) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xB3060914),
            borderRadius: BorderRadius.circular(40),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
            boxShadow: [
              BoxShadow(color: _pink.withValues(alpha: .08), blurRadius: 18),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _glowDot(_pink),
              const SizedBox(width: 9),
              Text(
                '23 & 29 LIVE PARTNER',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .86),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.3,
                ),
              ),
              const SizedBox(width: 9),
              _glowDot(_cyan),
            ],
          ),
        ),
        const SizedBox(height: 30),
        if (isGujarati) ...[
          const Text(
            'તમારા પર્સનલ AI',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 32,
              height: 1.2,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Colors.black, blurRadius: 18)],
            ),
          ),
          const SizedBox(height: 2),
          _gradientHeadline('પાર્ટનરને મળો'),
        ] else ...[
          const Text(
            'Meet Your Personal',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 32,
              height: 1.2,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Colors.black, blurRadius: 18)],
            ),
          ),
          const SizedBox(height: 2),
          _gradientHeadline('AI Partner'),
        ],
        const SizedBox(height: 17),
        Text(
          isGujarati
              ? 'એક ટેપમાં Google Sign-In કરો અને 23 તથા 29 સાથે સ્માર્ટ લાઇવ વૉઇસ ચેટ શરૂ કરો.'
              : 'Sign in with Google in one tap and start smart live voice chat with 23 & 29.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: .70),
            fontSize: 14,
            height: 1.55,
            letterSpacing: .1,
            shadows: const [Shadow(color: Colors.black, blurRadius: 12)],
          ),
        ),
      ],
    );
  }

  Widget _gradientHeadline(String text) {
    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        colors: [_pink, _violet, _cyan],
      ).createShader(bounds),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 32,
          height: 1.2,
          fontWeight: FontWeight.w800,
          shadows: [Shadow(color: Colors.black, blurRadius: 18)],
        ),
      ),
    );
  }

  Widget _glowDot(Color color) => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: .9), blurRadius: 9)
          ],
        ),
      );

  Widget _buildConsentControl() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
      decoration: BoxDecoration(
        color: const Color(0xB3060914),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (_consentAccepted ? _cyan : _pink).withValues(alpha: .36),
        ),
        boxShadow: [
          BoxShadow(
            color: (_consentAccepted ? _cyan : _pink).withValues(alpha: .08),
            blurRadius: 18,
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Checkbox(
            value: _consentAccepted,
            activeColor: _cyan,
            checkColor: Colors.black,
            side: BorderSide(color: _cyan.withValues(alpha: .8), width: 1.4),
            onChanged: (value) => _setConsent(value ?? false),
          ),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  "I agree to Spedo AI's ",
                  style: TextStyle(
                      color: Color(0xFFD9DEEA), fontSize: 12, height: 1.5),
                ),
                _legalLink('Terms & Conditions', LegalPolicyTab.terms),
                const Text(' and ',
                    style: TextStyle(color: Color(0xFFD9DEEA), fontSize: 12)),
                _legalLink('Privacy Policy', LegalPolicyTab.privacy),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legalLink(String label, LegalPolicyTab tab) => InkWell(
        onTap: () => _openLegalPolicy(tab),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(
            label,
            style: const TextStyle(
              color: _cyan,
              fontSize: 12,
              height: 1.5,
              decoration: TextDecoration.underline,
              decorationColor: _cyan,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );

  Widget _buildActionArea(SpedoProvider provider, bool isGujarati) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildConsentControl(),
        const SizedBox(height: 14),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          opacity: 1,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(colors: [_pink, _violet, _cyan]),
              boxShadow: [
                BoxShadow(color: _pink.withValues(alpha: .17), blurRadius: 25),
                BoxShadow(color: _cyan.withValues(alpha: .15), blurRadius: 27),
              ],
            ),
            child: Material(
              color: const Color(0xDB060914),
              borderRadius: BorderRadius.circular(22.5),
              child: InkWell(
                onTap: _loading ? null : () => _handleGoogleSignIn(provider),
                borderRadius: BorderRadius.circular(22.5),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  constraints: const BoxConstraints(minHeight: 66),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    child: _loading
                        ? Row(
                            key: const ValueKey('loading'),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ShaderMask(
                                shaderCallback: (bounds) => const SweepGradient(
                                  colors: [_pink, _violet, _cyan, _pink],
                                ).createShader(bounds),
                                child: const SizedBox(
                                  width: 23,
                                  height: 23,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.6,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  isGujarati
                                      ? 'Google એકાઉન્ટ સાથે કનેક્ટ થઈ રહ્યું છે...'
                                      : 'Connecting with Google account...',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Row(
                            key: const ValueKey('google'),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const CustomPaint(
                                size: Size(23, 23),
                                painter: _GoogleGLogoPainter(),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  isGujarati
                                      ? 'Google થી લોગિન કરો'
                                      : 'Continue with Google',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: .2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 15),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.shield_outlined,
                size: 15,
                color: _cyan.withValues(alpha: .82),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  isGujarati
                      ? 'સુરક્ષિત Google Sign-In • તમારી પ્રાઇવસી 100% સુરક્ષિત'
                      : 'Secure Google Sign-In • Your privacy stays protected',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .56),
                    fontSize: 10.5,
                    height: 1.35,
                    letterSpacing: .1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GoogleGLogoPainter extends CustomPainter {
  const _GoogleGLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final center = Offset(r, r);
    final stroke = size.width * 0.19;
    final rect = Rect.fromCircle(center: center, radius: r - stroke / 2);

    Paint arcPaint(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;

    canvas.drawArc(rect, -math.pi * 0.78, math.pi * 0.56, false,
        arcPaint(const Color(0xFFEA4335)));
    canvas.drawArc(rect, math.pi * 0.78, math.pi * 0.44, false,
        arcPaint(const Color(0xFFFBBC05)));
    canvas.drawArc(rect, math.pi * 0.22, math.pi * 0.56, false,
        arcPaint(const Color(0xFF34A853)));
    canvas.drawArc(rect, -math.pi * 0.04, math.pi * 0.28, false,
        arcPaint(const Color(0xFF4285F4)));

    final barPaint = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.fill;
    canvas.drawRect(
      Rect.fromLTWH(
        center.dx - stroke * 0.05,
        center.dy - stroke * 0.48,
        r - stroke * 0.05,
        stroke * 0.96,
      ),
      barPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
