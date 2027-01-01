import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/studio_ai_director_service.dart';
import 'package:spedo_ai/ui/voice_pool/voice_pool_screen.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/image_editor_models.dart';
import '../../services/image_editor_service.dart';
import '../../theme/pro_studio_theme.dart';

class ProImageEditorScreen extends StatefulWidget {
  final String? initialImagePath;
  final void Function()? onExitStudio;
  final void Function()? onEditLastCreation;
  const ProImageEditorScreen(
      {super.key,
      this.initialImagePath,
      this.onExitStudio,
      this.onEditLastCreation});

  @override
  State<ProImageEditorScreen> createState() => _ProImageEditorScreenState();
}

class _ProImageEditorScreenState extends State<ProImageEditorScreen> {
  static const _bg = ProStudioTheme.canvas;
  static const _ink = ProStudioTheme.text;
  static const _muted = ProStudioTheme.muted;
  static const _aurora = [
    Color(0xFFFF4DA6),
    Color(0xFF7C3AED),
    Color(0xFF00D4FF)
  ];
  static const _tools = [
    ('Light & Tone', Icons.wb_sunny_rounded, Color(0xFFFF7A18)),
    ('Color & HSL', Icons.color_lens_rounded, Color(0xFFFF3E8A)),
    ('RGB Curves', Icons.multiline_chart_rounded, Color(0xFF6C47FF)),
    ('Filters & LUTs', Icons.auto_awesome_rounded, Color(0xFF00B894)),
    ('Crop & Transform', Icons.crop_rounded, Color(0xFF00A8FF)),
    ('Layers', Icons.layers_rounded, Color(0xFFF59E0B)),
    ('Text', Icons.title_rounded, Color(0xFFD946EF)),
    ('Brush', Icons.brush_rounded, Color(0xFFF59E0B)),
    ('AI Magic', Icons.auto_fix_high_rounded, Color(0xFFFF4DA6)),
  ];
  static const _sliders = {
    'Light & Tone': [
      'Exposure',
      'Contrast',
      'Highlights',
      'Shadows',
      'Whites',
      'Blacks',
      'Vignette',
      'Sharpen / Clarity'
    ],
    'Color & HSL': ['Temperature', 'Tint', 'Vibrance', 'Saturation'],
  };
  static const _channels = [
    'Red',
    'Orange',
    'Yellow',
    'Green',
    'Aqua',
    'Blue',
    'Purple',
    'Magenta'
  ];
  static const _swatches = [
    0xFFFF3E8A,
    0xFFFF7A18,
    0xFFFFD23F,
    0xFF00B894,
    0xFF00D4FF,
    0xFF2684FF,
    0xFF7C3AED,
    0xFFD946EF,
    0xFFFFFFFF,
    0xFF0F172A
  ];
  final _service = ImageEditorService();
  final _picker = ImagePicker();
  final _native = const MethodChannel('com.spedo.ai/native');
  final _textController = TextEditingController();
  final _director = StudioAiDirectorService();
  PhotoEditDocument? _aiUndoDocument;
  bool _directorBusy = false;
  final _canvasKey = GlobalKey();
  final _curveKey = GlobalKey();
  String? _sourcePath;
  String? _projectPath;
  Uint8List? _previewBytes;
  PhotoEditDocument _document = const PhotoEditDocument();
  final List<EditorHistoryEntry> _history = [
    const EditorHistoryEntry('Original photo', PhotoEditDocument())
  ];
  int _historyIndex = 0;
  String _tool = 'Light & Tone';
  String _persona = 'Retoucher';
  String _hslChannel = 'Red';
  bool _busy = false;
  bool _compare = false;
  int _brushColor = 0xFFFF3E8A;
  double _brushSize = 7;
  List<List<double>> _activeStroke = [];
  Timer? _previewTimer;
  Timer? _autosaveTimer;
  int _renderTicket = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialImagePath != null) {
      _loadImage(widget.initialImagePath!);
    } else {
      unawaited(_loadRecentProject());
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _autosaveTimer?.cancel();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _loadRecentProject() async {
    final projects = await _service.loadProjects();
    if (!mounted || projects.isEmpty) return;
    // The landing screen stays visible; recent projects are opened from its list.
  }

  Future<void> _loadImage(String path,
      {PhotoEditDocument? document, String? projectPath}) async {
    if (!await File(path).exists()) return;
    setState(() {
      _sourcePath = path;
      _projectPath = projectPath;
      _document = document ?? const PhotoEditDocument();
      _history
        ..clear()
        ..add(EditorHistoryEntry('Opened photo', _document));
      _historyIndex = 0;
      _previewBytes = null;
    });
    await _renderPreview();
  }

  Future<String> _keepSourceCopy(String path, String prefix) async {
    final directory = await getApplicationDocumentsDirectory();
    final sources =
        Directory('${directory.path}${Platform.pathSeparator}spedo_sources');
    await sources.create(recursive: true);
    final extension = path.contains('.') ? path.split('.').last : 'png';
    final destination = File(
        '${sources.path}${Platform.pathSeparator}${prefix}_${DateTime.now().microsecondsSinceEpoch}.$extension');
    await File(path).copy(destination.path);
    return destination.path;
  }

  Future<void> _openAiDirector() async {
    final promptController = TextEditingController();
    String? error;
    final provider = context.read<SpedoProvider>();
    final plan = await showModalBottomSheet<StudioAiPlan>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ProStudioTheme.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: ProStudioTheme.border),
      ),
      builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) {
        Future<void> submit([String? suggestion]) async {
          final text = suggestion ?? promptController.text;
          if (text.trim().isEmpty || _directorBusy) return;
          refresh(() {
            _directorBusy = true;
            error = null;
          });
          try {
            final result = await _director.createPlan(
              provider: provider,
              studio: 'photo',
              prompt: text,
              snapshot: _document.toJson(),
            );
            if (sheetContext.mounted) Navigator.pop(sheetContext, result);
          } catch (e) {
            refresh(() {
              error = '$e';
            });
          } finally {
            if (sheetContext.mounted) {
              refresh(() {
                _directorBusy = false;
              });
            }
          }
        }

        return SafeArea(
            child: Padding(
          padding: EdgeInsets.fromLTRB(
              18, 18, 18, MediaQuery.viewInsetsOf(context).bottom + 18),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Spedo AI Director',
                    style: TextStyle(
                        color: ProStudioTheme.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      'Cinematic Moody',
                      'Bright & Clean',
                      'Add Bold Title',
                      'Warm Sunset'
                    ]
                        .map((text) => ActionChip(
                            label: Text(text),
                            onPressed:
                                _directorBusy ? null : () => submit(text)))
                        .toList()),
                const SizedBox(height: 12),
                TextField(
                    controller: promptController,
                    maxLines: 3,
                    style: const TextStyle(color: ProStudioTheme.text),
                    decoration: const InputDecoration(
                        hintText:
                            'Describe your edit in Gujarati, Hindi, Hinglish, or English')),
                if (_directorBusy)
                  const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator()),
                if (error != null) ...[
                  Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(error!,
                          style: const TextStyle(color: ProStudioTheme.pink))),
                  if (error!.contains('API Pool'))
                    TextButton(
                        onPressed: () async {
                          Navigator.pop(sheetContext);
                          await Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const VoicePoolScreen()));
                        },
                        child: const Text('Open AI API Pool')),
                ],
                const SizedBox(height: 8),
                Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                        onPressed: _directorBusy ? null : () => submit(),
                        icon: const Icon(Icons.send_rounded),
                        label: const Text('Apply plan'))),
              ]),
        ));
      }),
    );
    promptController.dispose();
    if (!mounted || plan == null || plan.actions.isEmpty) return;
    _aiUndoDocument = _document;
    var next = _document;
    for (final action in plan.actions) {
      final p = action.params;
      switch (action.type) {
        case 'adjustment':
          next = next.updateAdjustment(
              p['name']! as String, p['value']! as double);
          break;
        case 'preset':
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: p['name']! as String,
              presetIntensity: next.presetIntensity,
              rotation: next.rotation,
              straighten: next.straighten,
              flipHorizontal: next.flipHorizontal,
              flipVertical: next.flipVertical,
              cropRatio: next.cropRatio,
              layers: next.layers,
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
        case 'preset_intensity':
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: next.preset,
              presetIntensity: p['value']! as double,
              rotation: next.rotation,
              straighten: next.straighten,
              flipHorizontal: next.flipHorizontal,
              flipVertical: next.flipVertical,
              cropRatio: next.cropRatio,
              layers: next.layers,
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
        case 'crop_ratio':
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: next.preset,
              presetIntensity: next.presetIntensity,
              rotation: next.rotation,
              straighten: next.straighten,
              flipHorizontal: next.flipHorizontal,
              flipVertical: next.flipVertical,
              cropRatio: p['value']! as String,
              layers: next.layers,
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
        case 'rotate':
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: next.preset,
              presetIntensity: next.presetIntensity,
              rotation: (next.rotation + (p['degrees']! as int)) % 360,
              straighten: next.straighten,
              flipHorizontal: next.flipHorizontal,
              flipVertical: next.flipVertical,
              cropRatio: next.cropRatio,
              layers: next.layers,
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
        case 'flip':
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: next.preset,
              presetIntensity: next.presetIntensity,
              rotation: next.rotation,
              straighten: next.straighten,
              flipHorizontal: p['axis'] == 'horizontal'
                  ? !next.flipHorizontal
                  : next.flipHorizontal,
              flipVertical: p['axis'] == 'vertical'
                  ? !next.flipVertical
                  : next.flipVertical,
              cropRatio: next.cropRatio,
              layers: next.layers,
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
        case 'add_text':
          final text = p['text']! as String;
          next = PhotoEditDocument(
              adjustments: next.adjustments,
              hsl: next.hsl,
              curves: next.curves,
              preset: next.preset,
              presetIntensity: next.presetIntensity,
              rotation: next.rotation,
              straighten: next.straighten,
              flipHorizontal: next.flipHorizontal,
              flipVertical: next.flipVertical,
              cropRatio: next.cropRatio,
              layers: [
                ...next.layers,
                EditorLayer(
                    id: 'ai_${DateTime.now().microsecondsSinceEpoch}',
                    type: 'text',
                    name: text,
                    text: text)
              ],
              backgroundColor: next.backgroundColor,
              lutSize: next.lutSize,
              lutData: next.lutData);
          break;
      }
    }
    await _update(next, 'Spedo AI Director');
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(plan.summary),
          action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                final before = _aiUndoDocument;
                if (before != null) {
                  _aiUndoDocument = null;
                  _update(before, 'Undo AI Director');
                }
              })));
    }
  }

  Future<void> _openGallery() async {
    final photo = await _picker.pickImage(source: ImageSource.gallery);
    if (photo != null) {
      await _loadImage(await _keepSourceCopy(photo.path, 'photo'));
    }
  }

  Future<void> _update(PhotoEditDocument next, String title,
      {bool history = true}) async {
    setState(() {
      _document = next;
      if (history) {
        if (_historyIndex < _history.length - 1) {
          _history.removeRange(_historyIndex + 1, _history.length);
        }
        _history.add(EditorHistoryEntry(title, next));
        if (_history.length > 60) _history.removeAt(0);
        _historyIndex = _history.length - 1;
      } else if (_history.isNotEmpty) {
        _history[_historyIndex] =
            EditorHistoryEntry(_history[_historyIndex].title, next);
      }
    });
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(milliseconds: 160), _renderPreview);
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 700), _saveProject);
  }

  Future<void> _renderPreview() async {
    final path = _sourcePath;
    if (path == null) return;
    final ticket = ++_renderTicket;
    try {
      final bytes = await _service.render(path, _document, maxDimension: 1400);
      if (mounted && ticket == _renderTicket) {
        setState(() => _previewBytes = bytes);
      }
    } catch (error) {
      debugPrint('Studio preview failed: $error');
    }
  }

  Future<void> _saveProject() async {
    final path = _sourcePath;
    if (path == null) return;
    try {
      _projectPath =
          await _service.autosave(path, _document, projectPath: _projectPath);
    } catch (error) {
      debugPrint('Studio autosave failed: $error');
    }
  }

  void _undo() {
    if (_historyIndex <= 0) return;
    setState(() {
      _historyIndex--;
      _document = _history[_historyIndex].document;
    });
    unawaited(_renderPreview());
  }

  void _redo() {
    if (_historyIndex >= _history.length - 1) return;
    setState(() {
      _historyIndex++;
      _document = _history[_historyIndex].document;
    });
    unawaited(_renderPreview());
  }

  Future<void> _showHistory() async {
    await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.white,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        builder: (context) => SafeArea(
            child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .62,
                child: Column(children: [
                  const SizedBox(height: 16),
                  const Text('EDIT HISTORY',
                      style: TextStyle(
                          color: _ink,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1)),
                  Expanded(
                      child: ListView.builder(
                          itemCount: _history.length,
                          itemBuilder: (context, index) {
                            final entry = _history[index];
                            return ListTile(
                                leading: Icon(
                                    index == _historyIndex
                                        ? Icons.check_circle
                                        : Icons.circle_outlined,
                                    color: index == _historyIndex
                                        ? const Color(0xFF6C47FF)
                                        : _muted),
                                title: Text(entry.title,
                                    style: const TextStyle(color: _ink)),
                                subtitle: Text(
                                    index == 0 ? 'Original' : 'Step $index',
                                    style: const TextStyle(color: _muted)),
                                onTap: () {
                                  setState(() {
                                    _historyIndex = index;
                                    _document = entry.document;
                                  });
                                  Navigator.pop(context);
                                  unawaited(_renderPreview());
                                });
                          })),
                  Padding(
                      padding: const EdgeInsets.all(14),
                      child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            _update(const PhotoEditDocument(), 'Reset all');
                          },
                          icon: const Icon(Icons.restart_alt_rounded),
                          label: const Text('Reset All')))
                ]))));
  }

  Future<void> _showProjects() async {
    final projects = await _service.loadProjects();
    if (!mounted) return;
    await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        builder: (context) => SafeArea(
            child: SizedBox(
                height: 460,
                child: Column(children: [
                  const Padding(
                      padding: EdgeInsets.all(18),
                      child: Text('RECENT PROJECTS',
                          style: TextStyle(
                              color: _ink, fontWeight: FontWeight.w900))),
                  Expanded(
                      child: projects.isEmpty
                          ? const Center(
                              child: Text('Your saved edits will appear here.',
                                  style: TextStyle(color: _muted)))
                          : ListView(
                              children: projects
                                  .map((project) => ListTile(
                                      leading: const Icon(
                                          Icons.photo_library_outlined,
                                          color: Color(0xFF6C47FF)),
                                      title: Text(
                                          File(project.sourcePath)
                                              .uri
                                              .pathSegments
                                              .last,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      subtitle:
                                          Text('${project.savedAt.toLocal()}'),
                                      onTap: () {
                                        Navigator.pop(context);
                                        _loadImage(project.sourcePath,
                                            document: project.document,
                                            projectPath: project.path);
                                      }))
                                  .toList()))
                ]))));
  }

  Future<void> _importLut() async {
    final result = await FilePicker.platform
        .pickFiles(type: FileType.custom, allowedExtensions: ['cube']);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final parsed = _parseCube(await File(path).readAsString());
      await _update(
          PhotoEditDocument(
              adjustments: _document.adjustments,
              hsl: _document.hsl,
              curves: _document.curves,
              preset: 'Custom LUT',
              presetIntensity: _document.presetIntensity,
              rotation: _document.rotation,
              straighten: _document.straighten,
              flipHorizontal: _document.flipHorizontal,
              flipVertical: _document.flipVertical,
              cropRatio: _document.cropRatio,
              layers: _document.layers,
              lutSize: parsed.$1,
              lutData: parsed.$2),
          'Imported LUT');
    } catch (error) {
      _message('Could not read this .cube profile: $error');
    }
  }

  (int, List<List<double>>) _parseCube(String text) {
    var size = 0;
    final rows = <List<double>>[];
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.split('#').first.trim();
      if (line.startsWith('LUT_3D_SIZE')) {
        size = int.tryParse(line.split(RegExp(r'\s+')).last) ?? 0;
        continue;
      }
      final values = line.split(RegExp(r'\s+')).map(double.tryParse).toList();
      if (values.length == 3 && values.every((value) => value != null)) {
        rows.add(values.cast<double>());
      }
    }
    if (size < 2 || rows.length != size * size * size) {
      throw const FormatException('Expected a complete 3D LUT.');
    }
    return (size, rows);
  }

  Future<void> _addText() async {
    _textController.clear();
    final text = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Add typography'),
                content: TextField(
                    controller: _textController,
                    autofocus: true,
                    decoration: const InputDecoration(hintText: 'Your text')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, _textController.text.trim()),
                      child: const Text('Add'))
                ]));
    if (text == null || text.isEmpty) return;
    final layer = EditorLayer(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        type: 'text',
        name: text,
        text: text,
        color: 0xFFFFFFFF,
        x: .12,
        y: .14,
        scale: 1.3);
    await _update(_withLayers([..._document.layers, layer]), 'Added text');
  }

  Future<void> _addOverlay() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final savedPath = await _keepSourceCopy(picked.path, 'overlay');
    final layer = EditorLayer(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      type: 'image',
      name: File(picked.path).uri.pathSegments.last,
      imagePath: savedPath,
      x: .08,
      y: .08,
      scale: .8,
    );
    await _update(
        _withLayers([..._document.layers, layer]), 'Added overlay image');
  }

  PhotoEditDocument _withLayers(List<EditorLayer> layers) => PhotoEditDocument(
      adjustments: _document.adjustments,
      hsl: _document.hsl,
      curves: _document.curves,
      preset: _document.preset,
      presetIntensity: _document.presetIntensity,
      rotation: _document.rotation,
      straighten: _document.straighten,
      flipHorizontal: _document.flipHorizontal,
      flipVertical: _document.flipVertical,
      cropRatio: _document.cropRatio,
      layers: layers,
      backgroundColor: _document.backgroundColor,
      lutSize: _document.lutSize,
      lutData: _document.lutData);

  Future<void> _export() async {
    final path = _sourcePath;
    if (path == null) return;
    var format = 'JPG';
    var quality = 92;
    int? maxDimension;
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
        builder: (context) => StatefulBuilder(
            builder: (context, refresh) => SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Export your edit',
                              style: TextStyle(
                                  color: _ink,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 14),
                          Wrap(
                              spacing: 8,
                              children: ['JPG', 'PNG', 'WebP']
                                  .map((value) => ChoiceChip(
                                      label: Text(value),
                                      selected: format == value,
                                      onSelected: (_) =>
                                          refresh(() => format = value)))
                                  .toList()),
                          Text('Quality  $quality%',
                              style: const TextStyle(color: _muted)),
                          Slider(
                              value: quality.toDouble(),
                              min: 60,
                              max: 100,
                              divisions: 40,
                              activeColor: const Color(0xFF7C3AED),
                              onChanged: (value) =>
                                  refresh(() => quality = value.round())),
                          DropdownButton<int?>(
                              value: maxDimension,
                              isExpanded: true,
                              items: const [
                                DropdownMenuItem(
                                    value: null,
                                    child: Text('Original resolution')),
                                DropdownMenuItem(
                                    value: 2048, child: Text('2048 px')),
                                DropdownMenuItem(
                                    value: 1080, child: Text('1080 px')),
                                DropdownMenuItem(
                                    value: 720, child: Text('720 px')),
                                DropdownMenuItem(
                                    value: -2,
                                    child: Text('2× Upscale (local)'))
                              ],
                              onChanged: (value) =>
                                  refresh(() => maxDimension = value)),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(
                                child: OutlinedButton.icon(
                                    onPressed: () async {
                                      Navigator.pop(context);
                                      await _exportToGallery(
                                          path, format, quality, maxDimension);
                                    },
                                    icon: const Icon(
                                        Icons.photo_library_outlined),
                                    label: const Text('Save to Gallery'))),
                            const SizedBox(width: 9),
                            Expanded(
                                child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFF7C3AED)),
                                    onPressed: () async {
                                      Navigator.pop(context);
                                      await _shareExport(
                                          path, format, quality, maxDimension);
                                    },
                                    icon: const Icon(Icons.share_rounded),
                                    label: const Text('Share')))
                          ])
                        ])))));
  }

  Future<Uint8List> _render(
          String path, String format, int quality, int? dimension) =>
      _service.render(path, _document,
          format: format, quality: quality, maxDimension: dimension);
  Future<void> _exportToGallery(
      String path, String format, int quality, int? dimension) async {
    setState(() => _busy = true);
    try {
      final bytes = await _render(path, format, quality, dimension);
      final ext = format.toLowerCase();
      final mime = format == 'JPG' ? 'image/jpeg' : 'image/$ext';
      final saved = await _native.invokeMethod<bool>('saveImageToGallery', {
        'bytes': bytes,
        'fileName':
            'spedo_studio_${DateTime.now().millisecondsSinceEpoch}.$ext',
        'mimeType': mime
      });
      _message(saved == true
          ? 'Saved to Pictures / Spedo AI.'
          : 'Could not save this edit.');
    } catch (error) {
      _message('Export failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareExport(
      String path, String format, int quality, int? dimension) async {
    setState(() => _busy = true);
    try {
      final bytes = await _render(path, format, quality, dimension);
      final directory = await Directory.systemTemp.createTemp('spedo_studio_');
      final ext = format.toLowerCase();
      final file = File('${directory.path}/spedo_edit.$ext');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles([XFile(file.path)]);
    } catch (error) {
      _message('Share failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = _sourcePath;
    return Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
            child: Stack(children: [
          Column(children: [
            _topBar(),
            if (path == null)
              Expanded(child: _landing())
            else ...[
              Expanded(
                  child: Container(
                      key: _canvasKey,
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      decoration: BoxDecoration(
                          color: ProStudioTheme.panel,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: ProStudioTheme.border)),
                      child: Stack(alignment: Alignment.center, children: [
                        if (_previewBytes != null && !_compare)
                          Image.memory(_previewBytes!,
                              fit: BoxFit.contain,
                              width: double.infinity,
                              height: double.infinity)
                        else
                          Image.file(File(path),
                              fit: BoxFit.contain,
                              width: double.infinity,
                              height: double.infinity),
                        if (_tool == 'Brush')
                          Positioned.fill(
                            child: GestureDetector(
                              onPanStart: (details) => setState(() =>
                                  _activeStroke = [
                                    _normalizedPoint(details.localPosition)
                                  ]),
                              onPanUpdate: (details) => setState(() =>
                                  _activeStroke = [
                                    ..._activeStroke,
                                    _normalizedPoint(details.localPosition)
                                  ]),
                              onPanEnd: (_) => _commitBrush(),
                              child: CustomPaint(
                                  painter: _BrushDraftPainter(_activeStroke,
                                      Color(_brushColor), _brushSize)),
                            ),
                          ),
                        if (_busy)
                          const Positioned(
                              top: 10,
                              right: 10,
                              child: CircularProgressIndicator(strokeWidth: 2))
                      ]))),
              _toolRail(),
              _controlPanel(),
            ],
          ]),
          if (path != null)
            Positioned(top: 70, right: 4, child: _directorButton()),
        ])));
  }

  Widget _topBar() => Container(
      color: ProStudioTheme.panel,
      padding: const EdgeInsets.fromLTRB(7, 2, 8, 5),
      child: Column(children: [
        Row(children: [
          IconButton(
              onPressed:
                  widget.onExitStudio ?? () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_rounded, color: _ink)),
          const Expanded(
              child: Text('PRO PHOTO STUDIO',
                  style: TextStyle(
                      color: _ink,
                      fontWeight: FontWeight.w900,
                      letterSpacing: .5))),
          TextButton(
              onPressed: widget.onExitStudio,
              child: const Text('AI Create', style: TextStyle(fontSize: 11))),
          IconButton(
              onPressed: _saveProject,
              tooltip: 'Save project',
              icon: const Icon(Icons.save_rounded, color: _muted)),
          GestureDetector(
              onTap: _sourcePath == null ? null : _export,
              child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: const BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(14)),
                      gradient: LinearGradient(colors: _aurora)),
                  child: const Text('Export',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w800))))
        ]),
        Row(children: [
          IconButton(
              onPressed: _undo,
              tooltip: 'Undo',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.undo_rounded, color: _muted)),
          Text('$_historyIndex/${_history.length - 1}',
              style: const TextStyle(color: _muted, fontSize: 11)),
          IconButton(
              onPressed: _redo,
              tooltip: 'Redo',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.redo_rounded, color: _muted)),
          IconButton(
              onPressed: _showHistory,
              tooltip: 'History tree',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.account_tree_rounded,
                  color: Color(0xFF6C47FF))),
          GestureDetector(
            onLongPressStart: (_) => setState(() => _compare = true),
            onLongPressEnd: (_) => setState(() => _compare = false),
            child: const Padding(
                padding: EdgeInsets.all(9),
                child: Icon(Icons.compare_rounded, color: Color(0xFF00A8FF))),
          ),
          const Text('Hold to compare',
              style: TextStyle(color: _muted, fontSize: 10)),
          const Spacer(),
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: const Color(0xFF6C47FF).withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(10)),
              child: const Text('Pro Studio',
                  style: TextStyle(
                      color: Color(0xFF6C47FF),
                      fontSize: 10,
                      fontWeight: FontWeight.w800)))
        ]),
        SizedBox(
            height: 34,
            child: ListView(
                scrollDirection: Axis.horizontal,
                children: ['Retoucher', 'Colorist', 'Portrait', 'Designer']
                    .map((persona) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                            label: Text(persona),
                            selected: _persona == persona,
                            onSelected: (_) => setState(() {
                                  _persona = persona;
                                  _tool = switch (persona) {
                                    'Colorist' => 'Color & HSL',
                                    'Portrait' => 'AI Magic',
                                    'Designer' => 'Layers',
                                    _ => 'Light & Tone',
                                  };
                                }),
                            selectedColor:
                                ProStudioTheme.cyan.withValues(alpha: .18),
                            backgroundColor: ProStudioTheme.raised,
                            side: BorderSide(
                                color: _persona == persona
                                    ? ProStudioTheme.cyan
                                    : ProStudioTheme.border),
                            labelStyle: TextStyle(
                                color: _persona == persona
                                    ? ProStudioTheme.cyan
                                    : _muted,
                                fontSize: 10,
                                fontWeight: FontWeight.w700))))
                    .toList()))
      ]));

  Widget _directorButton() => Material(
        color: ProStudioTheme.raised,
        shape:
            const StadiumBorder(side: BorderSide(color: ProStudioTheme.cyan)),
        child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: _openAiDirector,
            child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_awesome,
                      size: 15, color: ProStudioTheme.cyan),
                  SizedBox(width: 5),
                  Text('Spedo AI',
                      style: TextStyle(
                          color: ProStudioTheme.text,
                          fontSize: 11,
                          fontWeight: FontWeight.w800))
                ]))),
      );

  Widget _landing() => ListView(padding: const EdgeInsets.all(18), children: [
        Container(
            padding: const EdgeInsets.all(22),
            decoration: ProStudioTheme.panelDecoration(radius: 18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                  width: 54,
                  height: 54,
                  decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: _aurora)),
                  child: const Icon(Icons.photo_camera_back_rounded,
                      color: Colors.white, size: 28)),
              const SizedBox(height: 18),
              const Text('Your creative space',
                  style: TextStyle(
                      color: _ink, fontWeight: FontWeight.w900, fontSize: 24)),
              const SizedBox(height: 5),
              const Text(
                  'Make thoughtful edits, keep every step reversible, and export at full resolution.',
                  style: TextStyle(color: _muted, height: 1.5)),
              const SizedBox(height: 18),
              SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF6C47FF),
                          padding: const EdgeInsets.symmetric(vertical: 14)),
                      onPressed: _openGallery,
                      icon: const Icon(Icons.photo_library_rounded),
                      label: const Text('Open from Gallery'))),
              const SizedBox(height: 9),
              OutlinedButton.icon(
                  onPressed: widget.onEditLastCreation,
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Edit Last AI Creation')),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  onPressed: _showProjects,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Recent Projects'))
            ])),
        const SizedBox(height: 18),
        const Text('A bright workspace for your photos',
            style: TextStyle(
                color: _ink, fontWeight: FontWeight.w800, fontSize: 17))
      ]);

  Widget _toolRail() => SizedBox(
      height: 76,
      child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          scrollDirection: Axis.horizontal,
          itemCount: _tools.length,
          separatorBuilder: (_, index) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final item = _tools[index];
            final active = _tool == item.$1;
            return GestureDetector(
                onTap: () => setState(() => _tool = item.$1),
                child: Container(
                    width: 78,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                        color: active
                            ? ProStudioTheme.raised
                            : ProStudioTheme.panel,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: active ? item.$3 : ProStudioTheme.border,
                            width: active ? 1.5 : 1)),
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                  color: item.$3.withValues(alpha: .13),
                                  borderRadius: BorderRadius.circular(10)),
                              child: Icon(item.$2, color: item.$3, size: 18)),
                          const SizedBox(height: 3),
                          Text(item.$1.split(' ').first,
                              style: const TextStyle(
                                  color: _muted,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700))
                        ])));
          }));

  Widget _controlPanel() {
    final accent = _tools.firstWhere((item) => item.$1 == _tool).$3;
    return Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxHeight: 270),
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        decoration: ProStudioTheme.panelDecoration(radius: 16),
        child: SingleChildScrollView(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(_tool,
                    style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w900,
                        fontSize: 15))),
            if (_tool == 'Filters & LUTs')
              TextButton.icon(
                  onPressed: _importLut,
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('Load .cube'))
          ]),
          if (_sliders.containsKey(_tool))
            ..._sliders[_tool]!.map((name) => _slider(name, accent)),
          if (_tool == 'Color & HSL') _hslControls(accent),
          if (_tool == 'RGB Curves') _curveControls(accent),
          if (_tool == 'Filters & LUTs') _filterControls(accent),
          if (_tool == 'Crop & Transform') _cropControls(accent),
          if (_tool == 'Layers') _layersControls(accent),
          if (_tool == 'Text') _textControls(accent),
          if (_tool == 'Brush') _brushControls(accent),
          if (_tool == 'AI Magic') _aiControls(accent)
        ])));
  }

  Widget _slider(String name, Color accent) {
    final value = _document.adjustments[name] ?? 0;
    final bounds =
        (name == 'Exposure' || name == 'Temperature' || name == 'Tint')
            ? (-100.0, 100.0)
            : (-100.0, 100.0);
    return Row(children: [
      SizedBox(
          width: 105,
          child: Text(name,
              style: const TextStyle(
                  color: _muted, fontSize: 11, fontWeight: FontWeight.w700))),
      Expanded(
          child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  activeTrackColor: accent),
              child: Slider(
                  value: value.clamp(bounds.$1, bounds.$2),
                  min: bounds.$1,
                  max: bounds.$2,
                  onChanged: (next) => _update(
                      _document.updateAdjustment(name, next),
                      '$name adjustment',
                      history: false),
                  onChangeEnd: (_) => _update(_document, '$name adjustment')))),
      SizedBox(
          width: 36,
          child: Text(value.round().toString(),
              textAlign: TextAlign.end,
              style: const TextStyle(color: _muted, fontSize: 10)))
    ]);
  }

  Widget _hslControls(Color accent) => Column(children: [
        SizedBox(
            height: 36,
            child: ListView(
                scrollDirection: Axis.horizontal,
                children: _channels
                    .map((channel) => Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: ChoiceChip(
                            label: Text(channel),
                            selected: channel == _hslChannel,
                            onSelected: (_) =>
                                setState(() => _hslChannel = channel),
                            selectedColor: accent.withValues(alpha: .15))))
                    .toList())),
        ...['Hue', 'Saturation', 'Luminance'].map((axis) {
          final value = _document.hsl[_hslChannel]?[axis] ?? 0;
          return Row(children: [
            SizedBox(
                width: 78,
                child: Text(axis,
                    style: const TextStyle(color: _muted, fontSize: 11))),
            Expanded(
                child: Slider(
                    value: value,
                    min: -100,
                    max: 100,
                    activeColor: accent,
                    onChanged: (next) => _update(
                        _document.updateHsl(_hslChannel, axis, next),
                        '$_hslChannel $axis',
                        history: false),
                    onChangeEnd: (_) =>
                        _update(_document, '$_hslChannel $axis'))),
            Text(value.round().toString(),
                style: const TextStyle(color: _muted, fontSize: 10))
          ]);
        })
      ]);

  Widget _curveControls(Color accent) {
    final channels = ['RGB', 'R', 'G', 'B'];
    var channel = 'RGB';
    return StatefulBuilder(
        builder: (context, refresh) => Column(children: [
              Row(
                children: channels
                    .map((value) => TextButton(
                        onPressed: () => refresh(() => channel = value),
                        child: Text(value,
                            style: TextStyle(
                                color: value == channel ? accent : _muted,
                                fontWeight: FontWeight.w900))))
                    .toList(),
              ),
              SizedBox(
                  key: _curveKey,
                  height: 125,
                  child: GestureDetector(
                      onPanUpdate: (details) {
                        final box = _curveKey.currentContext?.findRenderObject()
                            as RenderBox?;
                        if (box == null) return;
                        final point = [
                          clampUnit(details.localPosition.dx / box.size.width),
                          clampUnit(
                              1 - details.localPosition.dy / box.size.height)
                        ];
                        final points = [
                          ...(_document.curves[channel] ?? defaultCurve())
                        ];
                        final nearest = points
                            .indexWhere((p) => (p[0] - point[0]).abs() < .12);
                        if (nearest > 0 && nearest < points.length - 1) {
                          points[nearest] = point;
                        } else {
                          points.add(point);
                        }
                        _update(_document.updateCurve(channel, points),
                            'Curve $channel',
                            history: false);
                      },
                      child: CustomPaint(
                          painter: _CurvePainter(
                              _document.curves[channel] ?? defaultCurve(),
                              accent),
                          child: const SizedBox.expand()))),
              Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                      onPressed: () => _update(
                          _document.updateCurve(channel, defaultCurve()),
                          'Reset $channel curve'),
                      child: const Text('Reset Channel')))
            ]));
  }

  Widget _filterControls(Color accent) => Column(children: [
        Wrap(
            spacing: 7,
            runSpacing: 7,
            children: studioPresetNames
                .map((name) => ChoiceChip(
                    label: Text(name),
                    selected: _document.preset == name,
                    onSelected: (_) => _update(
                        PhotoEditDocument(
                            adjustments: _document.adjustments,
                            hsl: _document.hsl,
                            curves: _document.curves,
                            preset: name,
                            presetIntensity: _document.presetIntensity,
                            rotation: _document.rotation,
                            straighten: _document.straighten,
                            flipHorizontal: _document.flipHorizontal,
                            flipVertical: _document.flipVertical,
                            cropRatio: _document.cropRatio,
                            layers: _document.layers,
                            lutSize: _document.lutSize,
                            lutData: _document.lutData),
                        name)))
                .toList()),
        Row(children: [
          const Text('Intensity', style: TextStyle(color: _muted)),
          Expanded(
              child: Slider(
                  value: _document.presetIntensity,
                  min: 0,
                  max: 1,
                  activeColor: accent,
                  onChanged: (value) => _update(
                      PhotoEditDocument(
                          adjustments: _document.adjustments,
                          hsl: _document.hsl,
                          curves: _document.curves,
                          preset: _document.preset,
                          presetIntensity: value,
                          rotation: _document.rotation,
                          straighten: _document.straighten,
                          flipHorizontal: _document.flipHorizontal,
                          flipVertical: _document.flipVertical,
                          cropRatio: _document.cropRatio,
                          layers: _document.layers,
                          lutSize: _document.lutSize,
                          lutData: _document.lutData),
                      'Preset intensity',
                      history: false),
                  onChangeEnd: (_) => _update(_document, 'Preset intensity')))
        ]),
        if (_document.lutSize > 0)
          Text('Custom ${_document.lutSize}³ LUT loaded',
              style: const TextStyle(color: _muted))
      ]);

  Widget _cropControls(Color accent) => Column(children: [
        Wrap(
            spacing: 6,
            children: ['Free', '1:1', '4:5', '3:4', '9:16', '16:9']
                .map((value) => ChoiceChip(
                    label: Text(value),
                    selected: _document.cropRatio == value,
                    onSelected: (_) => _update(
                        PhotoEditDocument(
                            adjustments: _document.adjustments,
                            hsl: _document.hsl,
                            curves: _document.curves,
                            preset: _document.preset,
                            presetIntensity: _document.presetIntensity,
                            rotation: _document.rotation,
                            straighten: _document.straighten,
                            flipHorizontal: _document.flipHorizontal,
                            flipVertical: _document.flipVertical,
                            cropRatio: value,
                            layers: _document.layers,
                            lutSize: _document.lutSize,
                            lutData: _document.lutData),
                        'Crop $value')))
                .toList()),
        Wrap(spacing: 6, children: [
          IconButton(
              onPressed: () =>
                  _transform(rotation: (_document.rotation + 90) % 360),
              icon: const Icon(Icons.rotate_90_degrees_ccw_rounded)),
          IconButton(
              onPressed: () =>
                  _transform(flipHorizontal: !_document.flipHorizontal),
              icon: const Icon(Icons.flip_rounded)),
          IconButton(
              onPressed: () =>
                  _transform(flipVertical: !_document.flipVertical),
              icon: const Icon(Icons.flip_camera_android_rounded))
        ]),
        Row(children: [
          const SizedBox(
              width: 105,
              child: Text('Straighten',
                  style: TextStyle(color: _muted, fontSize: 11))),
          Expanded(
              child: Slider(
                  value: _document.straighten.clamp(-45, 45),
                  min: -45,
                  max: 45,
                  activeColor: accent,
                  onChanged: (value) => _transform(straighten: value),
                  onChangeEnd: (_) => _update(_document, 'Straighten'))),
          Text(_document.straighten.toStringAsFixed(0),
              style: const TextStyle(color: _muted, fontSize: 10)),
        ])
      ]);

  void _transform(
      {int? rotation,
      double? straighten,
      bool? flipHorizontal,
      bool? flipVertical}) {
    final d = _document;
    _update(
        PhotoEditDocument(
            adjustments: d.adjustments,
            hsl: d.hsl,
            curves: d.curves,
            preset: d.preset,
            presetIntensity: d.presetIntensity,
            rotation: rotation ?? d.rotation,
            straighten: straighten ?? d.straighten,
            flipHorizontal: flipHorizontal ?? d.flipHorizontal,
            flipVertical: flipVertical ?? d.flipVertical,
            cropRatio: d.cropRatio,
            layers: d.layers,
            backgroundColor: d.backgroundColor,
            lutSize: d.lutSize,
            lutData: d.lutData),
        'Transform');
  }

  Widget _layersControls(Color accent) => Column(children: [
        Wrap(spacing: 6, children: [
          ActionChip(
              avatar: const Icon(Icons.title_rounded, size: 16),
              label: const Text('Add text'),
              onPressed: _addText),
          ActionChip(
              avatar: const Icon(Icons.add_photo_alternate_outlined, size: 16),
              label: const Text('Overlay image'),
              onPressed: _addOverlay),
          ActionChip(
              avatar: const Icon(Icons.circle_outlined, size: 16),
              label: const Text('Circle'),
              onPressed: () => _update(
                  _withLayers([
                    ..._document.layers,
                    EditorLayer(
                        id: DateTime.now().microsecondsSinceEpoch.toString(),
                        type: 'shape',
                        name: 'Circle',
                        color: 0xFFFF7A18)
                  ]),
                  'Added circle'))
        ]),
        ..._document.layers.asMap().entries.map((entry) => Column(children: [
              Row(children: [
                Icon(
                    entry.value.type == 'text'
                        ? Icons.title_rounded
                        : Icons.layers_rounded,
                    color: accent,
                    size: 18),
                Expanded(
                    child: Text(entry.value.name,
                        style: const TextStyle(color: _ink),
                        overflow: TextOverflow.ellipsis)),
                IconButton(
                    onPressed: () {
                      final list = [..._document.layers];
                      list[entry.key] =
                          entry.value.copyWith(visible: !entry.value.visible);
                      _update(_withLayers(list), 'Layer visibility');
                    },
                    icon: Icon(
                        entry.value.visible
                            ? Icons.visibility
                            : Icons.visibility_off,
                        color: _muted)),
                IconButton(
                    onPressed: () {
                      final list = [..._document.layers];
                      list[entry.key] =
                          entry.value.copyWith(locked: !entry.value.locked);
                      _update(_withLayers(list), 'Layer lock');
                    },
                    icon: Icon(
                        entry.value.locked
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        color: _muted)),
                IconButton(
                    onPressed: () {
                      final list = [..._document.layers]..removeAt(entry.key);
                      _update(_withLayers(list), 'Removed layer');
                    },
                    icon: const Icon(Icons.delete_outline_rounded,
                        color: Color(0xFFEF4444)))
              ]),
              Row(children: [
                const SizedBox(
                    width: 48,
                    child: Text('Opacity',
                        style: TextStyle(color: _muted, fontSize: 9))),
                Expanded(
                    child: Slider(
                        value: entry.value.opacity.clamp(0, 1),
                        min: 0,
                        max: 1,
                        activeColor: accent,
                        onChanged: (value) {
                          final list = [..._document.layers];
                          list[entry.key] =
                              entry.value.copyWith(opacity: value);
                          _update(_withLayers(list), 'Layer opacity',
                              history: false);
                        },
                        onChangeEnd: (_) =>
                            _update(_document, 'Layer opacity'))),
                Text('${(entry.value.opacity * 100).round()}%',
                    style: const TextStyle(color: _muted, fontSize: 9))
              ]),
              if (entry.value.type == 'image')
                Align(
                    alignment: Alignment.centerRight,
                    child: DropdownButton<String>(
                        value: entry.value.blendMode,
                        isDense: true,
                        items: const [
                          'Normal',
                          'Multiply',
                          'Screen',
                          'Overlay',
                          'Soft Light',
                          'Hard Light'
                        ]
                            .map((mode) => DropdownMenuItem(
                                value: mode, child: Text(mode)))
                            .toList(),
                        onChanged: (mode) {
                          if (mode == null) return;
                          final list = [..._document.layers];
                          list[entry.key] =
                              entry.value.copyWith(blendMode: mode);
                          _update(_withLayers(list), 'Layer blend mode');
                        }))
            ]))
      ]);
  Widget _textControls(Color accent) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FilledButton.tonalIcon(
            onPressed: _addText,
            icon: const Icon(Icons.add),
            label: const Text('Add typography')),
        const Text('Tap the layer list to manage visibility and opacity.',
            style: TextStyle(color: _muted, fontSize: 11))
      ]);
  Widget _brushControls(Color accent) => Column(children: [
        Row(children: [
          const SizedBox(
              width: 70,
              child: Text('Brush size',
                  style: TextStyle(color: _muted, fontSize: 10))),
          Expanded(
              child: Slider(
                  value: _brushSize,
                  min: 1,
                  max: 40,
                  activeColor: accent,
                  onChanged: (value) => setState(() => _brushSize = value)))
        ]),
        Wrap(
            spacing: 8,
            children: _swatches
                .map((color) => GestureDetector(
                    onTap: () => setState(() => _brushColor = color),
                    child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                            color: Color(color),
                            shape: BoxShape.circle,
                            border:
                                Border.all(color: const Color(0xFFE2E8F0))))))
                .toList())
      ]);

  List<double> _normalizedPoint(Offset point) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || box.size.isEmpty) return const [.5, .5];
    return [
      clampUnit(point.dx / box.size.width),
      clampUnit(point.dy / box.size.height)
    ];
  }

  void _commitBrush() {
    if (_activeStroke.length < 2) {
      setState(() => _activeStroke = []);
      return;
    }
    final layer = EditorLayer(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      type: 'brush',
      name: 'Brush stroke',
      color: _brushColor,
      points: _activeStroke,
      scale: _brushSize / 4,
    );
    setState(() => _activeStroke = []);
    _update(_withLayers([..._document.layers, layer]), 'Brush stroke');
  }

  void _setBackground(int? color) {
    final d = _document;
    _update(
        PhotoEditDocument(
          adjustments: d.adjustments,
          hsl: d.hsl,
          curves: d.curves,
          preset: d.preset,
          presetIntensity: d.presetIntensity,
          rotation: d.rotation,
          straighten: d.straighten,
          flipHorizontal: d.flipHorizontal,
          flipVertical: d.flipVertical,
          cropRatio: d.cropRatio,
          layers: d.layers,
          backgroundColor: color,
          lutSize: d.lutSize,
          lutData: d.lutData,
        ),
        color == null ? 'Transparent background' : 'Background color');
  }

  Widget _aiControls(Color accent) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(
            'Make a quick local clarity adjustment or set a solid background.',
            style: TextStyle(color: _muted, fontSize: 11)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(
              onPressed: () => _update(
                  _document.updateAdjustment('Sharpen / Clarity',
                      (_document.adjustments['Sharpen / Clarity'] ?? 0) + 18),
                  'Smart clarity'),
              icon: const Icon(Icons.auto_fix_high_rounded),
              label: const Text('Local Clarity')),
        ]),
        const Text('Optional solid background',
            style: TextStyle(color: _muted, fontSize: 10)),
        Wrap(
          spacing: 7,
          children: [
            ..._swatches.take(8).map((value) => GestureDetector(
                  onTap: () => _setBackground(value),
                  child: Container(
                    width: 25,
                    height: 25,
                    decoration: BoxDecoration(
                      color: Color(value),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                  ),
                )),
            TextButton(
                onPressed: () => _setBackground(null),
                child: const Text('Transparent')),
          ],
        )
      ]);
}

