import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/creator_studio_service.dart';
import 'package:url_launcher/url_launcher.dart';

class CreatorStudioScreen extends StatefulWidget {
  final int initialTab;
  final String initialPrompt;

  const CreatorStudioScreen({
    super.key,
    this.initialTab = 0,
    this.initialPrompt = '',
  });

  @override
  State<CreatorStudioScreen> createState() => _CreatorStudioScreenState();
}

class _CreatorStudioScreenState extends State<CreatorStudioScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );
  final TextEditingController _promptCtrl = TextEditingController();
  final CreatorStudioService _studio = const CreatorStudioService();

  String _selectedStyle = 'Cinematic';
  String _selectedMotion = 'Drone Flyover';
  int _ratioIndex = 0;

  bool _enhancing = false;
  bool _generating = false;
  String _statusMsg = '';
  GeneratedImageResult? _currentImage;
  final List<GeneratedImageResult> _sessionImages = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialPrompt.trim().isNotEmpty) {
      _promptCtrl.text = widget.initialPrompt.trim();
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _enhancePrompt({required String mediaType}) async {
    final raw = _promptCtrl.text.trim();
    if (raw.isEmpty) {
      _showSnack(_t('Please write a short idea first!', 'પહેલાં તમારો આઇડિયા લખો!', 'पहले अपना आइडिया लिखिए!'));
      return;
    }
    final provider = context.read<SpedoProvider>();
    final ratio = CreatorStudioService.aspectRatios[_ratioIndex]['label'] as String;
    setState(() {
      _enhancing = true;
      _statusMsg = _t('Enhancing prompt...', 'પ્રોમ્પ્ટ વધુ શાનદાર બનાવી રહ્યા છીએ...', 'प्रॉम्प्ट बेहतर बनाया जा रहा है...');
    });
    unawaited(
      provider.emotionEngine.triggerEmotion(
        CompanionEmotion.thinking,
        reason: 'enhance_prompt',
      ),
    );
    final enhanced = await _studio.enhancePrompt(
      idea: raw,
      mediaType: mediaType,
      style: mediaType == 'video' ? '$_selectedStyle, $_selectedMotion' : _selectedStyle,
      aspectRatio: ratio,
      authToken: provider.firebaseService.accessToken,
    );
    if (!mounted) return;
    setState(() {
      _enhancing = false;
      _statusMsg = '';
      if (enhanced.isNotEmpty) {
        _promptCtrl.text = enhanced;
      }
    });
    unawaited(
      provider.emotionEngine.triggerEmotion(
        CompanionEmotion.happy,
        reason: 'prompt_ready',
        revertAfter: const Duration(milliseconds: 1800),
      ),
    );
  }

  Future<void> _generateImage() async {
    final raw = _promptCtrl.text.trim();
    if (raw.isEmpty) {
      _showSnack(_t('Type what image you want to create!', 'તમારે કેવી ઈમેજ બનાવવી છે તે લખો!', 'आपको कैसी इमेज बनानी है वह लिखें!'));
      return;
    }
    FocusScope.of(context).unfocus();
    final provider = context.read<SpedoProvider>();
    final ratioObj = CreatorStudioService.aspectRatios[_ratioIndex];
    final ratio = ratioObj['label'] as String;
    final w = ratioObj['w'] as int;
    final h = ratioObj['h'] as int;

    setState(() {
      _generating = true;
      _statusMsg = _t('Creating your image...', 'તમારી ઈમેજ બની રહી છે...', 'आपकी इमेज बनाई जा रही है...');
    });
    unawaited(
      provider.emotionEngine.triggerEmotion(
        CompanionEmotion.advanceSearch,
        reason: 'generating_image',
        lockTask: true,
      ),
    );

    final result = await _studio.generateImage(
      prompt: raw,
      style: _selectedStyle,
      aspectRatio: ratio,
      width: w,
      height: h,
      authToken: provider.firebaseService.accessToken,
    );
    if (!mounted) return;
    setState(() {
      _generating = false;
      _statusMsg = '';
      if (result != null) {
        _currentImage = result;
        _sessionImages.insert(0, result);
        if (_sessionImages.length > 8) _sessionImages.removeLast();
      }
    });

    if (result != null) {
      unawaited(
        provider.emotionEngine.triggerEmotion(
          CompanionEmotion.celebrating,
          reason: 'image_ready',
          revertAfter: const Duration(milliseconds: 2600),
        ),
      );
    } else {
      unawaited(provider.emotionEngine.triggerEmotion(CompanionEmotion.normal));
      _showSnack(
        _t(
          'Could not generate right now. Check internet or try one of the Top 10 tools.',
          'અત્યારે ઈમેજ ન બની શકી — ઇન્ટરનેટ ચેક કરો અથવા Top 10 ટૂલ ખોલો.',
          'अभी इमेज नहीं बन पाई — इंटरनेट चेक करें या Top 10 टूल खोलें।',
        ),
      );
    }
  }

  Future<void> _saveCurrentImage() async {
    final img = _currentImage;
    if (img == null) return;
    final ext = img.mimeType.contains('png') ? 'png' : 'jpg';
    final ok = await context.read<SpedoProvider>().nativeBridge.saveImageToGallery(
          img.bytes,
          fileName: 'spedo_art_${DateTime.now().millisecondsSinceEpoch}.$ext',
          mimeType: img.mimeType,
        );
    if (!mounted) return;
    _showSnack(
      ok
          ? _t('Saved to Pictures/Spedo AI!', 'ગૅલેરી (Pictures/Spedo AI) માં સેવ થઈ ગઈ!', 'गैलरी (Pictures/Spedo AI) में सेव हो गई!')
          : _t('Save failed on this device.', 'ફોનમાં સેવ થઈ શકી નથી.', 'सेव नहीं हो पाई।'),
    );
  }

  Future<void> _copyAndLaunch(CreatorTool tool, {required bool isVideo}) async {
    final raw = _promptCtrl.text.trim();
    final ratio = CreatorStudioService.aspectRatios[_ratioIndex]['label'] as String;
    final finalPrompt = raw.isEmpty
        ? ''
        : isVideo
            ? '$raw | $_selectedStyle | $_selectedMotion | $ratio'
            : '$raw | $_selectedStyle | $ratio';
    if (finalPrompt.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: finalPrompt));
      if (mounted) {
        _showSnack(
          _t(
            'Prompt copied! Opening ${tool.name}...',
            'પ્રોમ્પ્ટ કોપી થઈ ગયો! ${tool.name} ખૂલી રહ્યું છે...',
            'प्रॉम्प्ट कॉपी हो गया! ${tool.name} खुल रहा है...',
          ),
        );
      }
    }
    final uri = Uri.parse(tool.url);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        _showSnack(_t('Could not open ${tool.name}.', '${tool.name} ખૂલી શક્યું નથી.', '${tool.name} नहीं खुल सका।'));
      }
    } catch (_) {
      if (mounted) {
        _showSnack(_t('Could not open ${tool.name}.', '${tool.name} ખૂલી શક્યું નથી.', '${tool.name} नहीं खुल सका।'));
      }
    }
  }

  String _t(String en, String gu, String hi) {
    final lang = context.read<SpedoProvider>().languageCode;
    if (lang == 'gu') return gu;
    if (lang == 'hi') return hi;
    return en;
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<SpedoProvider>().languageCode;

    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.auto_awesome_rounded, color: Color(0xFFFBBF24), size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Image & Video Studio',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabCtrl,
          indicatorColor: const Color(0xFF38BDF8),
          labelColor: const Color(0xFF38BDF8),
          unselectedLabelColor: Colors.white60,
          labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          tabs: [
            Tab(text: lang == 'gu' ? 'લાઇવ ઈમેજ' : 'Live Image'),
            Tab(text: lang == 'gu' ? 'Top 10 ઈમેજ' : 'Top 10 Image'),
            Tab(text: lang == 'gu' ? 'Top 10 વીડિયો' : 'Top 10 Video'),
          ],
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF04091A),
              Color(0xFF0C0A22),
              Color(0xFF170922),
            ],
          ),
        ),
        child: TabBarView(
          controller: _tabCtrl,
          children: [
            _buildLiveCreateTab(lang),
            _buildToolsHubTab(
              lang: lang,
              isVideo: false,
              tools: CreatorStudioService.topImageTools,
            ),
            _buildToolsHubTab(
              lang: lang,
              isVideo: true,
              tools: CreatorStudioService.topVideoTools,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPromptBox({required String lang, required bool isVideo}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(
          color: const Color(0xFF38BDF8).withValues(alpha: 0.34),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _promptCtrl,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: isVideo
                  ? (lang == 'gu'
                      ? 'વીડિયો આઇડિયા લખો (દા.ત. રાજકોટ ઉપર ડ્રોન શોટ, રાતે નિયોન લાઇટ્સ)...'
                      : 'Describe your video (e.g. Drone shot over futuristic city at night)...')
                  : (lang == 'gu'
                      ? 'ઈમેજ આઇડિયા લખો (દા.ત. 3D નિયોન રોબોટ, ગુજરાતી ઉત્સવ પોસ્ટર)...'
                      : 'Describe your image (e.g. 3D glowing neon robot in rain)...'),
              filled: true,
              fillColor: Colors.black.withValues(alpha: 0.25),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: isVideo
                  ? CreatorStudioService.videoMotions.length
                  : CreatorStudioService.imageStyles.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, idx) {
                final label = isVideo
                    ? CreatorStudioService.videoMotions[idx]
                    : CreatorStudioService.imageStyles[idx];
                final active = isVideo
                    ? _selectedMotion == label
                    : _selectedStyle == label;
                return ChoiceChip(
                  label: Text(label, style: const TextStyle(fontSize: 11)),
                  selected: active,
                  visualDensity: VisualDensity.compact,
                  selectedColor: isVideo
                      ? const Color(0xFFF472B6).withValues(alpha: 0.3)
                      : const Color(0xFF38BDF8).withValues(alpha: 0.3),
                  onSelected: (_) {
                    setState(() {
                      if (isVideo) {
                        _selectedMotion = label;
                      } else {
                        _selectedStyle = label;
                      }
                    });
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: CreatorStudioService.aspectRatios.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final label =
                          CreatorStudioService.aspectRatios[idx]['label'] as String;
                      return ChoiceChip(
                        label: Text(label, style: const TextStyle(fontSize: 11)),
                        selected: _ratioIndex == idx,
                        visualDensity: VisualDensity.compact,
                        selectedColor:
                            const Color(0xFF34D399).withValues(alpha: 0.3),
                        onSelected: (_) => setState(() => _ratioIndex = idx),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _enhancing
                    ? null
                    : () => _enhancePrompt(mediaType: isVideo ? 'video' : 'image'),
                icon: _enhancing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_fix_high_rounded, size: 16),
                label: Text(
                  lang == 'gu' ? 'પ્રોમ્પ્ટ +' : 'Enhance',
                  style: const TextStyle(fontSize: 12),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  side: BorderSide(
                    color: const Color(0xFFFBBF24).withValues(alpha: 0.65),
                  ),
                  foregroundColor: const Color(0xFFFDE68A),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveCreateTab(String lang) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _buildPromptBox(lang: lang, isVideo: false),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton.icon(
            onPressed: _generating ? null : _generateImage,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF38BDF8),
              foregroundColor: const Color(0xFF04060F),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: _generating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: Color(0xFF04060F),
                    ),
                  )
                : const Icon(Icons.brush_rounded),
            label: Text(
              _generating
                  ? (lang == 'gu' ? 'બની રહી છે...' : 'Generating...')
                  : (lang == 'gu' ? 'ઈમેજ બનાવો (Instant AI)' : 'Generate Image Now'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        ),
        if (_statusMsg.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _statusMsg,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF7DD3FC), fontSize: 12),
          ),
        ],
        const SizedBox(height: 14),
        if (_currentImage != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Image.memory(
              _currentImage!.bytes,
              fit: BoxFit.cover,
              width: double.infinity,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              FilledButton.tonalIcon(
                onPressed: _saveCurrentImage,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(lang == 'gu' ? 'ગૅલેરીમાં સેવ' : 'Save'),
              ),
              FilledButton.tonalIcon(
                onPressed: _generating ? null : _generateImage,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(lang == 'gu' ? 'નવી બનાવો' : 'Regenerate'),
              ),
              IconButton(
                tooltip: 'Copy Prompt',
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: _currentImage!.promptUsed),
                  );
                  _showSnack('Prompt copied!');
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: Colors.white.withValues(alpha: 0.03),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.image_outlined,
                  size: 46,
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.65),
                ),
                const SizedBox(height: 10),
                Text(
                  lang == 'gu'
                      ? 'ગુજરાતી, હિન્દી કે અંગ્રેજીમાં લખો — "પ્રોમ્પ્ટ +" દબાવી શાનદાર બનાવો અને સીધી ઈમેજ બનાવો!\n\nTop 10 ઈમેજ અને Top 10 વીડિયો ટેબમાં વિશ્વના બેસ્ટ ટૂલ્સ 1-ટેપથી ખૂલશે.'
                      : 'Write an idea in Gujarati, Hindi, or English, tap Enhance, and generate real AI art directly inside Spedo AI.\n\nUse the Top 10 Image & Top 10 Video tabs for 1-tap pro-prompt launch.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_sessionImages.length > 1) ...[
          const SizedBox(height: 16),
          Text(
            lang == 'gu' ? 'હાલની બનાવેલી ઈમેજીસ' : 'Recent Creations',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _sessionImages.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final item = _sessionImages[idx];
                return GestureDetector(
                  onTap: () => setState(() => _currentImage = item),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      item.bytes,
                      width: 82,
                      height: 82,
                      fit: BoxFit.cover,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildToolsHubTab({
    required String lang,
    required bool isVideo,
    required List<CreatorTool> tools,
  }) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _buildPromptBox(lang: lang, isVideo: isVideo),
        const SizedBox(height: 10),
        Text(
          isVideo
              ? (lang == 'gu'
                  ? '1-ટેપથી પ્રોમ્પ્ટ કોપી થશે અને વિશ્વનું ટોપ વીડિયો ટૂલ ખૂલશે:'
                  : 'Tap any tool to copy your enhanced video prompt & launch directly:')
              : (lang == 'gu'
                  ? '1-ટેપથી પ્રોમ્પ્ટ કોપી થશે અને વિશ્વનું ટોપ ઈમેજ ટૂલ ખૂલશે:'
                  : 'Tap any tool to copy your prompt & open directly (or run In-App):'),
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withValues(alpha: 0.68),
          ),
        ),
        const SizedBox(height: 10),
        for (final tool in tools) ...[
          _CreatorToolCard(
            tool: tool,
            lang: lang,
            isVideo: isVideo,
            onOpen: () => _copyAndLaunch(tool, isVideo: isVideo),
            onRunInApp: tool.inAppCapable
                ? () {
                    _tabCtrl.animateTo(0);
                    if (_promptCtrl.text.trim().isNotEmpty) {
                      _generateImage();
                    }
                  }
                : null,
          ),
          const SizedBox(height: 9),
        ],
      ],
    );
  }
}

class _CreatorToolCard extends StatelessWidget {
  final CreatorTool tool;
  final String lang;
  final bool isVideo;
  final VoidCallback onOpen;
  final VoidCallback? onRunInApp;

  const _CreatorToolCard({
    required this.tool,
    required this.lang,
    required this.isVideo,
    required this.onOpen,
    this.onRunInApp,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Color(tool.accentHex);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: accent.withValues(alpha: 0.08),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.24),
                ),
                child: Text(
                  '#${tool.rank}',
                  style: TextStyle(
                    color: accent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tool.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: accent.withValues(alpha: 0.22),
                ),
                child: Text(
                  tool.badge,
                  style: TextStyle(
                    color: accent,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tool.bestFor(lang),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.74),
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (onRunInApp != null)
                FilledButton.icon(
                  onPressed: onRunInApp,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: const Color(0xFF04060F),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(0, 32),
                  ),
                  icon: const Icon(Icons.bolt_rounded, size: 16),
                  label: Text(
                    lang == 'gu' ? 'અહીં જ બનાવો' : 'Create Here',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: onOpen,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.65)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: const Size(0, 32),
                ),
                icon: Icon(
                  isVideo ? Icons.movie_creation_outlined : Icons.open_in_new_rounded,
                  size: 15,
                ),
                label: Text(
                  lang == 'gu' ? 'કોપી & ખોલો' : 'Copy & Open',
                  style: const TextStyle(
                    fontSize: 11.5,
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
