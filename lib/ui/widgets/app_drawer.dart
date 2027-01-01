import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/services/firebase_service.dart';
import 'package:spedo_ai/ui/iot/add_device_screen.dart';
import 'package:spedo_ai/ui/settings/settings_screen.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_profile_screen.dart';
import 'package:spedo_ai/ui/remote/remote_web_module_screen.dart';
import 'package:spedo_ai/ui/feedback/spedo_feedback_screen.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  IconData _remoteIcon(String name) {
    return switch (name) {
      'campaign' => Icons.campaign_rounded,
      'web' || 'open_in_browser' => Icons.open_in_browser_rounded,
      'pdf' || 'picture_as_pdf' => Icons.picture_as_pdf_rounded,
      'memory' || 'psychology' => Icons.psychology_alt_rounded,
      'doctor' || 'medical_services' => Icons.health_and_safety_rounded,
      'device' || 'router' => Icons.router_rounded,
      'settings' => Icons.settings_rounded,
      'info' => Icons.info_outline_rounded,
      'bolt' => Icons.bolt_rounded,
      _ => Icons.auto_awesome_rounded,
    };
  }

  Color _remoteAccent(String hex) {
    final normalized = hex.trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(normalized)) {
      return const Color(0xFF38BDF8);
    }
    return Color(0xFF000000 | int.parse(normalized, radix: 16));
  }

  Future<void> _openRemoteModule(
    BuildContext context,
    SpedoProvider provider,
    RemoteMenuModule module,
  ) async {
    if (module.featureKey.isNotEmpty &&
        !provider.isFeatureEnabled(module.featureKey)) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This feature is currently disabled.')),
      );
      return;
    }

    if (module.type == 'coming_soon') {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                module.subtitle.isEmpty ? 'Coming soon...' : module.subtitle)),
      );
      return;
    }

    if (module.type == 'notice') {
      Navigator.pop(context);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF111827),
          title:
              Text(module.title, style: const TextStyle(color: Colors.white)),
          content: SingleChildScrollView(
            child: Text(
              module.content,
              style: const TextStyle(color: Color(0xFFCBD5E1), height: 1.5),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }

    if (module.type == 'web') {
      final uri = Uri.tryParse(module.url);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
      Navigator.pop(context);
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => RemoteWebModuleScreen(
            title: module.title,
            uri: uri,
          ),
        ),
      );
      return;
    }

    if (module.type != 'screen') return;
    final target = module.target;
    if (target == 'device' &&
        (!provider.updateInfo.enableIot || !provider.isFeatureEnabled('iot'))) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Spedo Device is currently disabled.')),
      );
      return;
    }

    final Widget? screen = switch (target) {
      'device' => const AddDeviceScreen(),
      'settings' => const SettingsScreen(),
      _ => null,
    };
    if (screen == null) return;
    Navigator.pop(context);
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(builder: (_) => screen),
    );
  }

  Future<void> _pickAvatar(BuildContext context, SpedoProvider provider) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        imageQuality: 86,
      );
      if (picked != null) {
        await provider.setUserAvatarPath(picked.path);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open photo gallery.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final lang = provider.languageCode;
    final hasPhoto = provider.userAvatarPath.isNotEmpty &&
        File(provider.userAvatarPath).existsSync();
    final is23 = provider.activeCompanion == CompanionType.c23;
    final visibleRemoteModules = provider.updateInfo.remoteModules
        .where((module) =>
            !const {'memory', 'doctor', 'pdf'}.contains(module.target))
        .toList();

    return Drawer(
      backgroundColor: const Color(0xFF050A19),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(28)),
      ),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF060E24),
              Color(0xFF0E102C),
              Color(0xFF170B28),
              Color(0xFF091426),
            ],
            stops: [0.0, 0.38, 0.72, 1.0],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              top: -40,
              left: -40,
              child: _AuroraOrb(
                size: 190,
                color: const Color(0xFF38BDF8).withValues(alpha: 0.24),
              ),
            ),
            Positioned(
              top: 120,
              right: -55,
              child: _AuroraOrb(
                size: 180,
                color: const Color(0xFFF472B6).withValues(alpha: 0.22),
              ),
            ),
            Positioned(
              bottom: 180,
              left: -50,
              child: _AuroraOrb(
                size: 170,
                color: const Color(0xFF34D399).withValues(alpha: 0.16),
              ),
            ),
            Positioned(
              bottom: -35,
              right: -35,
              child: _AuroraOrb(
                size: 180,
                color: const Color(0xFFA855F7).withValues(alpha: 0.24),
              ),
            ),
            SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          const Color(0xFF38BDF8).withValues(alpha: 0.18),
                          const Color(0xFFA855F7).withValues(alpha: 0.16),
                          const Color(0xFFF472B6).withValues(alpha: 0.16),
                          const Color(0xFFFBBF24).withValues(alpha: 0.11),
                        ],
                      ),
                      border: Border.all(
                        color: const Color(0xFFA855F7).withValues(alpha: 0.48),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF000000).withValues(alpha: 0.35),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () => _pickAvatar(context, provider),
                          child: SizedBox(
                            width: 64,
                            height: 64,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 62,
                                  height: 62,
                                  padding: const EdgeInsets.all(2.8),
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: SweepGradient(
                                      colors: [
                                        Color(0xFF38BDF8),
                                        Color(0xFF34D399),
                                        Color(0xFFFBBF24),
                                        Color(0xFFF472B6),
                                        Color(0xFFA855F7),
                                        Color(0xFF38BDF8),
                                      ],
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Color(0x66F472B6),
                                        blurRadius: 14,
                                      ),
                                      BoxShadow(
                                        color: Color(0x5538BDF8),
                                        blurRadius: 12,
                                      ),
                                    ],
                                  ),
                                  child: ClipOval(
                                    child: hasPhoto
                                        ? Image.file(
                                            File(provider.userAvatarPath),
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            color: const Color(0xFF090D1F),
                                            padding: const EdgeInsets.all(9),
                                            child: Image.asset(
                                              'assets/icon/app_icon.png',
                                              fit: BoxFit.contain,
                                            ),
                                          ),
                                  ),
                                ),
                                Positioned(
                                  right: -1,
                                  bottom: -1,
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF38BDF8),
                                          Color(0xFFEC4899),
                                        ],
                                      ),
                                      border: Border.all(
                                        color: const Color(0xFF090D1F),
                                        width: 2,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.photo_camera_rounded,
                                      size: 11,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      provider.userName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF38BDF8),
                                          Color(0xFF34D399),
                                          Color(0xFFFBBF24),
                                          Color(0xFFF472B6),
                                        ],
                                      ),
                                    ),
                                    child: const Text(
                                      'SPEDO AI',
                                      style: TextStyle(
                                        color: Color(0xFF04060F),
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                provider.userEmail.isEmpty
                                    ? 'Spedo Local Mode'
                                    : provider.userEmail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 11.5,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  GestureDetector(
                                    onTap: () => _pickAvatar(context, provider),
                                    child: Text(
                                      hasPhoto
                                          ? 'Change photo'
                                          : 'Tap avatar to add photo',
                                      style: const TextStyle(
                                        color: Color(0xFF7DD3FC),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (hasPhoto) ...[
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: () =>
                                          provider.setUserAvatarPath(null),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          color: const Color(0xFFF472B6)
                                              .withValues(alpha: 0.22),
                                        ),
                                        child: const Text(
                                          'Reset',
                                          style: TextStyle(
                                            color: Color(0xFFFBCFE8),
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _DrawerOptionBox(
                    icon: Icons.person_rounded,
                    title: lang == 'gu'
                        ? 'મારી પ્રોફાઇલ'
                        : lang == 'hi'
                            ? 'मेरी प्रोफ़ाइल'
                            : 'My Profile',
                    subtitle: lang == 'gu'
                        ? 'Spedo AIને જણાવેલી તમારી માહિતી જુઓ અથવા બદલો'
                        : lang == 'hi'
                            ? 'Spedo AI को बताई जानकारी देखें या बदलें'
                            : 'View or edit what you shared with Spedo AI',
                    accent: const Color(0xFF00D4FF),
                    tintStart: const Color(0xFF102446),
                    tintEnd: const Color(0xFF17112E),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push<void>(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const PersonalBondProfileScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'ACTIVE COMPANION',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: const Color(0xFF080D1E).withValues(alpha: 0.78),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.26),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _CompanionChoiceBtn(
                            label: '23',
                            icon: Icons.navigation_rounded,
                            accent: const Color(0xFF38BDF8),
                            secondary: const Color(0xFF2563EB),
                            selected: is23,
                            onTap: () =>
                                provider.switchCompanion(CompanionType.c23),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _CompanionChoiceBtn(
                            label: '29',
                            icon: Icons.favorite_rounded,
                            accent: const Color(0xFFF472B6),
                            secondary: const Color(0xFFA855F7),
                            selected: !is23,
                            onTap: () =>
                                provider.switchCompanion(CompanionType.c29),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'CONTROL CENTER',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                  _DrawerOptionBox(
                    icon: Icons.layers_rounded,
                    title: AppStrings.t(lang, 'floating_overlay'),
                    subtitle: provider.overlayEnabled
                        ? 'Always Active • Default ON'
                        : 'Overlay Paused',
                    accent: const Color(0xFF38BDF8),
                    tintStart: const Color(0xFF0E223E),
                    tintEnd: const Color(0xFF0F1730),
                    trailing: _NeonToggleSwitch(
                      value: provider.overlayEnabled,
                      onChanged: (val) => provider.toggleOverlay(val),
                    ),
                    onTap: () =>
                        provider.toggleOverlay(!provider.overlayEnabled),
                  ),
                  const SizedBox(height: 10),
                  _DrawerOptionBox(
                    icon: Icons.widgets_rounded,
                    title: lang == 'gu'
                        ? 'Spedo Box ઉમેરો'
                        : lang == 'hi'
                            ? 'Spedo Box जोड़ें'
                            : 'Add Spedo Box',
                    subtitle: lang == 'gu'
                        ? 'Home screen પર 2×2 widget pin કરો'
                        : lang == 'hi'
                            ? 'होम स्क्रीन पर 2×2 widget pin करें'
                            : 'Pin the 2×2 widget to your home screen',
                    accent: const Color(0xFF67E8F9),
                    tintStart: const Color(0xFF102A3A),
                    tintEnd: const Color(0xFF102034),
                    onTap: () async {
                      final requested =
                          await provider.nativeBridge.requestPinSpedoBox();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            requested
                                ? (lang == 'gu'
                                    ? 'Spedo Box pin કરવાની વિનંતી મોકલી.'
                                    : lang == 'hi'
                                        ? 'Spedo Box pin करने का अनुरोध भेजा।'
                                        : 'Pin request sent for Spedo Box.')
                                : (lang == 'gu'
                                    ? 'આ launcher widget pin કરવાની સુવિધા આપતું નથી.'
                                    : lang == 'hi'
                                        ? 'यह launcher widget pin करने की सुविधा नहीं देता।'
                                        : 'This launcher does not support widget pinning.'),
                          ),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  _DrawerOptionBox(
                    icon: Icons.podcasts_rounded,
                    title: lang == 'gu'
                        ? '23 & 29 લાઇવ ડ્યુઓ (Podcast)'
                        : lang == 'hi'
                            ? '23 & 29 लाइव डुओ (Podcast)'
                            : '23 & 29 Live Duo',
                    subtitle: lang == 'gu'
                        ? 'બંને સાથે લાઇવ ચર્ચા, ડિબેટ & સ્ટડી'
                        : lang == 'hi'
                            ? 'दोनों की लाइव चर्चा, डिबेट और स्टडी'
                            : 'Dual-voice live podcast & debate',
                    accent: const Color(0xFFF472B6),
                    tintStart: const Color(0xFF102446),
                    tintEnd: const Color(0xFF34102E),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF472B6).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              const Color(0xFFF472B6).withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Text(
                        'Coming Soon...',
                        style: TextStyle(
                          color: Color(0xFFF9A8D4),
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    onTap: () => Navigator.pop(context),
                  ),
                  _DrawerOptionBox(
                    icon: Icons.router_rounded,
                    title: AppStrings.t(lang, 'add_spedo_device'),
                    subtitle: 'NodeMCU smart home control',
                    accent: const Color(0xFF818CF8),
                    tintStart: const Color(0xFF141C44),
                    tintEnd: const Color(0xFF10142E),
                    onTap: () {
                      if (!provider.updateInfo.enableIot ||
                          !provider.isFeatureEnabled('iot')) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content:
                                Text('Spedo Device is currently disabled.'),
                          ),
                        );
                        return;
                      }
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const AddDeviceScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  if (visibleRemoteModules.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
                      child: Text(
                        'REMOTE FEATURES',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.56),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                    for (final module in visibleRemoteModules) ...[
                      _DrawerOptionBox(
                        icon: _remoteIcon(module.icon),
                        title: module.title,
                        subtitle: module.subtitle.isEmpty
                            ? module.type.replaceAll('_', ' ').toUpperCase()
                            : module.subtitle,
                        accent: _remoteAccent(module.accentHex),
                        tintStart: const Color(0xFF102446),
                        tintEnd: const Color(0xFF17112E),
                        trailing: module.type == 'coming_soon'
                            ? const Text(
                                'SOON',
                                style: TextStyle(
                                  color: Color(0xFFF9A8D4),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              )
                            : null,
                        onTap: () =>
                            _openRemoteModule(context, provider, module),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                  _DrawerOptionBox(
                    icon: Icons.auto_awesome_rounded,
                    title: 'Send Feedback',
                    subtitle: 'Share an idea or tell us what to improve',
                    accent: const Color(0xFFFF4DA6),
                    tintStart: const Color(0xFF28102B),
                    tintEnd: const Color(0xFF102039),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push<void>(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const SpedoFeedbackScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  _DrawerOptionBox(
                    icon: Icons.settings_rounded,
                    title: AppStrings.t(lang, 'settings'),
                    subtitle: 'Voice, language & API config',
                    accent: const Color(0xFFFB7185),
                    tintStart: const Color(0xFF341026),
                    tintEnd: const Color(0xFF1A0E26),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuroraOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _AuroraOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, Colors.transparent],
          ),
        ),
      ),
    );
  }
}

class _CompanionChoiceBtn extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color accent;
  final Color secondary;
  final bool selected;
  final VoidCallback onTap;

  const _CompanionChoiceBtn({
    required this.label,
    required this.icon,
    required this.accent,
    required this.secondary,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: selected
              ? LinearGradient(
                  colors: [
                    accent.withValues(alpha: 0.36),
                    secondary.withValues(alpha: 0.34),
                  ],
                )
              : null,
          border: Border.all(
            color:
                selected ? accent.withValues(alpha: 0.85) : Colors.transparent,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.28),
                    blurRadius: 12,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: accent),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.7),
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerOptionBox extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final Color tintStart;
  final Color tintEnd;
  final Widget? trailing;
  final VoidCallback onTap;

  const _DrawerOptionBox({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.tintStart,
    required this.tintEnd,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tintStart.withValues(alpha: 0.88),
                tintEnd.withValues(alpha: 0.82),
              ],
            ),
            border: Border.all(color: accent.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.38),
                      accent.withValues(alpha: 0.16),
                    ],
                  ),
                  border: Border.all(color: accent.withValues(alpha: 0.6)),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 12),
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
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.62),
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  Icon(
                    Icons.chevron_right_rounded,
                    color: accent.withValues(alpha: 0.8),
                    size: 20,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NeonToggleSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const _NeonToggleSwitch({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: 44,
        height: 24,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: value
              ? const LinearGradient(
                  colors: [
                    Color(0xFF38BDF8),
                    Color(0xFF34D399),
                    Color(0xFFA855F7),
                    Color(0xFFF472B6),
                  ],
                )
              : null,
          color: value ? null : Colors.white.withValues(alpha: 0.16),
          border: Border.all(
            color: value
                ? Colors.white.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.18),
          ),
          boxShadow: value
              ? [
                  BoxShadow(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.45),
                    blurRadius: 10,
                  ),
                ]
              : null,
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 220),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}
