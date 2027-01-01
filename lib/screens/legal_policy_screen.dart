import 'package:flutter/material.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

enum LegalPolicyTab { terms, privacy }

class LegalPolicyScreen extends StatefulWidget {
  final LegalPolicyTab initialTab;

  const LegalPolicyScreen({
    super.key,
    this.initialTab = LegalPolicyTab.terms,
  });

  @override
  State<LegalPolicyScreen> createState() => _LegalPolicyScreenState();
}

class _LegalPolicyScreenState extends State<LegalPolicyScreen> {
  static const _pink = Color(0xFFFF4DA6);
  static const _cyan = Color(0xFF00D4FF);
  static const _muted = Color(0xFFB8C0D4);

  late LegalPolicyTab _selectedTab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final isTerms = _selectedTab == LegalPolicyTab.terms;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
        ),
        title: const Text(
          'Legal & Privacy',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xB3090B13),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: .12)),
                    ),
                    child: Row(
                      children: [
                        _tabButton('Terms & Conditions', LegalPolicyTab.terms),
                        _tabButton('Privacy Policy', LegalPolicyTab.privacy),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(19, 20, 19, 22),
                      decoration: BoxDecoration(
                        color: const Color(0xE6090B13),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: _cyan.withValues(alpha: .24)),
                        boxShadow: [
                          BoxShadow(
                              color: _pink.withValues(alpha: .10),
                              blurRadius: 28),
                          BoxShadow(
                              color: _cyan.withValues(alpha: .09),
                              blurRadius: 32),
                        ],
                      ),
                      child: isTerms ? _termsContent() : _privacyContent(),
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

  Widget _tabButton(String label, LegalPolicyTab tab) {
    final selected = _selectedTab == tab;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _selectedTab = tab),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: selected
                ? const LinearGradient(
                    colors: [_pink, Color(0xFF9656F6), _cyan])
                : null,
            color: selected ? null : Colors.transparent,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected ? Colors.white : _muted,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _termsContent() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Spedo AI Terms & Conditions',
            style: TextStyle(
                color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text('Please read these terms before using Spedo AI.',
              style: TextStyle(color: _muted, height: 1.5)),
          const SizedBox(height: 20),
          _section('Using Spedo AI',
              'By using the app, you agree to use its AI, voice, device-control, and account features lawfully and in accordance with these terms. Some features require an account, permissions, compatible hardware, or third-party credentials.'),
          _section('AI accuracy and disclaimer',
              'AI responses may be incomplete, outdated, or incorrect. Spedo AI is not a substitute for medical, legal, financial, emergency, or other professional advice. Verify important information with qualified sources before relying on it.'),
          _section('As-is service and liability',
              'The app is provided “as is” and “as available”, without warranties to the extent permitted by applicable law. To the extent permitted by law, Spedo AI and its developer are not liable for indirect or incidental damages, data loss, service interruption, or device issues arising from use of the app.'),
          _section('Third-party services and hardware',
              'OpenRouter, Google Gemini, Groq, NVIDIA NIM, LiveKit WebRTC, Supabase, and Bluetooth Smart TV / Jio STB Remote features depend on third-party services or compatible hardware. Their availability, quotas, billing, policies, and compatibility are controlled by their respective providers or manufacturers. Spedo AI is not responsible for their downtime, charges, or compatibility.'),
          _section('Your responsibility and acceptable use',
              'You are responsible for the prompts, files, API keys, connected devices, and actions you use through Spedo AI. Keep credentials secure, follow provider terms, and do not use the app for unlawful, harmful, deceptive, or unauthorized activity.'),
          _section('Changes and contact',
              'Features and these terms may change as the app evolves. For questions or grievance-related queries, visit spedo2329.netlify.app. Support contact: [support email/contact to be provided].'),
        ],
      );

  Widget _privacyContent() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Spedo AI Privacy Policy',
            style: TextStyle(
                color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
              'This summary explains the app data and permissions in plain language.',
              style: TextStyle(color: _muted, height: 1.5)),
          const SizedBox(height: 20),
          _section('Account and information you provide',
              'Supabase login processes account and authentication information. Prompts, chat text, selected files, settings, and API credentials are used to provide the features you request. When a feature connects to an AI provider, the relevant prompt or content is sent to that provider to generate a response.'),
          _section('Microphone',
              'Microphone access is used when you start voice input, voice chat, Spedo Live, or LiveKit / Gemini Live. Audio is processed to provide the requested voice feature and may be transmitted to the selected voice or AI service. You can control access in Android app permissions and stop listening from the app.'),
          _section('Display over other apps',
              'This permission is used to show the floating 23/29 Spedo companion overlay and its Quick Control features over other apps. It is optional and can be revoked in Android settings.'),
          _section('Bluetooth',
              'Bluetooth is used when you choose Smart TV or Jio STB HID remote controls to communicate with compatible nearby hardware. Connection and device data are used for that control action.'),
          _section('Account and authentication',
              'Supabase provides account sign-in and related authentication. Authentication data is processed to establish and maintain your account session.'),
          _section('Sharing, retention, and your choices',
              'Data may be processed by the third-party providers needed for a feature, subject to their own policies. Spedo AI does not sell user data to third parties. Chat history is saved in Spedo AI\'s Supabase project and is available to authorized administrators in the Spedo Control app for up to 180 days. Records older than 180 days are automatically deleted. Clearing chat history in Spedo AI removes the saved copy and chat images from this device only; the control-app record remains until the 180-day cleanup. You can stop using a feature, revoke permissions, remove API credentials, or sign out.'),
          _section('India DPDP-aligned basics',
              'We aim to use personal data for the feature you request, explain permission use, and provide reasonable ways to withdraw permissions or contact us about privacy. For access, correction, deletion, or grievance queries, visit spedo2329.netlify.app. Support contact: [support email/contact to be provided].'),
          _section('Third-party providers',
              'Depending on your choices, data may be sent to OpenRouter, Google Gemini, Groq, NVIDIA NIM, LiveKit WebRTC, or Supabase. Their handling, retention, availability, and terms are governed by their respective privacy policies and services.'),
        ],
      );

  Widget _section(String title, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    color: _cyan, fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            Text(body,
                style: const TextStyle(
                    color: Color(0xFFD5D9E5), fontSize: 13, height: 1.58)),
          ],
        ),
      );
}
