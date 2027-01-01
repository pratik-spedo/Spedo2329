import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';
import 'package:spedo_ai/ui/home/brain_home_screen.dart';
import 'package:spedo_ai/ui/shared/spedo_coming_soon_screen.dart';

class SpedoSignedInShell extends StatefulWidget {
  const SpedoSignedInShell({super.key});

  @override
  State<SpedoSignedInShell> createState() => _SpedoSignedInShellState();
}

class _SpedoSignedInShellState extends State<SpedoSignedInShell> {
  int _selectedIndex = 0;

  static const _labels = [
    'Spedo AI',
    'Image Studio',
    'Video Studio',
    'Spedo Teach'
  ];
  static const _icons = [
    Icons.auto_awesome_rounded,
    Icons.image_rounded,
    Icons.movie_creation_rounded,
    Icons.school_rounded,
  ];

  final List<Widget?> _tabs = [
    const BrainHomeScreen(),
    null,
    null,
    null,
  ];

  Widget _createTab(int index) {
    switch (index) {
      case 1:
        return const SpedoComingSoonScreen(
          kind: SpedoComingSoonKind.imageStudio,
        );
      case 2:
        return const SpedoComingSoonScreen(
          kind: SpedoComingSoonKind.videoStudio,
        );
      case 3:
        return const SpedoComingSoonScreen(
          kind: SpedoComingSoonKind.teachAnything,
        );
      default:
        return const BrainHomeScreen();
    }
  }

  @override
  void dispose() {
    NativeBridgeService.setStudioDocked(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: IndexedStack(
        index: _selectedIndex,
        children: _tabs.map((tab) => tab ?? const SizedBox.shrink()).toList(),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Container(
          height: 68,
          decoration: BoxDecoration(
            color: const Color(0xE9080A14),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0x33FFFFFF)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x22FF4DA6), blurRadius: 24, spreadRadius: 1),
              BoxShadow(
                  color: Color(0x1A00D4FF), blurRadius: 28, spreadRadius: 1),
            ],
          ),
          child: Row(
            children: List.generate(_labels.length, (index) {
              final selected = _selectedIndex == index;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: selected,
                  label: _labels[index],
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      if (_selectedIndex == 0 && index != 0) {
                        unawaited(
                            context.read<SpedoProvider>().stopVoiceSession());
                      }
                      setState(() {
                        _tabs[index] ??= _createTab(index);
                        _selectedIndex = index;
                      });
                      NativeBridgeService.setStudioDocked(false);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      margin: const EdgeInsets.symmetric(
                          horizontal: 3, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(19),
                        gradient: selected
                            ? const LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: [
                                  Color(0x44FF4DA6),
                                  Color(0x338B5CF6),
                                  Color(0x3300D4FF),
                                ],
                              )
                            : null,
                        border: Border.all(
                          color: selected
                              ? const Color(0x66FF4DA6)
                              : Colors.transparent,
                        ),
                        boxShadow: selected
                            ? const [
                                BoxShadow(
                                    color: Color(0x33FF4DA6), blurRadius: 14),
                                BoxShadow(
                                    color: Color(0x2200D4FF), blurRadius: 16),
                              ]
                            : null,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _icons[index],
                            size: 20,
                            color: selected
                                ? const Color(0xFFFF74B8)
                                : const Color(0xFF8B91A5),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _labels[index],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : const Color(0xFFA7ABBA),
                              fontSize: 9.5,
                              fontWeight:
                                  selected ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
