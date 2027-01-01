import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/models/personal_bond_profile.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_onboarding_screen.dart';

class PersonalBondProfileScreen extends StatelessWidget {
  const PersonalBondProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final profile = provider.bondProfile;
    final lang = provider.languageCode;
    final isGujarati = lang == 'gu';
    final isHindi = lang == 'hi';
    final emptyValue = isGujarati
        ? 'હજુ માહિતી આપી નથી'
        : isHindi
            ? 'अभी जानकारी साझा नहीं की'
            : 'Not shared yet';
    final entries = <({String title, String value, IconData icon})>[
      (
        title: isGujarati
            ? 'નામ'
            : isHindi
                ? 'नाम'
                : 'Name',
        value: profile.name,
        icon: Icons.person_rounded,
      ),
      (
        title: isGujarati
            ? 'પસંદનું નામ'
            : isHindi
                ? 'पसंदीदा नाम'
                : 'Nickname',
        value: profile.nickname,
        icon: Icons.badge_rounded,
      ),
      (
        title: isGujarati
            ? 'અભ્યાસ અથવા કામ'
            : isHindi
                ? 'पढ़ाई या काम'
                : 'Study or work',
        value: profile.studyWork,
        icon: Icons.school_rounded,
      ),
      (
        title: isGujarati
            ? 'રુચિઓ'
            : isHindi
                ? 'रुचियाँ'
                : 'Interests',
        value: profile.hobbies,
        icon: Icons.interests_rounded,
      ),
      (
        title: isGujarati
            ? 'સપનું અને લક્ષ્ય'
            : isHindi
                ? 'सपना और लक्ष्य'
                : 'Dream and goal',
        value: profile.dream,
        icon: Icons.stars_rounded,
      ),
      (
        title: isGujarati
            ? 'દૈનિક રૂટિન'
            : isHindi
                ? 'रोज़ की दिनचर्या'
                : 'Daily routine',
        value: profile.dailyRoutine,
        icon: Icons.schedule_rounded,
      ),
      (
        title: isGujarati
            ? 'વાત કરવાની પસંદગી'
            : isHindi
                ? 'बात करने की पसंद'
                : 'Speaking style',
        value: profile.speakingStyle,
        icon: Icons.chat_bubble_rounded,
      ),
      (
        title: isGujarati
            ? 'મુશ્કેલ સમયે મદદ'
            : isHindi
                ? 'मुश्किल समय में मदद'
                : 'Support on hard days',
        value: profile.moodSupport,
        icon: Icons.favorite_rounded,
      ),
      (
        title: isGujarati
            ? 'ભાષા'
            : isHindi
                ? 'भाषा'
                : 'Language',
        value: switch (profile.preferredLanguage) {
          'hi' => 'हिन्दी',
          'en' => 'English',
          _ => 'ગુજરાતી',
        },
        icon: Icons.translate_rounded,
      ),
      (
        title: isGujarati
            ? 'પાર્ટનર'
            : isHindi
                ? 'साथी'
                : 'Companion',
        value: profile.companionId == '29' ? '29' : '23',
        icon: Icons.auto_awesome_rounded,
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      Expanded(
                        child: Text(
                          isGujarati
                              ? 'મારી પ્રોફાઇલ'
                              : isHindi
                                  ? 'मेरी प्रोफ़ाइल'
                                  : 'My Profile',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 19,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
                    children: [
                      Text(
                        isGujarati
                            ? 'Spedo AIને તમારા વિશે જણાવેલી માહિતી'
                            : isHindi
                                ? 'Spedo AI को आपके बारे में बताई जानकारी'
                                : 'What you have shared with Spedo AI',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 18),
                      for (final entry in entries)
                        _ProfileInfoCard(
                          title: entry.title,
                          value: entry.value.trim().isEmpty
                              ? emptyValue
                              : entry.value.trim(),
                          icon: entry.icon,
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFFFF4DA6),
                            Color(0xFF9656F6),
                            Color(0xFF00D4FF),
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color:
                                const Color(0xFFFF4DA6).withValues(alpha: .2),
                            blurRadius: 22,
                          ),
                        ],
                      ),
                      child: ElevatedButton.icon(
                        onPressed: () =>
                            _editProfile(context, profile, provider),
                        icon: const Icon(Icons.edit_rounded),
                        label: Text(
                          isGujarati
                              ? 'માહિતી બદલો'
                              : isHindi
                                  ? 'जानकारी बदलें'
                                  : 'Edit my information',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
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

  Future<void> _editProfile(
    BuildContext context,
    PersonalBondProfile profile,
    SpedoProvider provider,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PersonalBondOnboardingScreen(
          initialProfile: profile,
          editMode: true,
          onComplete: provider.saveBondProfile,
        ),
      ),
    );
  }
}

class _ProfileInfoCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;

  const _ProfileInfoCard({
    required this.title,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isEmpty = value == 'Not shared yet' ||
        value == 'હજુ માહિતી આપી નથી' ||
        value == 'अभी जानकारी साझा नहीं की';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .055),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: Colors.white.withValues(alpha: .11)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF00D4FF).withValues(alpha: .12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: const Color(0xFF7DEBFF), size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: isEmpty ? Colors.white38 : Colors.white,
                    fontSize: 14,
                    height: 1.4,
                    fontWeight: isEmpty ? FontWeight.w400 : FontWeight.w600,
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
