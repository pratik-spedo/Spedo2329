import 'package:flutter/material.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

enum SpedoComingSoonKind { imageStudio, videoStudio, teachAnything }

class SpedoComingSoonScreen extends StatelessWidget {
  final SpedoComingSoonKind kind;
  const SpedoComingSoonScreen({super.key, required this.kind});

  @override
  Widget build(BuildContext context) {
    final isImage = kind == SpedoComingSoonKind.imageStudio;
    final isVideo = kind == SpedoComingSoonKind.videoStudio;
    final isTeach = kind == SpedoComingSoonKind.teachAnything;
    final title = isImage
        ? 'Spedo Image Studio'
        : isVideo
            ? 'Spedo Video Studio'
            : 'Spedo Teach Anything';
    final subtitle = isImage
        ? 'Create and refine images with Spedo AI tools built for your ideas.'
        : isVideo
            ? 'Make standout reels with AI clip editing, smart transitions, and a creator flow built for your ideas.'
            : 'Learn anything through interactive visual lessons, step-by-step tutoring with 23 & 29, and playful quizzes.';
    final features = isImage
        ? const ['Text to Image', 'Smart Edits', 'Creative Styles']
        : isVideo
            ? const ['Auto Cut', 'AI Captions', 'Music Sync']
            : const [
                'Visual Explainers',
                'Live Doubt Solver',
                'Practice Quizzes'
              ];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        const PersonalBondAmbientBackground(),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(22, 27, 22, 25),
                decoration: BoxDecoration(
                  color: const Color(0xD9090B14),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: const Color(0x44FFFFFF)),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x22FF4DA6),
                        blurRadius: 32,
                        spreadRadius: 1),
                    BoxShadow(
                        color: Color(0x1A00D4FF),
                        blurRadius: 36,
                        spreadRadius: 1),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(99),
                        gradient: const LinearGradient(colors: [
                          Color(0x44FF4DA6),
                          Color(0x338B5CF6),
                          Color(0x3300D4FF)
                        ]),
                        border: Border.all(color: const Color(0x88FF4DA6)),
                        boxShadow: const [
                          BoxShadow(color: Color(0x44FF4DA6), blurRadius: 16)
                        ],
                      ),
                      child: const Text('✦  COMING SOON  ✦',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              letterSpacing: 1.3,
                              fontWeight: FontWeight.w900)),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFFFF4DA6),
                              Color(0xFFA855F7),
                              Color(0xFF00D4FF)
                            ]),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x66FF4DA6),
                              blurRadius: 34,
                              spreadRadius: 2),
                          BoxShadow(color: Color(0x4400D4FF), blurRadius: 38)
                        ],
                      ),
                      child: Icon(
                          isImage
                              ? Icons.image_rounded
                              : isVideo
                                  ? Icons.movie_creation_rounded
                                  : isTeach
                                      ? Icons.school_rounded
                                      : Icons.auto_awesome_rounded,
                          color: Colors.white,
                          size: 43),
                    ),
                    const SizedBox(height: 19),
                    Text(title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 25,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -.3)),
                    const SizedBox(height: 10),
                    Text(subtitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Color(0xFFB5B8C7),
                            fontSize: 14,
                            height: 1.55)),
                    const SizedBox(height: 22),
                    Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 9,
                        children: features
                            .map((feature) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 11, vertical: 8),
                                  decoration: BoxDecoration(
                                      color: const Color(0x66101420),
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                          color: const Color(0x557C72A8))),
                                  child: Text(feature,
                                      style: const TextStyle(
                                          color: Color(0xFFE8E5F2),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700)),
                                ))
                            .toList()),
                    const SizedBox(height: 23),
                    const Text(
                        'Built with 23 & 29 · Made for the Spedo community',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Color(0xFF898EA0),
                            fontSize: 11,
                            letterSpacing: .2)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
