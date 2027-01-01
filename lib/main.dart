import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/emotion_engine/companion_emotion_engine.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/ai_brain_service.dart';
import 'package:spedo_ai/services/firebase_service.dart';
import 'package:spedo_ai/services/iot_nodemcu_service.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';
import 'package:spedo_ai/services/voice_service.dart';
import 'package:spedo_ai/ui/auth/login_screen.dart';
import 'package:spedo_ai/ui/home/spedo_signed_in_shell.dart';
import 'package:spedo_ai/ui/setup/first_launch_setup_screen.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final nativeBridge = NativeBridgeService();
  final firebaseService = FirebaseService();
  await firebaseService.initializeSafely();

  final iotService = IotNodeMcuService();
  final voiceService = VoiceService(nativeBridge: nativeBridge);
  final aiBrainService = AiBrainService(
    nativeBridge: nativeBridge,
    iotService: iotService,
  );
  final emotionEngine = CompanionEmotionEngine(nativeBridge: nativeBridge);

  final spedoProvider = SpedoProvider(
    nativeBridge: nativeBridge,
    firebaseService: firebaseService,
    iotService: iotService,
    voiceService: voiceService,
    aiBrainService: aiBrainService,
    emotionEngine: emotionEngine,
  );
  await spedoProvider.initialize();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<CompanionEmotionEngine>.value(
          value: emotionEngine,
        ),
        ChangeNotifierProvider<SpedoProvider>.value(value: spedoProvider),
      ],
      child: const SpedoAiApp(),
    ),
  );
}

class SpedoAiApp extends StatelessWidget {
  const SpedoAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    final isLoggedIn = context.select<SpedoProvider, bool>((p) => p.isLoggedIn);

    return MaterialApp(
      title: 'Spedo AI',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF04060F),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF38BDF8),
          brightness: Brightness.dark,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF0B1326),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      home: isLoggedIn
          ? FirstLaunchSetupGate(
              child: PersonalBondOnboardingGate(
                child: const SpedoSignedInShell(),
              ),
            )
          : const LoginScreen(),
    );
  }
}
