import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:spedo_ai/services/feedback_service.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SpedoFeedbackScreen extends StatefulWidget {
  const SpedoFeedbackScreen({super.key});

  @override
  State<SpedoFeedbackScreen> createState() => _SpedoFeedbackScreenState();
}

class _SpedoFeedbackScreenState extends State<SpedoFeedbackScreen> {
  static const _pink = Color(0xFFFF4DA6);
  static const _violet = Color(0xFF7C3AED);
  static const _cyan = Color(0xFF00D4FF);
  static const _categories = [
    'Bug Report',
    'Feature Idea',
    'UI / Graphics',
    'Voice & AI',
    'Other',
  ];
  static const _ratingLabels = [
    '1: Needs Fix',
    '2: Fair',
    '3: Good',
    '4: Great',
    '5: Love It!',
  ];

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _messageController = TextEditingController();
  final _feedbackService = FeedbackService();
  int _rating = 0;
  String _category = _categories.first;
  bool _includeDeviceInfo = true;
  bool _sending = false;
  bool _sent = false;
  String _sendError = '';
  String _deviceInfo = '';

  @override
  void initState() {
    super.initState();
    _prefillUser();
    _loadDeviceInfo();
  }

  void _prefillUser() {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      final metadata = user?.userMetadata ?? const <String, dynamic>{};
      final displayName =
          (metadata['full_name'] ?? metadata['name'] ?? '').toString().trim();
      _nameController.text =
          displayName.isEmpty || displayName.toLowerCase() == 'spedo user'
              ? 'Spedo User'
              : displayName;
      _emailController.text = user?.email?.trim() ?? '';
    } catch (_) {
      _nameController.text = 'Spedo User';
    }
  }

  Future<void> _loadDeviceInfo() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final platform = Platform.operatingSystem;
      final version = packageInfo.version;
      final build = packageInfo.buildNumber;
      if (!mounted) return;
      setState(() {
        _deviceInfo = '$platform • ${Platform.operatingSystemVersion} • '
            'Spedo AI $version ($build)';
      });
    } catch (error) {
      debugPrint('Could not read feedback device info: $error');
      if (!mounted) return;
      setState(() => _deviceInfo = Platform.operatingSystem);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending || !_formKey.currentState!.validate()) return;
    if (_rating == 0) {
      setState(() => _sendError = 'Choose a star rating to continue.');
      return;
    }
    setState(() {
      _sending = true;
      _sendError = '';
    });
    try {
      await _feedbackService.sendFeedback(
        name: _nameController.text,
        email: _emailController.text,
        rating: _rating,
        category: _category,
        message: _messageController.text,
        deviceInfo: _includeDeviceInfo ? _deviceInfo : null,
      );
      if (!mounted) return;
      setState(() {
        _sent = true;
        _sending = false;
      });
    } on FeedbackDeliveryException catch (error) {
      if (!mounted) return;
      setState(() {
        _sendError = error.message;
        _sending = false;
      });
    } catch (error) {
      debugPrint('Unexpected feedback submission error: $error');
      if (!mounted) return;
      setState(() {
        _sendError = 'Could not send feedback. Please try again.';
        _sending = false;
      });
    }
  }

  Future<void> _sendWithEmailApp() async {
    final opened = await _feedbackService.launchMailtoFallback(
      name: _nameController.text,
      email: _emailController.text,
      rating: _rating,
      category: _category,
      message: _messageController.text,
      deviceInfo: _includeDeviceInfo ? _deviceInfo : null,
    );
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No email app could be opened.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Send Feedback',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutCubic,
              child: _sent ? _buildSuccess() : _buildForm(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm() {
    return Form(
      key: _formKey,
      child: ListView(
        key: const ValueKey('feedback-form'),
        padding: const EdgeInsets.fromLTRB(20, 54, 20, 32),
        children: [
          const SizedBox(height: 10),
          _buildHero(),
          const SizedBox(height: 26),
          _glassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionLabel('YOUR EXPERIENCE'),
                const SizedBox(height: 12),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 7,
                    children: List.generate(5, (index) {
                      final value = index + 1;
                      final selected = value <= _rating;
                      return Semantics(
                        button: true,
                        label: '$value out of 5 stars',
                        child: IconButton(
                          tooltip: _ratingLabels[index],
                          onPressed: () => setState(() {
                            _rating = value;
                            _sendError = '';
                          }),
                          icon: AnimatedScale(
                            scale: selected ? 1.12 : 1,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(
                              selected
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 37,
                              color: selected ? _pink : Colors.white54,
                              shadows: selected
                                  ? [
                                      Shadow(
                                          color: _pink.withValues(alpha: .72),
                                          blurRadius: 16),
                                      Shadow(
                                          color: _cyan.withValues(alpha: .48),
                                          blurRadius: 22),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      _rating == 0
                          ? 'Tap a star to rate your experience'
                          : _ratingLabels[_rating - 1],
                      key: ValueKey(_rating),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        letterSpacing: .2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                const _SectionLabel('FEEDBACK CATEGORY'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _categories.map((category) {
                    final selected = category == _category;
                    return ChoiceChip(
                      label: Text(category),
                      selected: selected,
                      onSelected: (_) => setState(() => _category = category),
                      backgroundColor:
                          const Color(0xFF0B0E18).withValues(alpha: .9),
                      selectedColor: _violet.withValues(alpha: .36),
                      side: BorderSide(
                        color: selected ? _cyan : _pink.withValues(alpha: .4),
                      ),
                      labelStyle: TextStyle(
                        color: Colors.white,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999)),
                      showCheckmark: false,
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _glassCard(
            child: Column(
              children: [
                _feedbackField(
                  label: 'Your name',
                  icon: Icons.person_outline_rounded,
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                ),
                const SizedBox(height: 12),
                _feedbackField(
                  label: 'Email address',
                  icon: Icons.alternate_email_rounded,
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 12),
                _feedbackField(
                  label: 'Your feedback',
                  icon: Icons.chat_bubble_outline_rounded,
                  controller: _messageController,
                  maxLines: 5,
                  minLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  validator: (value) => (value?.trim().length ?? 0) < 5
                      ? 'Please enter at least 5 characters.'
                      : null,
                ),
                const SizedBox(height: 4),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _includeDeviceInfo,
                  activeTrackColor: _cyan.withValues(alpha: .7),
                  onChanged: (value) =>
                      setState(() => _includeDeviceInfo = value),
                  title: const Text(
                    'Include Device Info',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    _deviceInfo.isEmpty
                        ? 'App and platform details'
                        : _deviceInfo,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: .58),
                        fontSize: 11),
                  ),
                  secondary: const Icon(Icons.devices_rounded, color: _cyan),
                ),
              ],
            ),
          ),
          if (_sendError.isNotEmpty) ...[
            const SizedBox(height: 14),
            _errorCard(),
          ],
          const SizedBox(height: 18),
          _submitButton(),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Your feedback goes straight to the Spedo AI team.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: .58), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return Column(
      children: [
        Container(
          width: 104,
          height: 104,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                _pink.withValues(alpha: .32),
                _violet.withValues(alpha: .18),
                _cyan.withValues(alpha: .08),
                Colors.transparent,
              ],
              stops: const [0, .42, .72, 1],
            ),
            boxShadow: [
              BoxShadow(
                  color: _pink.withValues(alpha: .24),
                  blurRadius: 34,
                  spreadRadius: 3),
              BoxShadow(
                  color: _cyan.withValues(alpha: .18),
                  blurRadius: 40,
                  spreadRadius: 2),
            ],
          ),
          child: Center(
            child: Image.asset('assets/icon/app_icon.png',
                width: 68, height: 68, fit: BoxFit.contain),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Spedo AI Feedback',
          textAlign: TextAlign.center,
          style: TextStyle(
              color: Colors.white,
              fontSize: 25,
              fontWeight: FontWeight.w900,
              letterSpacing: -.4),
        ),
        const SizedBox(height: 6),
        Text(
          'Help 23 & 29 improve your Spedo AI experience',
          textAlign: TextAlign.center,
          style: TextStyle(
              color: Colors.white.withValues(alpha: .7),
              fontSize: 13,
              height: 1.35),
        ),
      ],
    );
  }

  Widget _glassCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xC70B0E18),
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: _pink.withValues(alpha: .48), width: 1),
        boxShadow: [
          BoxShadow(
              color: _pink.withValues(alpha: .07),
              blurRadius: 22,
              spreadRadius: 1),
          BoxShadow(
              color: _cyan.withValues(alpha: .06),
              blurRadius: 26,
              spreadRadius: 1),
        ],
      ),
      child: child,
    );
  }

  Widget _feedbackField({
    required String label,
    required IconData icon,
    required TextEditingController controller,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
    int minLines = 1,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      minLines: minLines,
      maxLines: maxLines,
      validator: validator,
      style: const TextStyle(color: Colors.white),
      cursorColor: _cyan,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: Colors.white.withValues(alpha: .66)),
        prefixIcon: Icon(icon, color: _cyan, size: 20),
        filled: true,
        fillColor: const Color(0xFF070912),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: BorderSide(color: _pink.withValues(alpha: .32)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: const BorderSide(color: _cyan, width: 1.3),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: const BorderSide(color: Color(0xFFFF6B81)),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: const BorderSide(color: Color(0xFFFF6B81), width: 1.3),
        ),
      ),
    );
  }

  Widget _submitButton() {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: const LinearGradient(colors: [_pink, _violet, _cyan]),
        boxShadow: [
          BoxShadow(
              color: _pink.withValues(alpha: .24),
              blurRadius: 20,
              offset: const Offset(-4, 6)),
          BoxShadow(
              color: _cyan.withValues(alpha: .2),
              blurRadius: 22,
              offset: const Offset(4, 6)),
        ],
      ),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton(
          onPressed: _sending ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            shape: const StadiumBorder(),
          ),
          child: _sending
              ? const SizedBox.square(
                  dimension: 23,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.4, color: Colors.white),
                )
              : const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.send_rounded, size: 19, color: Colors.white),
                    SizedBox(width: 9),
                    Text('Send Feedback',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15)),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _errorCard() {
    return _glassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.cloud_off_rounded, color: Color(0xFFFF9A9E)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(_sendError,
                    style: const TextStyle(color: Colors.white, height: 1.35)),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _sending ? null : _submit,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: _cyan)),
              ),
              OutlinedButton.icon(
                onPressed: _sendWithEmailApp,
                icon: const Icon(Icons.mail_outline_rounded),
                label: const Text('Send via Email App'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: _pink)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSuccess() {
    return Center(
      key: const ValueKey('feedback-success'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: _glassCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .55, end: 1),
                duration: const Duration(milliseconds: 650),
                curve: Curves.elasticOut,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: Container(
                  width: 74,
                  height: 74,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _cyan.withValues(alpha: .16),
                    border: Border.all(
                        color: _cyan.withValues(alpha: .75), width: 1.4),
                    boxShadow: [
                      BoxShadow(
                          color: _cyan.withValues(alpha: .4), blurRadius: 28)
                    ],
                  ),
                  child: const Icon(Icons.check_rounded,
                      color: Colors.white, size: 42),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Thank you!',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                'Your feedback helps make Spedo AI better for everyone.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: .72), height: 1.4),
              ),
              const SizedBox(height: 22),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: _violet.withValues(alpha: .72),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
                ),
                child: const Text('Back to Spedo AI'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          color: Color(0xFF9EDCF0),
          fontSize: 10,
          letterSpacing: 1.1,
          fontWeight: FontWeight.w800,
        ),
      );
}