class _BrushDraftPainter extends CustomPainter {
  final List<List<double>> points;
  final Color color;
  final double width;
  const _BrushDraftPainter(this.points, this.color, this.width);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = color.withValues(alpha: .9)
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (var index = 1; index < points.length; index++) {
      canvas.drawLine(
        Offset(points[index - 1][0] * size.width,
            points[index - 1][1] * size.height),
        Offset(points[index][0] * size.width, points[index][1] * size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrushDraftPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.color != color ||
      oldDelegate.width != width;
}

class _CurvePainter extends CustomPainter {
  final List<List<double>> points;
  final Color accent;
  const _CurvePainter(this.points, this.accent);
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final p = size.width * i / 4;
      canvas.drawLine(Offset(p, 0), Offset(p, size.height), grid);
      canvas.drawLine(Offset(0, p * size.height / size.width),
          Offset(size.width, p * size.height / size.width), grid);
    }
    final path = Path();
    final sorted = [...points]..sort((a, b) => a[0].compareTo(b[0]));
    for (var i = 0; i < sorted.length; i++) {
      final p =
          Offset(sorted[i][0] * size.width, (1 - sorted[i][1]) * size.height);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round);
    for (final point in sorted) {
      canvas.drawCircle(
          Offset(point[0] * size.width, (1 - point[1]) * size.height),
          4,
          Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.accent != accent;
}
