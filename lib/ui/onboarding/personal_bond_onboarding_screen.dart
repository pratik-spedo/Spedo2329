import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/models/personal_bond_profile.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

class PersonalBondOnboardingScreen extends StatefulWidget {
  final PersonalBondProfile initialProfile;
  final Future<void> Function(PersonalBondProfile profile) onComplete;
  final VoidCallback? onFinished;
  final bool editMode;

  const PersonalBondOnboardingScreen({
    super.key,
    required this.initialProfile,
    required this.onComplete,
    this.onFinished,
    this.editMode = false,
  });

  @override
  State<PersonalBondOnboardingScreen> createState() =>
      _PersonalBondOnboardingScreenState();
}

class PersonalBondOnboardingGate extends StatefulWidget {
  final Widget child;
  const PersonalBondOnboardingGate({super.key, required this.child});

  @override
  State<PersonalBondOnboardingGate> createState() =>
      _PersonalBondOnboardingGateState();
}

class _PersonalBondOnboardingGateState
    extends State<PersonalBondOnboardingGate> {
  bool _finishing = false;
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    if (!provider.isLoggedIn) return widget.child;
    if (!provider.bondProfileLoaded) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF00D4FF)),
        ),
      );
    }
    if (_done || (provider.bondProfile.completed && !_finishing)) {
      return widget.child;
    }
    return PersonalBondOnboardingScreen(
      initialProfile: provider.bondProfile,
      onComplete: (profile) async {
        if (mounted) setState(() => _finishing = true);
        await provider.saveBondProfile(profile);
      },
      onFinished: () {
        if (mounted) setState(() => _done = true);
      },
    );
  }
}

