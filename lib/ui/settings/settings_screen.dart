import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/config/app_config.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/screens/legal_policy_screen.dart';
import 'package:spedo_ai/ui/feedback/spedo_feedback_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _micGranted = false;

  @override
  void initState() {
    super.initState();
    _loadMicStatus();
  }

  Future<void> _loadMicStatus() async {
    try {
      final data = await context
          .read<SpedoProvider>()
          .nativeBridge
          .getSystemDiagnostics();
      if (!mounted) return;
      setState(() => _micGranted = data['micGranted'] == true);
    } catch (_) {}
  }

  Future<void> _confirmClearChatHistory(bool isGujarati) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        title: Text(
          isGujarati ? 'ચેટ હિસ્ટરી સાફ કરવી છે?' : 'Clear chat history?',
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          isGujarati
              ? 'આ ડિવાઇસ પરથી ચેટ અને તેની ઈમેજો દૂર થશે. Spedo Controlમાં history સાચવેલી રહેશે.'
              : 'This removes saved chats and their images from this device. History remains saved in Spedo Control.',
          style: const TextStyle(color: Color(0xFFCBD5E1)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(isGujarati ? 'રદ કરો' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFF4DA6),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(isGujarati ? 'સાફ કરો' : 'Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<SpedoProvider>().clearLocalChatHistory();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isGujarati
            ? 'આ ડિવાઇસની ચેટ હિસ્ટરી સાફ થઈ.'
            : 'Chat history cleared from this device.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final lang = provider.languageCode;
    final micOn = provider.wakeWordEnabled && _micGranted;
    final isGujarati = lang == 'gu';
    final isHindi = lang == 'hi';

    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          AppStrings.t(lang, 'settings'),
          style:
              const TextStyle(fontWeight: FontWeight.w800, letterSpacing: .2),
        ),
      ),
      body: Stack(
        children: [
          const Positioned(
            top: -130,
            left: -110,
            child: _SettingsGlow(color: Color(0x44F472B6), size: 290),
          ),
          const Positioned(
            top: 250,
            right: -150,
            child: _SettingsGlow(color: Color(0x3338BDF8), size: 330),
          ),
          const Positioned(
            bottom: -170,
            left: -150,
            child: _SettingsGlow(color: Color(0x229C5CFF), size: 340),
          ),
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 30),
            children: [
              _SettingsHero(
                title: isGujarati
                    ? 'તમારી પસંદ પ્રમાણે ગોઠવો'
                    : isHindi
                        ? 'अपनी पसंद के अनुसार सेट करें'
                        : 'Make Spedo feel like yours',
                subtitle: isGujarati
                    ? 'ભાષા, વૉઇસ અને એપની પસંદગીઓ અહીંથી બદલો.'
                    : isHindi
                        ? 'भाषा, वॉइस और ऐप की पसंद यहाँ बदलें।'
                        : 'Tune language, voice, and app preferences here.',
              ),
              const SizedBox(height: 14),
              _GlassPanel(
                accent: const Color(0xFFFF4DA6),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const _AccentIcon(
                    icon: Icons.auto_awesome_rounded,
                    accent: Color(0xFFFF4DA6),
                  ),
                  title: const Text(
                    'Send Feedback',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Share an idea or tell us what to improve',
                    style: TextStyle(color: Color(0xFFB9C2D6), fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFFFF4DA6)),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const SpedoFeedbackScreen(),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              _SectionHeading(
                title: isGujarati
                    ? 'તમારો અનુભવ'
                    : isHindi
                        ? 'आपका अनुभव'
                        : 'YOUR EXPERIENCE',
                subtitle: isGujarati
                    ? 'ભાષા અને વૉઇસ નિયંત્રણ'
                    : isHindi
                        ? 'भाषा और वॉइस नियंत्रण'
                        : 'Language and voice controls',
                color: const Color(0xFF38BDF8),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFF38BDF8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PanelHeading(
                      icon: Icons.translate_rounded,
                      title: AppStrings.t(lang, 'language'),
                      subtitle: isGujarati
                          ? 'Spedo AI કઈ ભાષામાં વાત કરે તે પસંદ કરો'
                          : isHindi
                              ? 'Spedo AI की बातचीत की भाषा चुनें'
                              : 'Choose the language Spedo AI speaks',
                      accent: const Color(0xFF38BDF8),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'gu', label: Text('ગુજરાતી')),
                          ButtonSegment(value: 'hi', label: Text('हिन्दी')),
                          ButtonSegment(value: 'en', label: Text('English')),
                        ],
                        selected: {lang},
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.selected)
                                ? Colors.white
                                : const Color(0xFFB6C2D9),
                          ),
                          backgroundColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.selected)
                                ? const Color(0xFF38508A)
                                : const Color(0xFF090E1B),
                          ),
                          side: WidgetStateProperty.all(
                            BorderSide(
                              color:
                                  const Color(0xFF7DD3FC).withValues(alpha: .2),
                            ),
                          ),
                        ),
                        onSelectionChanged: (selection) {
                          final selectedLanguage = selection.first;
                          provider.setLanguage(selectedLanguage);
                          provider.nativeBridge.setOverlayLivingConfig(
                            livingEnabled: true,
                            proactiveVoiceEnabled: true,
                            language: selectedLanguage,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _GlassPanel(
                accent:
                    micOn ? const Color(0xFF34D399) : const Color(0xFFF472B6),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: _AccentIcon(
                    icon: micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
                    accent: micOn
                        ? const Color(0xFF34D399)
                        : const Color(0xFFF472B6),
                  ),
                  title: Text(
                    isGujarati
                        ? 'માઇક અને વેક વૉઇસ'
                        : isHindi
                            ? 'माइक और वेक वॉइस'
                            : 'Microphone and wake voice',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _micGranted
                          ? (micOn
                              ? (isGujarati
                                  ? 'ચાલુ — 23 / 29 માટે સાંભળે છે'
                                  : isHindi
                                      ? 'चालू — 23 / 29 के लिए सुन रहा है'
                                      : 'Active — listening for 23 / 29')
                              : (isGujarati
                                  ? 'બંધ — જરૂર હોય ત્યારે ચાલુ કરો'
                                  : isHindi
                                      ? 'बंद — ज़रूरत पर चालू करें'
                                      : 'Paused — toggle on whenever you need it'))
                          : (isGujarati
                              ? 'માઇક પરમિશન બાકી છે — ચાલુ કરવા ટેપ કરો'
                              : isHindi
                                  ? 'माइक अनुमति बाकी है — चालू करने के लिए टैप करें'
                                  : 'Microphone permission needed — tap to enable'),
                      style: const TextStyle(
                        color: Color(0xFF9BAAC2),
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                  activeColor: const Color(0xFF34D399),
                  value: micOn,
                  onChanged: (value) async {
                    if (value) {
                      await provider.toggleWakeWord(true);
                    } else {
                      await provider.toggleWakeWord(false);
                    }
                    await _loadMicStatus();
                  },
                ),
              ),
              const SizedBox(height: 24),
              _SectionHeading(
                title: isGujarati
                    ? 'સ્માર્ટ સુવિધાઓ'
                    : isHindi
                        ? 'स्मार्ट सुविधाएँ'
                        : 'SMART FEATURES',
                subtitle: isGujarati
                    ? 'વૉઇસથી કરી શકાય તેવા કામ'
                    : isHindi
                        ? 'वॉइस से किए जा सकने वाले काम'
                        : 'Things you can do by voice',
                color: const Color(0xFF34D399),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFF34D399),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PanelHeading(
                      icon: Icons.auto_awesome_rounded,
                      title: isGujarati
                          ? 'Spedo Smart Routines'
                          : isHindi
                              ? 'Spedo Smart Routines'
                              : 'Spedo Smart Routines',
                      subtitle: isGujarati
                          ? 'કુદરતી રીતે બોલીને મોડ અને કામ ચલાવો'
                          : isHindi
                              ? 'बोलकर मोड और काम शुरू करें'
                              : 'Use natural voice commands for modes and actions',
                      accent: const Color(0xFF34D399),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      isGujarati
                          ? '• “નાઇટ મોડ” / “હું સૂવા જાઉં છું”\n'
                              '• “સ્ટડી મોડ” / “ફોકસ મોડ” (45 મિનિટ)\n'
                              '• “મોર્નિંગ મોડ” / “સવારનું રૂટીન”\n'
                              '• “બહાર જાઉં છું” (Away + Smart Devices OFF)\n'
                              '• “બેટરી બચાવો” (Power Saver)\n'
                              '• “નોટિફિકેશન વાંચ” / “સ્ક્રીન વાંચ” / “સ્ક્રીનશોટ લે”'
                          : isHindi
                              ? '• “नाइट मोड” / “सोने जा रहा हूँ”\n'
                                  '• “स्टडी मोड” / “फोकस मोड” (45 मिनट)\n'
                                  '• “मॉर्निंग मोड”\n'
                                  '• “बाहर जा रहा हूँ” (Away + Smart Devices OFF)\n'
                                  '• “बैटरी बचाओ”\n'
                                  '• “नोटिफिकेशन पढ़ो” / “स्क्रीन पढ़ो” / “स्क्रीनशॉट”'
                              : '• “Night mode” / “Good night mode”\n'
                                  '• “Study mode” / “Focus mode” (45 min)\n'
                                  '• “Morning routine”\n'
                                  '• “Leaving home” (Away + Smart Devices OFF)\n'
                                  '• “Battery saver”\n'
                                  '• “Read notifications” / “Read screen” / “Take screenshot”',
                      style: const TextStyle(
                        color: Color(0xFFD4DCEC),
                        fontSize: 12.5,
                        height: 1.65,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              _SectionHeading(
                title: isGujarati
                    ? 'કાનૂની માહિતી'
                    : isHindi
                        ? 'कानूनी जानकारी'
                        : 'LEGAL',
                subtitle: isGujarati
                    ? 'શરતો અને ગોપનીયતા નીતિ'
                    : isHindi
                        ? 'शर्तें और गोपनीयता नीति'
                        : 'Terms and privacy information',
                color: const Color(0xFF00D4FF),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFFFF4DA6),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const _AccentIcon(
                    icon: Icons.description_outlined,
                    accent: Color(0xFFFF4DA6),
                  ),
                  title: const Text(
                    'Terms & Conditions',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'How Spedo AI may be used',
                    style: TextStyle(color: Color(0xFF9BAAC2)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFFFF4DA6)),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const LegalPolicyScreen(
                          initialTab: LegalPolicyTab.terms),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFF00D4FF),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const _AccentIcon(
                    icon: Icons.shield_outlined,
                    accent: Color(0xFF00D4FF),
                  ),
                  title: const Text(
                    'Privacy Policy',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Permissions and data use',
                    style: TextStyle(color: Color(0xFF9BAAC2)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFF00D4FF)),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const LegalPolicyScreen(
                          initialTab: LegalPolicyTab.privacy),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFFFF4DA6),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const _AccentIcon(
                    icon: Icons.delete_outline_rounded,
                    accent: Color(0xFFFF4DA6),
                  ),
                  title: Text(
                    isGujarati
                        ? 'મારી ચેટ હિસ્ટરી સાફ કરો'
                        : 'Clear my chat history',
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    isGujarati
                        ? 'ફક્ત આ ડિવાઇસ પરથી દૂર થશે'
                        : 'Removes the saved copy from this device only',
                    style: const TextStyle(color: Color(0xFF9BAAC2)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFFFF4DA6)),
                  onTap: () => _confirmClearChatHistory(isGujarati),
                ),
              ),
              const SizedBox(height: 24),
              _SectionHeading(
                title: isGujarati
                    ? 'એપ'
                    : isHindi
                        ? 'ऐप'
                        : 'APP',
                subtitle: isGujarati
                    ? 'વર્ઝન અને એકાઉન્ટ'
                    : isHindi
                        ? 'वर्ज़न और अकाउंट'
                        : 'Version and account',
                color: const Color(0xFFA78BFA),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFFA78BFA),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const _AccentIcon(
                    icon: Icons.system_update_rounded,
                    accent: Color(0xFFA78BFA),
                  ),
                  title: Text(
                    AppStrings.t(lang, 'check_update'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Current Version: ${AppConfig.appVersion}',
                    style: const TextStyle(color: Color(0xFF9BAAC2)),
                  ),
                  trailing: const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 15,
                    color: Color(0xFFBCA8FF),
                  ),
                  onTap: provider.refreshUpdateStatus,
                ),
              ),
              const SizedBox(height: 10),
              _GlassPanel(
                accent: const Color(0xFFFB7185),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const _AccentIcon(
                    icon: Icons.logout_rounded,
                    accent: Color(0xFFFB7185),
                  ),
                  title: Text(
                    AppStrings.t(lang, 'sign_out'),
                    style: const TextStyle(
                      color: Color(0xFFFFCBD5),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    isGujarati
                        ? 'આ ડિવાઇસ પરથી સાઇન આઉટ કરો'
                        : isHindi
                            ? 'इस डिवाइस से साइन आउट करें'
                            : 'Sign out from this device',
                    style: const TextStyle(color: Color(0xFF9BAAC2)),
                  ),
                  trailing: const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 15,
                    color: Color(0xFFFCA5A5),
                  ),
                  onTap: () async {
                    await provider.signOut();
                    if (context.mounted) {
                      Navigator.popUntil(context, (route) => route.isFirst);
                    }
                  },
                ),
              ),
              const SizedBox(height: 22),
              Center(
                child: Text(
                  'SPEDO AI  •  ${AppConfig.appVersion}',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 10,
                    letterSpacing: 1.3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsHero extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SettingsHero({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(25),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xCC17264A),
            Color(0xB3131938),
            Color(0xB31C102A),
          ],
        ),
        border: Border.all(color: const Color(0x558C7DFF)),
        boxShadow: const [
          BoxShadow(color: Color(0x2228BDF8), blurRadius: 24, spreadRadius: 1),
          BoxShadow(color: Color(0x22F472B6), blurRadius: 30),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(
                colors: [
                  Color(0xFFFF4DA6),
                  Color(0xFF8B5CF6),
                  Color(0xFF38BDF8)
                ],
              ),
              boxShadow: const [
                BoxShadow(color: Color(0x558B5CF6), blurRadius: 16),
              ],
            ),
            child: const Icon(Icons.tune_rounded, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SPEDO AI  •  SETTINGS',
                  style: TextStyle(
                    color: Color(0xFF7DD3FC),
                    fontSize: 9,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFFB6C2D9),
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color color;

  const _SectionHeading({
    required this.title,
    required this.subtitle,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 28,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: .45), blurRadius: 8)
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  letterSpacing: 1.35,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(color: Color(0xFF8190A9), fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GlassPanel extends StatelessWidget {
  final Color accent;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _GlassPanel({
    required this.accent,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xD20A1020),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: .25)),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: .055),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      child: child,
    );
  }
}

class _PanelHeading extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;

  const _PanelHeading({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _AccentIcon(icon: icon, accent: accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  color: Color(0xFF91A0B8),
                  fontSize: 11,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccentIcon extends StatelessWidget {
  final IconData icon;
  final Color accent;

  const _AccentIcon({required this.icon, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: accent.withValues(alpha: .12),
        border: Border.all(color: accent.withValues(alpha: .25)),
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: .08), blurRadius: 12)
        ],
      ),
      child: Icon(icon, color: accent, size: 20),
    );
  }
}

class _SettingsGlow extends StatelessWidget {
  final Color color;
  final double size;

  const _SettingsGlow({required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color, blurRadius: 100, spreadRadius: 30)
          ],
        ),
      ),
    );
  }
}
