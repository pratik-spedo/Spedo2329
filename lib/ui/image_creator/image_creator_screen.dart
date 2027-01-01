import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/image_creator_service.dart';
import 'package:spedo_ai/ui/image_creator/pro_image_editor_screen.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';
import 'package:url_launcher/url_launcher.dart';

class ImageCreatorScreen extends StatefulWidget {
  const ImageCreatorScreen({super.key});

  @override
  State<ImageCreatorScreen> createState() => _ImageCreatorScreenState();
}

class _ImageCreatorScreenState extends State<ImageCreatorScreen> {
  static const _pink = Color(0xFFFF4DA6);
  static const _violet = Color(0xFFA855F7);
  static const _cyan = Color(0xFF00D4FF);
  static const _styles = [
    '3D Neon',
    'Realistic',
    'Anime',
    'Logo',
    'Wallpaper',
    'Cinematic'
  ];
  static const _ratios = ['1:1', '9:16', '16:9'];

  final _service = ImageCreatorService();
  final _promptController = TextEditingController();
  final _native = const MethodChannel('com.spedo.ai/native');
  List<ImageCreation> _history = [];
  ImageCreation? _selected;
  ImageProviderKind _provider = ImageProviderKind.cloudflare;
  String _ratio = '1:1';
  String? _selectedStyle;
  bool _enhance = false;
  bool _generating = false;
  bool _loadingHistory = true;
  bool _studioMode = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    final history = await _service.loadHistory();
    if (!mounted) return;
    setState(() {
      _history = history;
      _selected ??= history.isEmpty ? null : history.first;
      _loadingHistory = false;
    });
  }

  Future<void> _openTokenSheet() async {
    final tokenController = TextEditingController();
    final accountController = TextEditingController();
    var provider = _provider;
    var saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF090B14),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: const BorderSide(color: Color(0x55FF4DA6)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, sheetSetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 16, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                    child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(4)))),
                const SizedBox(height: 18),
                const Text('Connect Free Image Token',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                const Text(
                    'Credentials stay encrypted on this device and are sent only to the selected provider.',
                    style: TextStyle(color: Color(0xFFADB1C2), height: 1.4)),
                const SizedBox(height: 16),
                const SizedBox(height: 14),
                if (provider == ImageProviderKind.cloudflare) ...[
                  _field(accountController, 'Cloudflare Account ID',
                      obscure: false),
                  const SizedBox(height: 9),
                ],
                _field(tokenController, 'Cloudflare API token'),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 7, children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final value =
                          (await Clipboard.getData(Clipboard.kTextPlain))
                                  ?.text
                                  ?.trim() ??
                              '';
                      if (value.isEmpty) {
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Clipboard is empty. Copy your token first.')));
                      } else {
                        tokenController.text = value;
                        sheetSetState(() {});
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('Quick paste'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.https('dash.cloudflare.com'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Cloudflare dashboard'),
                  ),
                ]),
                const SizedBox(height: 10),
                const Text(
                    'Create an AI Workers token and copy your Cloudflare Account ID.',
                    style: TextStyle(
                        color: Color(0xFF9298AA), fontSize: 12, height: 1.35)),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            sheetSetState(() => saving = true);
                            try {
                              await _service.saveCredentials(
                                provider: provider,
                                token: tokenController.text,
                                accountId: accountController.text,
                              );
                              if (!mounted) return;
                              setState(() => _provider = provider);
                              Navigator.pop(sheetContext);
                              _message('Image provider connected securely.');
                            } catch (error) {
                              sheetSetState(() => saving = false);
                              ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  SnackBar(content: Text(error.toString())));
                            }
                          },
                    icon: saving
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.lock_rounded),
                    label: const Text('Save securely'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    tokenController.dispose();
    accountController.dispose();
  }

  Widget _field(TextEditingController controller, String hint,
          {bool obscure = true}) =>
      TextField(
        controller: controller,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF777D91)),
          filled: true,
          fillColor: const Color(0xFF10131E),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(15),
              borderSide: const BorderSide(color: Color(0x334D5872))),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(15),
              borderSide: const BorderSide(color: Color(0x334D5872))),
        ),
      );

  Future<void> _generate() async {
    if (_generating) return;
    final rawPrompt = _promptController.text.trim();
    if (rawPrompt.isEmpty) {
      _message('Type a prompt first.');
      return;
    }
    setState(() => _generating = true);
    try {
      var prompt = rawPrompt;
      final style = _selectedStyle;
      if (style != null &&
          !prompt.toLowerCase().contains(style.toLowerCase())) {
        prompt = '$style style: $prompt';
      }
      if (_enhance) {
        final provider = context.read<SpedoProvider>();
        prompt = await _service.enhancePrompt(
          prompt: prompt,
          companionId: provider.activeCompanionId,
          fallbackService: provider.voicePoolRouter.fallbackService,
        );
      }
      final creation = await _service.generate(
          prompt: prompt, provider: _provider, aspectRatio: _ratio);
      if (!mounted) return;
      await _loadHistory();
      setState(() => _selected = creation);
    } catch (error) {
      _message(error.toString());
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  void _editInStudio(ImageCreation creation) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProImageEditorScreen(initialImagePath: creation.path),
    ));
  }

  Widget _modeButton(String label, bool active, VoidCallback onPressed) =>
      InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: active
                ? const LinearGradient(colors: [_pink, _violet, _cyan])
                : null,
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: active ? Colors.white : const Color(0xFFA7ADBF),
                  fontWeight: FontWeight.w800,
                  fontSize: 12)),
        ),
      );

  Future<void> _save(ImageCreation creation) async {
    try {
      final bytes = await File(creation.path).readAsBytes();
      final ok = await _native.invokeMethod<bool>('saveImageToGallery', {
        'bytes': bytes,
        'fileName': 'spedo_${creation.createdAt.millisecondsSinceEpoch}.png',
        'mimeType': 'image/png',
      });
      _message(ok == true
          ? 'Saved to Pictures / Spedo AI.'
          : 'Could not save this image to Gallery.');
    } on PlatformException catch (error) {
      _message(error.message ?? 'Gallery save is unavailable on this device.');
    }
  }

  Future<void> _share(ImageCreation creation) async {
    await Share.shareXFiles([XFile(creation.path)],
        text: 'Created with Spedo AI');
  }

  Future<void> _delete(ImageCreation creation) async {
    await _service.deleteCreation(creation);
    if (!mounted) return;
    await _loadHistory();
    setState(() => _selected = _selected?.path == creation.path
        ? (_history.isEmpty ? null : _history.first)
        : _selected);
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF191326)));
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    if (_studioMode) {
      return ProImageEditorScreen(
        key: ValueKey('studio-${selected?.path ?? 'landing'}'),
        initialImagePath: selected?.path,
        onExitStudio: () => setState(() => _studioMode = false),
        onEditLastCreation: selected == null
            ? null
            : () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      ProImageEditorScreen(initialImagePath: selected.path),
                )),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        const PersonalBondAmbientBackground(),
        SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
            children: [
              Row(children: [
                Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                            colors: [_pink, _violet, _cyan]),
                        boxShadow: [
                          BoxShadow(
                              color: _pink.withValues(alpha: .4),
                              blurRadius: 18)
                        ]),
                    child:
                        const Icon(Icons.image_rounded, color: Colors.white)),
                const SizedBox(width: 11),
                const Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('IMAGE CREATOR',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                              letterSpacing: .7)),
                      Text(
                          'Your imagination, rendered locally to your own provider',
                          style:
                              TextStyle(color: Color(0xFFADB1C2), fontSize: 11))
                    ])),
                IconButton(
                    onPressed: _openTokenSheet,
                    tooltip: 'Connect free image token',
                    icon: const Icon(Icons.key_rounded, color: _cyan)),
              ]),
              const SizedBox(height: 13),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                    color: const Color(0xFF111522),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: const Color(0x334C5368))),
                child: Row(children: [
                  Expanded(
                      child: _modeButton('AI Create', !_studioMode,
                          () => setState(() => _studioMode = false))),
                  Expanded(
                      child: _modeButton('Pro Studio', _studioMode,
                          () => setState(() => _studioMode = true))),
                ]),
              ),
              const SizedBox(height: 13),
              _glassCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('CREATE SOMETHING',
                        style: TextStyle(
                            color: Color(0xFFE9E9F3),
                            letterSpacing: 1.1,
                            fontWeight: FontWeight.w800,
                            fontSize: 11)),
                    const SizedBox(height: 10),
                    TextField(
                        controller: _promptController,
                        minLines: 3,
                        maxLines: 6,
                        style:
                            const TextStyle(color: Colors.white, height: 1.4),
                        decoration: InputDecoration(
                            hintText:
                                'Describe your image in Gujarati, Gujlish, Hindi, or English...',
                            hintStyle: const TextStyle(
                                color: Color(0xFF858A9B), fontSize: 13),
                            filled: true,
                            fillColor: const Color(0x99090C16),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide:
                                    const BorderSide(color: Color(0x335C647B))),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(
                                    color: Color(0x335C647B))))),
                    const SizedBox(height: 11),
                    Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: _styles
                            .map((style) => _chip(
                                style,
                                _selectedStyle == style,
                                () => setState(() => _selectedStyle =
                                    _selectedStyle == style ? null : style)))
                            .toList()),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(
                          child: Wrap(
                              spacing: 6,
                              children: _ratios
                                  .map((ratio) => _chip(ratio, _ratio == ratio,
                                      () => setState(() => _ratio = ratio)))
                                  .toList())),
                      const SizedBox(width: 5),
                      const Text('Enhance',
                          style:
                              TextStyle(color: Colors.white70, fontSize: 11)),
                      Switch.adaptive(
                          value: _enhance,
                          activeColor: _pink,
                          onChanged: (value) =>
                              setState(() => _enhance = value)),
                    ]),
                    const SizedBox(height: 10),
                    SizedBox(
                        width: double.infinity,
                        child: _gradientButton(
                            onPressed: _generating ? null : _generate,
                            child: _generating
                                ? const _AuroraLoadingLabel()
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                        Icon(Icons.auto_awesome_rounded,
                                            size: 19),
                                        SizedBox(width: 8),
                                        Text('Generate Image',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w800))
                                      ]))),
                    const SizedBox(height: 8),
                    Center(
                        child: Text(
                            'Using your Cloudflare Workers AI token · FLUX.1-schnell',
                            style: const TextStyle(
                                color: Color(0xFF9298AA), fontSize: 10))),
                  ])),
              const SizedBox(height: 15),
              if (_generating) _loadingCard(),
              if (selected != null && File(selected.path).existsSync()) ...[
                _glassCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Row(children: [
                        const Expanded(
                            child: Text('YOUR CREATION',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1))),
                        TextButton.icon(
                            onPressed: _generate,
                            icon: const Icon(Icons.refresh_rounded, size: 17),
                            label: const Text('Regenerate'))
                      ]),
                      const SizedBox(height: 8),
                      ClipRRect(
                          borderRadius: BorderRadius.circular(17),
                          child: Image.file(File(selected.path),
                              width: double.infinity, fit: BoxFit.contain)),
                      const SizedBox(height: 9),
                      Text(selected.prompt,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFFD1D4E0),
                              fontSize: 12,
                              height: 1.35)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 5, runSpacing: 2, children: [
                        _actionButton(Icons.save_alt_rounded, 'Save',
                            () => _save(selected)),
                        _actionButton(Icons.share_rounded, 'Share',
                            () => _share(selected)),
                        _actionButton(Icons.edit_rounded, 'Edit in Studio',
                            () => _editInStudio(selected)),
                        _actionButton(Icons.copy_rounded, 'Copy prompt',
                            () async {
                          await Clipboard.setData(
                              ClipboardData(text: selected.prompt));
                          _message('Prompt copied.');
                        }),
                      ]),
                    ])),
              ],
              const SizedBox(height: 15),
              Row(children: [
                const Expanded(
                    child: Text('RECENT CREATIONS',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                            fontSize: 12))),
                if (_history.isNotEmpty)
                  Text('${_history.length}',
                      style: const TextStyle(
                          color: _cyan, fontWeight: FontWeight.w800))
              ]),
              const SizedBox(height: 9),
              if (_loadingHistory)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(
                            color: _cyan, strokeWidth: 2)))
              else if (_history.isEmpty)
                _glassCard(
                    child: const Text('Your generated images will appear here.',
                        style: TextStyle(color: Color(0xFF9B9FB0))))
              else
                SizedBox(
                    height: 104,
                    child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _history.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(width: 9),
                        itemBuilder: (context, index) {
                          final item = _history[index];
                          return GestureDetector(
                              onTap: () => setState(() => _selected = item),
                              child: Stack(children: [
                                ClipRRect(
                                    borderRadius: BorderRadius.circular(15),
                                    child: Image.file(File(item.path),
                                        width: 104,
                                        height: 104,
                                        fit: BoxFit.cover)),
                                Positioned(
                                    left: 4,
                                    bottom: 4,
                                    child: InkWell(
                                        onTap: () => _editInStudio(item),
                                        child: Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: const BoxDecoration(
                                                color: Color(0xD9000000),
                                                shape: BoxShape.circle),
                                            child: const Icon(
                                                Icons.edit_rounded,
                                                size: 14,
                                                color: Colors.white)))),
                                Positioned(
                                    right: 4,
                                    top: 4,
                                    child: InkWell(
                                        onTap: () => _delete(item),
                                        child: Container(
                                            padding: const EdgeInsets.all(4),
                                            decoration: const BoxDecoration(
                                                color: Color(0xD9000000),
                                                shape: BoxShape.circle),
                                            child: const Icon(
                                                Icons.close_rounded,
                                                size: 14,
                                                color: Colors.white))))
                              ]));
                        })),
              const SizedBox(height: 9),
              const Text(
                  'Images are generated using the free allowance and credentials of your chosen provider. Provider availability and free-tier limits can change.',
                  style: TextStyle(
                      color: Color(0xFF73798C), fontSize: 10, height: 1.35)),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _glassCard({required Widget child}) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: const Color(0xD90A0C16),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x3DFFFFFF)),
          boxShadow: const [
            BoxShadow(color: Color(0x1CFF4DA6), blurRadius: 18),
            BoxShadow(color: Color(0x1600D4FF), blurRadius: 20)
          ]),
      child: child);

  Widget _chip(String label, bool selected, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(30),
      child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              color:
                  selected ? const Color(0x44FF4DA6) : const Color(0x660E1120),
              border: Border.all(
                  color: selected ? _pink : const Color(0x3DFFFFFF))),
          child: Text(label,
              style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFFC1C4D0),
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600))));

  Widget _gradientButton(
          {required VoidCallback? onPressed, required Widget child}) =>
      DecoratedBox(
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(colors: [_pink, _violet, _cyan]),
              boxShadow: [
                BoxShadow(color: _pink.withValues(alpha: .25), blurRadius: 17)
              ]),
          child: FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  disabledBackgroundColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  shadowColor: Colors.transparent,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16))),
              child: child));

  Widget _actionButton(IconData icon, String label, VoidCallback onTap) =>
      TextButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 16, color: _cyan),
          label: Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 11)));

  Widget _loadingCard() => _glassCard(
          child: Column(children: [
        const _AuroraSpinner(),
        const SizedBox(height: 9),
        const Text('Creating your image…',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Text('Connecting to Cloudflare Workers AI',
            style: const TextStyle(color: Color(0xFFADB1C2), fontSize: 11))
      ]));
}