class _PersonalBondOnboardingScreenState
    extends State<PersonalBondOnboardingScreen> with TickerProviderStateMixin {
  static const _pink = Color(0xFFFF4DA6);
  static const _cyan = Color(0xFF00D4FF);
  static const _prompts = [
    ('What should I call you?', 'Your name helps me greet you naturally.'),
    ('Any nickname you like?', 'A name only you want me to use.'),
    ('What do you study or work on?', 'Tell me what fills most of your day.'),
    ('What are you into?', 'Hobbies, interests, or things you enjoy.'),
    (
      'What is a dream you are working toward?',
      'A goal you would like me to remember.'
    ),
    (
      'What does your usual day look like?',
      'Share a routine or the time you are usually busy.'
    ),
    (
      'How should I talk with you?',
      'For example: short, casual, calm, or detailed.'
    ),
    (
      'How can I support you on a hard day?',
      'Encouragement, practical ideas, or a little space?'
    ),
    ('Which language feels best?', 'You can change this any time in Settings.'),
    ('Choose your companion', 'Pick 23 or 29 to finish your bond profile.'),
  ];

  late final List<TextEditingController> _fields;
  late final AnimationController _switcher;
  late final AnimationController _companionBreath;
  int _step = 0;
  String _language = 'gu';
  String _companion = '23';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    _fields = <String>[
      profile.name,
      profile.nickname,
      profile.studyWork,
      profile.hobbies,
      profile.dream,
      profile.dailyRoutine,
      profile.speakingStyle,
      profile.moodSupport,
    ].map((text) => TextEditingController(text: text)).toList();
    _language = profile.preferredLanguage;
    _companion = profile.companionId;
    _switcher = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _companionBreath = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    _switcher.dispose();
    _companionBreath.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_saving) return;
    if (_step < 9) {
      setState(() => _step++);
      _switcher.forward(from: 0);
      return;
    }

    setState(() => _saving = true);
    final oldProfile = widget.initialProfile;
    final profile = oldProfile.copyWith(
      name: _fields[0].text,
      nickname: _fields[1].text,
      studyWork: _fields[2].text,
      hobbies: _fields[3].text,
      dream: _fields[4].text,
      dailyRoutine: _fields[5].text,
      speakingStyle: _fields[6].text,
      moodSupport: _fields[7].text,
      preferredLanguage: _language,
      companionId: _companion,
      completed: true,
      updatedAt: DateTime.now(),
    );
    try {
      await widget.onComplete(profile);
      if (mounted) setState(() => _step = 10);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _back() {
    if (_step > 0) setState(() => _step--);
  }

  @override
  Widget build(BuildContext context) {
    final isFinal = _step == 10;
    final prompt = isFinal
        ? (
            'Your bond is ready',
            'I am here to learn your rhythm, cheer you on, and help with the little things.',
          )
        : _prompts[_step];
    final companion = _step == 9 || isFinal ? _companion : '';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
                  child: Row(
                    children: [
                      if (_step > 0 && !isFinal)
                        IconButton(
                          onPressed: _back,
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: Colors.white70,
                          ),
                        )
                      else
                        const SizedBox(width: 48),
                      Expanded(
                        child: Text(
                          'SPEDO  ·  PERSONAL BOND',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _cyan.withValues(alpha: .9),
                            letterSpacing: 2.1,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      Text(
                        isFinal ? '✓' : '${_step + 1}/10',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!isFinal)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(30, 14, 30, 0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: (_step + 1) / 10,
                        minHeight: 3,
                        backgroundColor: Colors.white10,
                        valueColor: const AlwaysStoppedAnimation(_pink),
                      ),
                    ),
                  ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    child: _content(companion, prompt, isFinal),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: const LinearGradient(
                          colors: [_pink, Color(0xFF9656F6), _cyan],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: _pink.withValues(alpha: .22),
                            blurRadius: 25,
                          ),
                        ],
                      ),
                      child: ElevatedButton(
                        onPressed: _saving
                            ? null
                            : isFinal
                                ? (widget.onFinished ??
                                    () => Navigator.of(context).pop())
                                : _next,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                isFinal
                                    ? 'Continue with Spedo'
                                    : _step == 9
                                        ? (widget.editMode
                                            ? 'Save my bond'
                                            : 'Finish setup')
                                        : 'Continue',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: .3,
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

  Widget _content(String companion, (String, String) prompt, bool isFinal) {
    final selectedAsset = companion == '29'
        ? 'assets/companions/companion_29_3d.png'
        : 'assets/companions/companion_23_3d.png';
    return Padding(
      key: ValueKey(_step),
      padding: const EdgeInsets.fromLTRB(26, 8, 26, 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (companion.isNotEmpty) ...[
            AnimatedBuilder(
              animation: _companionBreath,
              builder: (context, _) {
                final pulse = _companionBreath.value;
                return Transform.scale(
                  scale: .97 + pulse * .03,
                  child: Container(
                    width: 210,
                    height: 210,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: (companion == '29' ? _pink : _cyan)
                              .withValues(alpha: .27 + pulse * .18),
                          blurRadius: 42 + pulse * 18,
                          spreadRadius: 2 + pulse * 3,
                        ),
                      ],
                    ),
                    child: Image.asset(selectedAsset, fit: BoxFit.contain),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
          ],
          Text(
            prompt.$1,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 27,
              height: 1.18,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Color(0x885C2AA0), blurRadius: 18)],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            prompt.$2,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 28),
          if (_step < 8)
            _answerField(_fields[_step])
          else if (_step == 8)
            _languagePicker()
          else if (_step == 9)
            _companionPicker()
          else
            const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _answerField(TextEditingController controller) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _cyan.withValues(alpha: .22)),
      ),
      child: TextField(
        controller: controller,
        maxLines: 3,
        minLines: 1,
        textCapitalization: TextCapitalization.sentences,
        style: const TextStyle(color: Colors.white, fontSize: 16),
        decoration: const InputDecoration(
          border: InputBorder.none,
          hintText: 'Write a few words…',
          hintStyle: TextStyle(color: Colors.white38),
        ),
      ),
    );
  }

  Widget _languagePicker() {
    const languages = [('gu', 'ગુજરાતી'), ('hi', 'हिन्दी'), ('en', 'English')];
    return Wrap(
      spacing: 10,
      children: [
        for (final entry in languages)
          ChoiceChip(
            label: Text(entry.$2),
            selected: _language == entry.$1,
            onSelected: (_) => setState(() => _language = entry.$1),
            selectedColor: _pink.withValues(alpha: .35),
            backgroundColor: Colors.white.withValues(alpha: .08),
            labelStyle: const TextStyle(color: Colors.white),
            side: BorderSide(color: _cyan.withValues(alpha: .24)),
          ),
      ],
    );
  }

  Widget _companionPicker() {
    const companions = [
      ('23', 'assets/companions/companion_23_3d.png'),
      ('29', 'assets/companions/companion_29_3d.png'),
    ];
    return Row(
      children: [
        for (final item in companions)
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _companion = item.$1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                margin: const EdgeInsets.symmetric(horizontal: 7),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(
                    alpha: _companion == item.$1 ? .11 : .035,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: (_companion == item.$1
                            ? (item.$1 == '29' ? _pink : _cyan)
                            : Colors.white24)
                        .withValues(alpha: .65),
                  ),
                ),
                child: Column(
                  children: [
                    Image.asset(item.$2, height: 146, fit: BoxFit.contain),
                    Text(
                      item.$1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
