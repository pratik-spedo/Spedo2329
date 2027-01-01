import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/emotion_engine/companion_emotion_engine.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/core/utils/app_logger.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/ai_brain_service.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';
import 'package:spedo_ai/ui/settings/settings_screen.dart';
import 'package:spedo_ai/ui/remote/tv_remote_screen.dart';
import 'package:spedo_ai/ui/widgets/app_drawer.dart';
import 'package:spedo_ai/ui/voice_pool/voice_pool_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class BrainHomeScreen extends StatefulWidget {
  const BrainHomeScreen({super.key});

  @override
  State<BrainHomeScreen> createState() => _BrainHomeScreenState();
}

class _BrainHomeScreenState extends State<BrainHomeScreen>
    with WidgetsBindingObserver {
  late final WebViewController _brainController;
  late final WebViewController _companionController;
  final TextEditingController _inputController = TextEditingController();
  String? _pendingImagePath;
  final List<PlatformFile> _pendingFiles = [];

  String _loadedCompanionId = '';
  String _lastBrainState = '';
  String _manualBrainMode = 'idle';
  String _lastEmotion = '';
  String _lastAccent = '';
  bool _brainReady = false;
  bool _companionReady = false;
  bool _updateDialogShown = false;
  Timer? _typingIdleTimer;

  static const List<Map<String, Object>> _brainThemes = [
    {'id': 'idle', 'label': 'Ready', 'color': 0xFF00E5FF},
    {'id': 'listening', 'label': 'Listening', 'color': 0xFF00FFC6},
    {'id': 'thinking', 'label': 'Thinking', 'color': 0xFF2979FF},
    {'id': 'working', 'label': 'Working', 'color': 0xFFFF1744},
    {'id': 'speaking', 'label': 'Speaking', 'color': 0xFF8C9EFF},
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _brainController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            _brainReady = true;
            _pushBrainJsState();
          },
          onWebResourceError: (err) {
            AppLogger.error(
              'BrainWebView',
              'Web resource error: ${err.description}',
            );
          },
        ),
      )
      ..loadFlutterAsset('assets/brain/mobile_brain.html');

    _companionController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            _companionReady = true;
            _pushCompanionJsEmotion();
          },
          onWebResourceError: (err) {
            AppLogger.error(
              'CompanionWebView',
              'Web resource error: ${err.description}',
            );
          },
        ),
      );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncCompanionAsset(context.read<SpedoProvider>().activeCompanionId);
      _checkForceUpdateDialog();
    });
  }

  Future<void> _safeEvalJs(
      WebViewController ctrl, String js, String tag) async {
    try {
      await ctrl.runJavaScript(js);
    } catch (e, st) {
      AppLogger.error(tag, 'JS eval failed: $js', e, st);
    }
  }

  void _pushBrainJsState() {
    if (!_brainReady || !mounted) return;
    final provider = context.read<SpedoProvider>();
    _lastAccent = provider.activeAccentHex;
    _lastBrainState = provider.brainState;
    _manualBrainMode = provider.brainState;
    _safeEvalJs(
      _brainController,
      "window.setAccentTheme && window.setAccentTheme('${provider.activeAccentHex}');",
      'BrainWebView',
    );
    _safeEvalJs(
      _brainController,
      "window.setBrainState && window.setBrainState('${provider.brainState}');",
      'BrainWebView',
    );
  }

  void _setBrainModeManual(String mode) {
    HapticFeedback.selectionClick();
    setState(() => _manualBrainMode = mode);
    if (_brainReady) {
      _safeEvalJs(
        _brainController,
        "window.setBrainState && window.setBrainState('$mode');",
        'BrainModeSwitch',
      );
    }
  }

  void _triggerBrainPulse() {
    HapticFeedback.mediumImpact();
    if (_brainReady) {
      _safeEvalJs(
        _brainController,
        'window.pulseBrain && window.pulseBrain();',
        'BrainPulse',
      );
    }
  }

  void _pushCompanionJsEmotion() {
    if (!_companionReady || !mounted) return;
    final snap = context.read<CompanionEmotionEngine>().snapshot;
    _lastEmotion = snap.emotion.jsKey;
    _safeEvalJs(
      _companionController,
      "window.setEmotion && window.setEmotion('${snap.emotion.jsKey}');",
      'CompanionWebView',
    );
  }

  void _syncCompanionAsset(String companionId) {
    if (_loadedCompanionId == companionId) return;
    _loadedCompanionId = companionId;
    _companionReady = false;
    final asset = companionId == '29'
        ? 'assets/companions/companion_29.html'
        : 'assets/companions/companion_23.html';
    _companionController.loadFlutterAsset(asset);
  }

  void _checkForceUpdateDialog() {
    if (_updateDialogShown || !mounted) return;
    final update = context.read<SpedoProvider>().updateInfo;
    if (!update.hasUpdate) return;
    _updateDialogShown = true;
    final lang = context.read<SpedoProvider>().languageCode;
    showDialog<void>(
      context: context,
      barrierDismissible: !update.forceUpdate,
      builder: (ctx) => PopScope(
        canPop: !update.forceUpdate,
        child: AlertDialog(
          backgroundColor: const Color(0xFF0B1024),
          title: Text(AppStrings.t(lang, 'update_required')),
          content: Text(
            'Version ${update.latestVersion} is ready at ${update.downloadUrl}.',
          ),
          actions: [
            if (!update.forceUpdate)
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Later'),
              ),
            FilledButton(
              onPressed: () async {
                try {
                  final uri = Uri.parse(update.downloadUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } else {
                    AppLogger.error(
                      'UpdateDialog',
                      'Cannot launch ${update.downloadUrl}',
                    );
                  }
                } catch (e, st) {
                  AppLogger.error('UpdateDialog', 'launchUrl failed', e, st);
                }
              },
              child: Text(AppStrings.t(lang, 'download_now')),
            ),
          ],
        ),
      ),
    );
  }

  void _onInputChanged(String value) {
    _typingIdleTimer?.cancel();
    if (value.trim().isNotEmpty) {
      if (_manualBrainMode != 'listening') {
        _setBrainModeManual('listening');
      }
      _typingIdleTimer = Timer(const Duration(seconds: 2), () {
        if (mounted &&
            !context.read<SpedoProvider>().isBusy &&
            _manualBrainMode == 'listening') {
          _setBrainModeManual('idle');
        }
      });
    } else if (_manualBrainMode == 'listening') {
      _setBrainModeManual('idle');
    }
  }

  Future<void> _submitQuery([String? overrideText]) async {
    final text = (overrideText ?? _inputController.text).trim();
    final imagePath = _pendingImagePath;
    final files = List<PlatformFile>.from(_pendingFiles);
    final submittedText = text.isEmpty && imagePath != null
        ? 'Please improve this image naturally while preserving its subject.'
        : text.isEmpty && files.isNotEmpty
            ? 'Please review the attached files and explain what you find.'
            : text;
    if (submittedText.isEmpty) return;
    final provider = context.read<SpedoProvider>();
    if (provider.isBusy) return;
    HapticFeedback.lightImpact();
    _typingIdleTimer?.cancel();
    if (overrideText == null) {
      _inputController.clear();
      if ((imagePath != null || files.isNotEmpty) && mounted) {
        setState(() {
          _pendingImagePath = null;
          _pendingFiles.clear();
        });
      }
    }

    setState(() => _manualBrainMode = 'thinking');
    if (_brainReady) {
      final encodedInput = jsonEncode(submittedText);
      await _safeEvalJs(
        _brainController,
        'window.launchInputPacket && window.launchInputPacket($encodedInput);',
        'SubmitQueryInputPacket',
      );
    }

    if (!mounted) return;
    try {
      if (imagePath != null) {
        await provider.sendImageMessage(submittedText, imagePath: imagePath);
      } else {
        final attachments = <AiFileAttachment>[];
        for (final file in files) {
          final bytes = file.bytes ??
              (file.path == null ? null : await File(file.path!).readAsBytes());
          if (bytes == null) {
            throw StateError('Could not read ${file.name}');
          }
          attachments.add(
            AiFileAttachment(
              name: file.name,
              mimeType: _mimeTypeForAttachment(file.name),
              bytes: bytes,
            ),
          );
        }
        await provider.sendMessage(submittedText, attachments: attachments);
      }
      if (!mounted) return;
      final reply = provider.latestReplyBanner;
      if (_brainReady && reply.isNotEmpty) {
        setState(() => _manualBrainMode = 'speaking');
        final encodedReply = jsonEncode(reply);
        await _safeEvalJs(
          _brainController,
          'window.launchOutputPacket && window.launchOutputPacket($encodedReply);',
          'SubmitQueryOutputPacket',
        );
      }
    } catch (e, st) {
      AppLogger.error('SubmitQuery', 'sendMessage failed', e, st);
      if (mounted) {
        setState(() => _manualBrainMode = 'idle');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Command failed. Please try again.')),
        );
      }
    }
  }

  Future<void> _pickChatImage() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1536,
        imageQuality: 88,
      );
      if (picked != null && mounted) {
        setState(() {
          _pendingImagePath = picked.path;
          _pendingFiles.clear();
        });
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo gallery ખોલી શકાઈ નથી.')),
      );
    }
  }

  static const Set<String> _textAttachmentExtensions = {
    'txt',
    'md',
    'csv',
    'json',
    'xml',
    'yaml',
    'yml',
    'log',
    'ini',
    'toml',
    'dart',
    'js',
    'ts',
    'jsx',
    'tsx',
    'py',
    'java',
    'kt',
    'swift',
    'c',
    'h',
    'cpp',
    'hpp',
    'cs',
    'go',
    'rs',
    'php',
    'html',
    'css',
    'sql',
    'sh',
    'bash',
    'gradle',
    'properties',
    'vue',
    'svelte',
    'rb',
    'ipynb',
  };
  static const Set<String> _binaryAttachmentExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'mp4',
    'mov',
    'm4v',
    'webm',
    'pdf',
  };
  static const int _maxAttachmentCount = 4;
  static const int _maxTextFileBytes = 120 * 1024;
  static const int _maxTextTotalBytes = 300 * 1024;
  static const int _maxBinaryTotalBytes = 4 * 1024 * 1024;

  String _extensionOf(String name) =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';

  String _mimeTypeForAttachment(String name) {
    switch (_extensionOf(name)) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'pdf':
        return 'application/pdf';
      case 'json':
        return 'application/json';
      case 'xml':
        return 'application/xml';
      case 'js':
      case 'jsx':
      case 'ts':
      case 'tsx':
        return 'application/javascript';
      case 'yaml':
      case 'yml':
        return 'application/x-yaml';
      default:
        return 'text/plain';
    }
  }

  Future<void> _pickChatFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
        withData: false,
      );
      if (result == null || !mounted) return;

      final accepted = <PlatformFile>[];
      var binaryBytes = _pendingFiles
          .where((file) =>
              _binaryAttachmentExtensions.contains(_extensionOf(file.name)))
          .fold<int>(0, (total, file) => total + file.size);
      var textBytes = _pendingFiles
          .where((file) =>
              _textAttachmentExtensions.contains(_extensionOf(file.name)))
          .fold<int>(0, (total, file) => total + file.size);
      var message = '';
      for (final file in result.files) {
        final extension = _extensionOf(file.name);
        final isText = _textAttachmentExtensions.contains(extension);
        final isBinary = _binaryAttachmentExtensions.contains(extension);
        if (!isText && !isBinary) {
          message = 'આ file type સપોર્ટેડ નથી: ${file.name}';
          continue;
        }
        if (accepted.length + _pendingFiles.length >= _maxAttachmentCount) {
          message = 'એક message માં વધુમાં વધુ 4 files મોકલી શકાય.';
          break;
        }
        if (isText && file.size > _maxTextFileBytes) {
          message = 'Text/code file 120 KB કરતાં નાની હોવી જોઈએ: ${file.name}';
          continue;
        }
        if (isText && textBytes + file.size > _maxTextTotalBytes) {
          message = 'Text/code files નો કુલ size 300 KB સુધી રાખો.';
          continue;
        }
        if (isBinary && binaryBytes + file.size > _maxBinaryTotalBytes) {
          message = 'Image/video/PDF files નો કુલ size 4 MB સુધી રાખો.';
          continue;
        }
        if (isBinary) binaryBytes += file.size;
        if (isText) textBytes += file.size;
        accepted.add(file);
      }
      if (mounted) {
        setState(() {
          _pendingImagePath = null;
          _pendingFiles.addAll(accepted);
        });
        if (message.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File પસંદ કરી શકાઈ નથી.')),
      );
    }
  }

  void _showChatSheet(BuildContext context, Color accent) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF070B1A),
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: accent.withValues(alpha: 0.35)),
      ),
      builder: (ctx) {
        final messages = ctx.watch<SpedoProvider>().messages;
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.62,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFFFDE047),
                      accent,
                      const Color(0xFF38BDF8),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: messages.isEmpty
                    ? Center(
                        child: Text(
                          'SPEDO AI • Ready for your command',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: messages.length,
                        itemBuilder: (_, i) {
                          final m = messages[i];
                          final isUser = m.role == 'user';
                          return Align(
                            alignment: isUser
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 5),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isUser
                                    ? const Color(0xFF2563EB)
                                    : const Color(0xFF0F172A),
                                border: Border.all(
                                  color: isUser
                                      ? const Color(0xFF7DD3FC)
                                          .withValues(alpha: 0.5)
                                      : accent.withValues(alpha: 0.35),
                                ),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (m.imagePath != null &&
                                      File(m.imagePath!).existsSync()) ...[
                                    GestureDetector(
                                      onTap: isUser
                                          ? null
                                          : () {
                                              setState(() => _pendingImagePath =
                                                  m.imagePath);
                                              Navigator.pop(ctx);
                                            },
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.file(
                                          File(m.imagePath!),
                                          width: 220,
                                          height: 170,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    ),
                                    if (m.text.isNotEmpty)
                                      const SizedBox(height: 8),
                                  ],
                                  if (m.text.isNotEmpty)
                                    Text(
                                      m.text,
                                      style:
                                          const TextStyle(color: Colors.white),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<SpedoProvider>().syncOverlayOnResume();
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      final provider = context.read<SpedoProvider>();
      final liveIsActive = provider.isAnyLiveActive ||
          provider.isSpedoLiveActive ||
          provider.isGeminiLiveConnecting;
      if (!liveIsActive) unawaited(provider.stopVoiceSession());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _typingIdleTimer?.cancel();
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final emotionEngine = context.watch<CompanionEmotionEngine>();
    final lang = provider.languageCode;
    final snap = emotionEngine.snapshot;
    final is29 = provider.activeCompanion == CompanionType.c29;
    final accent = is29 ? const Color(0xFFF9A8D4) : const Color(0xFF7DD3FC);

    _syncCompanionAsset(provider.activeCompanionId);

    if (_brainReady && _lastAccent != provider.activeAccentHex) {
      _lastAccent = provider.activeAccentHex;
      _safeEvalJs(
        _brainController,
        "window.setAccentTheme && window.setAccentTheme('${provider.activeAccentHex}');",
        'BrainWebView',
      );
    }

    if (_brainReady && _lastBrainState != provider.brainState) {
      _lastBrainState = provider.brainState;
      _manualBrainMode = provider.brainState;
      _safeEvalJs(
        _brainController,
        "window.setBrainState && window.setBrainState('${provider.brainState}');",
        'BrainWebView',
      );
    }

    if (_companionReady && _lastEmotion != snap.emotion.jsKey) {
      _lastEmotion = snap.emotion.jsKey;
      _safeEvalJs(
        _companionController,
        "window.setEmotion && window.setEmotion('${snap.emotion.jsKey}');",
        'CompanionWebView',
      );
    }

    if (provider.updateInfo.hasUpdate && !_updateDialogShown) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _checkForceUpdateDialog());
    }

    final topInset = MediaQuery.of(context).padding.top;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compactHeader = screenWidth < 420;
    final showChatButton = screenWidth >= 350;

    return Scaffold(
      drawer: const AppDrawer(),
      backgroundColor: const Color(0xFF04060F),
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          // 1. Fullscreen 3D Neural Brain + Flying Data Packet Layer
          Positioned.fill(
            child: WebViewWidget(controller: _brainController),
          ),

          // 2. Top Neon HUD Header
          SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compactHeader ? 8 : 12,
                vertical: 8,
              ),
              child: Row(
                children: [
                  Builder(
                    builder: (ctx) => _GlassIconBtn(
                      icon: Icons.menu_rounded,
                      accent: accent,
                      onTap: () => Scaffold.of(ctx).openDrawer(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () => provider.triggerSingleVoiceCommand(),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: compactHeader ? 8 : 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B1024).withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: provider.isListeningVoice
                              ? const Color(0xFF4ADE80)
                              : accent.withValues(alpha: 0.45),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.2),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: provider.isListeningVoice
                                  ? const Color(0xFFFDE047)
                                  : const Color(0xFF4ADE80),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0xFF4ADE80),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Text(
                            'SPEDO ',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
                              letterSpacing: 1.1,
                            ),
                          ),
                          ShaderMask(
                            shaderCallback: (bounds) => const LinearGradient(
                              colors: [
                                Color(0xFF38BDF8),
                                Color(0xFF818CF8),
                                Color(0xFFF472B6),
                              ],
                            ).createShader(bounds),
                            child: const Text(
                              'AI',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 13,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (!compactHeader)
                            Text(
                              is29 ? '29' : '23',
                              style: TextStyle(
                                color: accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Semantics(
                    button: true,
                    label: 'AI API Pool settings',
                    child: Tooltip(
                      message: 'AI API Pool · Chat + Live Voice',
                      child: GestureDetector(
                        onTap: () {
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => const VoicePoolScreen(),
                            ),
                          );
                        },
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: compactHeader ? 8 : 11,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            color:
                                const Color(0xFF0B1024).withValues(alpha: 0.82),
                            border: Border.all(
                              color: const Color(0xFF38BDF8)
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.key_rounded,
                                  size: 14, color: Color(0xFF7DD3FC)),
                              const SizedBox(width: 4),
                              Text(
                                compactHeader ? 'API' : 'AI API POOL',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Semantics(
                    button: true,
                    label: 'TV remote',
                    child: Tooltip(
                      message: 'Bluetooth TV Remote',
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          _GlassIconBtn(
                            icon: Icons.tv_rounded,
                            accent: provider.tvRemoteService.isConnected
                                ? const Color(0xFF22D3EE)
                                : accent,
                            onTap: () {
                              Navigator.push<void>(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const TvRemoteScreen(),
                                ),
                              );
                            },
                          ),
                          if (provider.tvRemoteService.isConnected)
                            const Positioned(
                              right: 2,
                              top: 2,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Color(0xFF22D3EE),
                                  shape: BoxShape.circle,
                                ),
                                child: SizedBox(width: 8, height: 8),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Semantics(
                    button: true,
                    label: 'Spedo Live Voice Chat using Gemini Live',
                    child: Tooltip(
                      message: 'Spedo Live Voice Chat · Gemini Live',
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          provider.toggleGeminiLiveConversation();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          padding: EdgeInsets.symmetric(
                            horizontal: compactHeader ? 7 : 9,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            gradient: provider.isGeminiLiveActive
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF8B5CF6),
                                      Color(0xFF38BDF8),
                                    ],
                                  )
                                : null,
                            color: provider.isGeminiLiveActive
                                ? null
                                : const Color(0xFF0B1024)
                                    .withValues(alpha: 0.82),
                            border: Border.all(
                              color: provider.isGeminiLiveActive
                                  ? Colors.white.withValues(alpha: 0.75)
                                  : const Color(0xFF8B5CF6)
                                      .withValues(alpha: 0.7),
                            ),
                            boxShadow: provider.isGeminiLiveActive
                                ? [
                                    BoxShadow(
                                      color: const Color(0xFF8B5CF6)
                                          .withValues(alpha: 0.4),
                                      blurRadius: 12,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                provider.isGeminiLiveActive
                                    ? Icons.graphic_eq_rounded
                                    : Icons.auto_awesome_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                provider.isGeminiLiveConnecting
                                    ? '...'
                                    : compactHeader
                                        ? provider.isGeminiLiveActive
                                            ? 'S ON'
                                            : 'S'
                                        : provider.isGeminiLiveActive
                                            ? 'S LIVE ON'
                                            : 'SPEDO LIVE',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showChatButton) ...[
                    const SizedBox(width: 8),
                    _GlassIconBtn(
                      icon: Icons.forum_rounded,
                      accent: accent,
                      onTap: () => _showChatSheet(context, accent),
                    ),
                  ],
                  const SizedBox(width: 8),
                  _GlassIconBtn(
                    icon: Icons.settings_rounded,
                    accent: accent,
                    onTap: () {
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
          ),

          // 3. Holographic Reply Banner (Output Packet Destination)
          if (provider.latestReplyBanner.isNotEmpty)
            Positioned(
              top: topInset + 64,
              left: 14,
              right: 14,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 280),
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A1024).withValues(alpha: 0.90),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: accent.withValues(alpha: 0.55)),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.25),
                      blurRadius: 18,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        provider.latestReplyBanner,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: accent,
                      ),
                      onPressed: () => provider.dismissReplyBanner(),
                    ),
                  ],
                ),
              ),
            ),

          // 4. Live In-App Companion 23 / 29 (Hidden when Overlay is ON or keyboard is open to prevent duplicates)
          if (!provider.overlayEnabled &&
              MediaQuery.of(context).viewInsets.bottom == 0)
            Positioned(
              right: 10,
              bottom: 228,
              width: 130,
              height: 130,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => provider.triggerSingleVoiceCommand(),
                onDoubleTap: () {
                  emotionEngine.triggerEmotion(
                    CompanionEmotion.celebrating,
                    reason: 'user_double_tap',
                    revertAfter: const Duration(seconds: 2),
                  );
                },
                child: IgnorePointer(
                  child: WebViewWidget(controller: _companionController),
                ),
              ),
            ),

          // 5. Brain Color Themes + Bottom Dock + Command Bar
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      const Color(0xFF04060F).withValues(alpha: 0.96),
                    ],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Brain Theme & Color Mode Strip + Shockwave Pulse
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ..._brainThemes.map((theme) {
                            final id = theme['id'] as String;
                            final label = theme['label'] as String;
                            final color = Color(theme['color'] as int);
                            final isSelected = _manualBrainMode == id;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: GestureDetector(
                                onTap: () => _setBrainModeManual(id),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(999),
                                    color: isSelected
                                        ? color.withValues(alpha: 0.22)
                                        : Colors.white.withValues(alpha: 0.05),
                                    border: Border.all(
                                      color: isSelected
                                          ? color
                                          : color.withValues(alpha: 0.30),
                                      width: isSelected ? 1.3 : 0.9,
                                    ),
                                    boxShadow: isSelected
                                        ? [
                                            BoxShadow(
                                              color:
                                                  color.withValues(alpha: 0.38),
                                              blurRadius: 10,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 11,
                                      fontWeight: isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                          GestureDetector(
                            onTap: _triggerBrainPulse,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                color: const Color(0xFFE040FB)
                                    .withValues(alpha: 0.16),
                                border: Border.all(
                                  color: const Color(0xFFE040FB)
                                      .withValues(alpha: 0.55),
                                ),
                              ),
                              child: const Text(
                                '⚡ Pulse',
                                style: TextStyle(
                                  color: Color(0xFFE040FB),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 1.5,
                      margin: const EdgeInsets.only(bottom: 9),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            Color(0xFFFDE047),
                            Color(0xFFF472B6),
                            Color(0xFF38BDF8),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    if (_pendingFiles.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: _pendingFiles.map((file) {
                            final extension = _extensionOf(file.name);
                            final isImage = const {
                              'jpg',
                              'jpeg',
                              'png',
                              'webp',
                              'gif'
                            }.contains(extension);
                            return InputChip(
                              avatar: Icon(
                                isImage
                                    ? Icons.image_outlined
                                    : extension == 'pdf'
                                        ? Icons.picture_as_pdf_outlined
                                        : extension == 'mp4' ||
                                                extension == 'mov' ||
                                                extension == 'm4v' ||
                                                extension == 'webm'
                                            ? Icons.movie_outlined
                                            : Icons.description_outlined,
                                size: 18,
                                color: accent,
                              ),
                              label: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 175),
                                child: Text(
                                  file.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                              deleteIconColor: Colors.white70,
                              onDeleted: () =>
                                  setState(() => _pendingFiles.remove(file)),
                              backgroundColor: const Color(0xFF101A31),
                              side: BorderSide(
                                  color: accent.withValues(alpha: 0.3)),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                    if (_pendingImagePath != null) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.file(
                                  File(_pendingImagePath!),
                                  width: 72,
                                  height: 58,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: GestureDetector(
                                  onTap: () =>
                                      setState(() => _pendingImagePath = null),
                                  child: const CircleAvatar(
                                    radius: 11,
                                    backgroundColor: Colors.black87,
                                    child: Icon(Icons.close,
                                        size: 14, color: Colors.white),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF0C1328)
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(26),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.45),
                              ),
                            ),
                            child: TextField(
                              controller: _inputController,
                              style: const TextStyle(color: Colors.white),
                              textInputAction: TextInputAction.send,
                              onChanged: _onInputChanged,
                              onSubmitted: (_) => _submitQuery(),
                              decoration: InputDecoration(
                                hintText: AppStrings.t(lang, 'ask_placeholder'),
                                hintStyle: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.48),
                                  fontSize: 13,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 12,
                                ),
                                border: InputBorder.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Choose a photo to edit',
                          onPressed: provider.isBusy ? null : _pickChatImage,
                          icon: Icon(Icons.add_photo_alternate_outlined,
                              color: accent),
                        ),
                        IconButton(
                          tooltip: 'Attach files for AI',
                          onPressed: provider.isBusy ? null : _pickChatFiles,
                          icon: Icon(Icons.attach_file, color: accent),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: provider.isListeningVoice
                                ? const Color(0xFF22C55E)
                                    .withValues(alpha: 0.25)
                                : const Color(0xFF0F1B33),
                            border: Border.all(
                              color: provider.isListeningVoice
                                  ? const Color(0xFF22C55E)
                                  : accent.withValues(alpha: 0.55),
                            ),
                          ),
                          child: IconButton(
                            onPressed: () {
                              HapticFeedback.mediumImpact();
                              provider.triggerSingleVoiceCommand();
                            },
                            icon: Icon(
                              provider.isListeningVoice
                                  ? Icons.graphic_eq_rounded
                                  : Icons.mic_rounded,
                              color: provider.isListeningVoice
                                  ? const Color(0xFF22C55E)
                                  : accent,
                              size: 20,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: is29
                                  ? const [
                                      Color(0xFFF472B6),
                                      Color(0xFFA855F7),
                                    ]
                                  : const [
                                      Color(0xFF38BDF8),
                                      Color(0xFF2563EB),
                                    ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.45),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child: IconButton(
                            onPressed: provider.isBusy ? null : _submitQuery,
                            icon: provider.isBusy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.send_rounded,
                                    color: Colors.white,
                                  ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      'Spedo AI can make mistakes. Please verify important information.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFF8991A6),
                        fontSize: 10,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 6. Live Spedo Control Announcement Banner (Instant Push from Pratik's Admin App)
          if (provider.activeAnnouncement.isNotEmpty &&
              provider.latestReplyBanner.isEmpty)
            Positioned(
              top: topInset + 64,
              left: 14,
              right: 14,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFF0EA5E9).withValues(alpha: 0.28),
                      const Color(0xFF6366F1).withValues(alpha: 0.28),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.65),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.campaign_rounded,
                      color: Color(0xFF38BDF8),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        provider.activeAnnouncement,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.white70,
                      ),
                      onPressed: () => provider.dismissAnnouncement(),
                    ),
                  ],
                ),
              ),
            ),

          // 7. Remote Maintenance Mode Shield (Controlled from Spedo Control App)
          if (provider.updateInfo.maintenanceMode)
            Positioned.fill(
              child: Container(
                color: const Color(0xFF04060F).withValues(alpha: 0.96),
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.build_circle_rounded,
                      color: Color(0xFF38BDF8),
                      size: 64,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'SPEDO AI UPDATE IN PROGRESS',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      provider.updateInfo.announcement.isNotEmpty
                          ? provider.updateInfo.announcement
                          : 'Spedo AI is upgrading right now. Please check back in a few minutes.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GlassIconBtn extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  const _GlassIconBtn({
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF0B1024).withValues(alpha: 0.8),
          border: Border.all(color: accent.withValues(alpha: 0.4)),
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}