class _AuroraLoadingLabel extends StatefulWidget {
  const _AuroraLoadingLabel();
  @override
  State<_AuroraLoadingLabel> createState() => _AuroraLoadingLabelState();
}

class _AuroraLoadingLabelState extends State<_AuroraLoadingLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat();
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _controller,
      builder: (context, child) =>
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(
                width: 19,
                height: 19,
                child: CircularProgressIndicator(
                    value: null,
                    strokeWidth: 2.4,
                    color: Color.lerp(const Color(0xFFFF4DA6),
                        const Color(0xFF00D4FF), _controller.value))),
            const SizedBox(width: 8),
            const Text('Creating…',
                style: TextStyle(fontWeight: FontWeight.w800))
          ]));
}

class _AuroraSpinner extends StatefulWidget {
  const _AuroraSpinner();
  @override
  State<_AuroraSpinner> createState() => _AuroraSpinnerState();
}

class _AuroraSpinnerState extends State<_AuroraSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(seconds: 2))
        ..repeat();
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Transform.rotate(
          angle: _controller.value * math.pi * 2,
          child: Container(
              width: 45,
              height: 45,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Color.lerp(const Color(0xFFFF4DA6),
                          const Color(0xFF00D4FF), _controller.value)!,
                      width: 3),
                  boxShadow: [
                    BoxShadow(
                        color: Color.lerp(const Color(0xFFFF4DA6),
                                const Color(0xFF00D4FF), _controller.value)!
                            .withValues(alpha: .45),
                        blurRadius: 16)
                  ]),
              child: const Icon(Icons.auto_awesome_rounded,
                  color: Colors.white, size: 24))));
}
