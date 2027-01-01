import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:spedo_ai/models/video_editor_models.dart';
import 'package:spedo_ai/services/video_editor_service.dart';
import 'package:spedo_ai/services/studio_ai_director_service.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/ui/voice_pool/voice_pool_screen.dart';
import 'package:spedo_ai/theme/pro_studio_theme.dart';

class SpedoVideoEditorScreen extends StatefulWidget {
  const SpedoVideoEditorScreen({super.key});
  @override
  State<SpedoVideoEditorScreen> createState() => _SpedoVideoEditorScreenState();
}

class _SpedoVideoEditorScreenState extends State<SpedoVideoEditorScreen> {
  final _service = VideoEditorService();
  final _director = StudioAiDirectorService();
  VideoEditorProject? _aiUndoProject;
  bool _directorBusy = false;
  List<VideoEditorProject> _recent = [];
  VideoEditorProject? _project;
  VideoPlayerController? _player;
  final List<VideoEditorProject> _undo = [];
  final List<VideoEditorProject> _redo = [];
  bool _loading = true;
  bool _busy = false;
  double _progress = 0;
  String _quality = '1080p';
  String _format = 'MP4';
  String? _error;
  bool _showSafeZones = false;

  static const _ink = ProStudioTheme.text;
  static const _muted = ProStudioTheme.muted;
  static const _pink = ProStudioTheme.pink;
  static const _violet = ProStudioTheme.violet;
  static const _cyan = ProStudioTheme.cyan;

  @override
  void initState() {
    super.initState();
    unawaited(_loadProjects());
  }

  Future<void> _loadProjects() async {
    try {
      _recent = await _service.recentProjects();
    } catch (error) {
      _error = '$error';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _newProject() async {
    final path = await _service.pickVideo();
    if (path == null || !mounted) return;
    final project = VideoEditorProject(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: _basename(path),
        updatedAt: DateTime.now(),
        clips: [
          VideoEditorClip(
              id: 'clip_${DateTime.now().microsecondsSinceEpoch}', path: path)
        ]);
    await _open(project);
  }

  Future<void> _open(VideoEditorProject project) async {
    _player?.removeListener(_playerChanged);
    await _player?.dispose();
    final existing =
        project.clips.where((clip) => File(clip.path).existsSync()).toList();
    if (existing.isEmpty) {
      _message('The source video is unavailable. Pick it again to continue.');
      return;
    }
    _project = project.copyWith(clips: existing);
    _player = VideoPlayerController.file(File(existing.first.path));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _player!.initialize();
      _player!.addListener(_playerChanged);
    } catch (error) {
      _error = 'Could not open this video: $error';
    }
    if (mounted) setState(() => _loading = false);
    await _save();
  }

  void _playerChanged() {
    if (mounted) setState(() {});
  }

  void _snapshot() {
    if (_project != null) {
      _undo.add(_project!);
      if (_undo.length > 30) _undo.removeAt(0);
      _redo.clear();
    }
  }

  void _change(VideoEditorProject Function(VideoEditorProject) update) {
    final current = _project;
    if (current == null) return;
    _snapshot();
    setState(() => _project = update(current));
    unawaited(_save());
  }

  Future<void> _save() async {
    final value = _project;
    if (value == null) return;
    try {
      await _service.saveProject(value);
      _recent = await _service.recentProjects();
    } catch (error) {
      _message('Autosave failed: $error');
    }
  }

  void _undoEdit() {
    if (_undo.isEmpty || _project == null) return;
    _redo.add(_project!);
    setState(() => _project = _undo.removeLast());
    unawaited(_save());
  }

  void _redoEdit() {
    if (_redo.isEmpty || _project == null) return;
    _undo.add(_project!);
    setState(() => _project = _redo.removeLast());
    unawaited(_save());
  }

  Future<void> _addClip() async {
    final path = await _service.pickVideo();
    if (path == null) return;
    _change((p) => p.copyWith(clips: [
          ...p.clips,
          VideoEditorClip(
              id: 'clip_${DateTime.now().microsecondsSinceEpoch}', path: path)
        ]));
    await _open(_project!);
  }

  Future<void> _addMusic() async {
    final path = await _service.pickAudio();
    if (path == null) return;
    _change((p) => p.copyWith(musicPath: path));
  }

  Future<void> _addText({bool caption = false}) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(caption ? 'Add timed caption' : 'Add text overlay'),
                content: TextField(
                    controller: controller,
                    maxLines: 3,
                    autofocus: true,
                    decoration:
                        const InputDecoration(hintText: 'Type your text')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, controller.text.trim()),
                      child: const Text('Add'))
                ]));
    controller.dispose();
    if (text == null || text.isEmpty || _project == null) return;
    final now = _player?.value.position.inMilliseconds ?? 0;
    _change((p) => p.copyWith(texts: [
          ...p.texts,
          VideoEditorText(
              id: 'text_${DateTime.now().microsecondsSinceEpoch}',
              text: text,
              startMs: now,
              endMs: now + 3500,
              style: caption ? 'caption' : 'title')
        ]));
  }

  Future<void> _autoCaptions() async {
    final p = _project;
    if (p == null || p.clips.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final captions = await _service.autoCaptions(p.clips.first.path);
      _change((project) => project.copyWith(texts: [
            ...project.texts.where((item) => item.style != 'caption'),
            ...captions
          ]));
      _message(
          '${captions.length} captions added from your Groq API Pool key.');
    } catch (error) {
      if ('$error'.contains('Connect an active Groq')) {
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const VoicePoolScreen()));
      } else {
        _message('$error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAiDirector() async {
    final promptController = TextEditingController();
    String? error;
    final provider = context.read<SpedoProvider>();
    final startingProject = _project;
    if (startingProject == null) return;
    final plan = await showModalBottomSheet<StudioAiPlan>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ProStudioTheme.panel,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: ProStudioTheme.border)),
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
                studio: 'video',
                prompt: text,
                snapshot: startingProject.toJson());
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
                            '1.25x Energetic',
                            'Cinematic Warm',
                            'Auto Captions',
                            'Trim First 5s'
                          ]
                              .map((text) => ActionChip(
                                  label: Text(text),
                                  onPressed: _directorBusy
                                      ? null
                                      : () => submit(text)))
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
                                style: const TextStyle(
                                    color: ProStudioTheme.pink))),
                        if (error!.contains('API Pool'))
                          TextButton(
                              onPressed: () async {
                                Navigator.pop(sheetContext);
                                await Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const VoicePoolScreen()));
                              },
                              child: const Text('Open AI API Pool'))
                      ],
                      const SizedBox(height: 8),
                      Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                              onPressed: _directorBusy ? null : () => submit(),
                              icon: const Icon(Icons.send_rounded),
                              label: const Text('Apply plan'))),
                    ])));
      }),
    );
    promptController.dispose();
    if (!mounted || plan == null || plan.actions.isEmpty || _project == null) {
      return;
    }
    final before = _project!;
    var next = before;
    var needsCaptions = false;
    for (final action in plan.actions) {
      final p = action.params;
      if (action.type == 'auto_captions') {
        needsCaptions = true;
        continue;
      }
      if (next.clips.isEmpty) continue;
      final clips = [...next.clips];
      final clip = clips.first;
      switch (action.type) {
        case 'speed':
          clips[0] = clip.copyWith(speed: p['value']! as double);
          break;
        case 'brightness':
          clips[0] = clip.copyWith(brightness: p['value']! as double);
          break;
        case 'contrast':
          clips[0] = clip.copyWith(contrast: p['value']! as double);
          break;
        case 'saturation':
          clips[0] = clip.copyWith(saturation: p['value']! as double);
          break;
        case 'volume':
          clips[0] = clip.copyWith(volume: p['value']! as double);
          break;
        case 'trim':
          clips[0] = clip.copyWith(
              trimStartMs: p['startMs']! as int, trimEndMs: p['endMs']! as int);
          break;
        case 'add_text':
          final now = _player?.value.position.inMilliseconds ?? 0;
          next = next.copyWith(texts: [
            ...next.texts,
            VideoEditorText(
                id: 'ai_${DateTime.now().microsecondsSinceEpoch}',
                text: p['text']! as String,
                startMs: now,
                endMs: now + 3500,
                style: 'title')
          ]);
          continue;
      }
      next = next.copyWith(clips: clips);
    }
    _aiUndoProject = before;
    _undo.add(before);
    if (_undo.length > 30) _undo.removeAt(0);
    _redo.clear();
    setState(() => _project = next);
    unawaited(_save());
    if (needsCaptions) await _autoCaptions();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(plan.summary),
          action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                final original = _aiUndoProject;
                if (original != null) {
                  _aiUndoProject = null;
                  setState(() => _project = original);
                  unawaited(_save());
                }
              })));
    }
  }

  Widget _directorButton() => Material(
      color: ProStudioTheme.raised,
      shape: const StadiumBorder(side: BorderSide(color: ProStudioTheme.cyan)),
      child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: _openAiDirector,
          child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.auto_awesome, size: 15, color: ProStudioTheme.cyan),
                SizedBox(width: 5),
                Text('Spedo AI',
                    style: TextStyle(
                        color: ProStudioTheme.text,
                        fontSize: 11,
                        fontWeight: FontWeight.w800))
              ]))));

  Future<void> _export() async {
    final p = _project;
    if (p == null) return;
    final confirmed = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (context) => _exportSheet());
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _progress = 0.03;
    });
    try {
      final path = await _service.export(p, quality: _quality, format: _format,
          onProgress: (value) {
        if (mounted) setState(() => _progress = value);
      });
      if (!mounted) return;
      final save = await _service.saveVideoToGallery(path);
      await Share.shareXFiles([XFile(path)],
          text: 'Made with Spedo Video Studio');
      _message(save
          ? 'Exported and saved to Movies/Spedo AI.'
          : 'Exported. Gallery save was not available on this device.');
    } catch (error) {
      _message('Export failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = 0;
        });
      }
    }
  }

  Widget _exportSheet() => StatefulBuilder(
      builder: (context, refresh) => Container(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 26),
          decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
          child: SafeArea(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('Export your video',
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: _ink)),
                const SizedBox(height: 18),
                _selectRow('Quality', _quality, ['720p', '1080p', '4K'],
                    (value) {
                  _quality = value;
                  refresh(() {});
                }),
                _selectRow('Format', _format, ['MP4'], (value) {
                  _format = value;
                  refresh(() {});
                }),
                const SizedBox(height: 20),
                SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                        onPressed: () => Navigator.pop(context, true),
                        icon: const Icon(Icons.ios_share_rounded),
                        label: const Text('Export video'),
                        style: FilledButton.styleFrom(
                            backgroundColor: _violet,
                            padding: const EdgeInsets.all(15))))
              ]))));

  Widget _selectRow(String label, String selected, List<String> values,
          ValueChanged<String> change) =>
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            SizedBox(
                width: 80,
                child: Text(label,
                    style: const TextStyle(
                        color: _muted, fontWeight: FontWeight.w700))),
            ...values.map((value) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                    label: Text(value),
                    selected: selected == value,
                    onSelected: (_) => change(value))))
          ]));

  @override
  Widget build(BuildContext context) => Scaffold(
      backgroundColor: ProStudioTheme.canvas,
      body: SafeArea(
          child: Stack(children: [
        _project == null ? _landing() : _editor(),
        if (_project != null)
          Positioned(top: 70, right: 4, child: _directorButton()),
      ])));

  Widget _landing() => CustomScrollView(slivers: [
        SliverToBoxAdapter(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                    colors: [_pink, _violet, _cyan]),
                                borderRadius: BorderRadius.circular(16)),
                            child: const Icon(Icons.movie_filter_rounded,
                                color: Colors.white)),
                        const SizedBox(width: 12),
                        const Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text('SPEDO VIDEO STUDIO',
                                  style: TextStyle(
                                      fontSize: 12,
                                      letterSpacing: 1.4,
                                      fontWeight: FontWeight.w900,
                                      color: _violet)),
                              Text('Your next great cut.',
                                  style: TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w900,
                                      color: _ink))
                            ]))
                      ]),
                      const SizedBox(height: 20),
                      _card(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            const Text('Make it move.',
                                style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                    color: _ink)),
                            const SizedBox(height: 5),
                            const Text(
                                'Edit videos for Reels, Shorts and stories.',
                                style: TextStyle(color: _muted)),
                            const SizedBox(height: 18),
                            SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                    onPressed: _newProject,
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Start a video project'),
                                    style: FilledButton.styleFrom(
                                        backgroundColor: _violet,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.all(15))))
                          ])),
                      const SizedBox(height: 16),
                      Row(children: [
                        Expanded(
                            child: _feature(Icons.auto_awesome, 'AI Captions',
                                'Groq API Pool', _pink)),
                        const SizedBox(width: 10),
                        Expanded(
                            child: _feature(Icons.tune_rounded, 'Timeline',
                                'Multi-track edit', _cyan))
                      ])
                    ]))),
        SliverToBoxAdapter(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                child: Row(children: [
                  const Expanded(
                      child: Text('Recent projects',
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: _ink))),
                  IconButton(
                      onPressed: _loadProjects,
                      icon: const Icon(Icons.refresh_rounded))
                ]))),
        if (_loading)
          const SliverToBoxAdapter(
              child: Center(
                  child: Padding(
                      padding: EdgeInsets.all(25),
                      child: CircularProgressIndicator())))
        else if (_recent.isEmpty)
          const SliverToBoxAdapter(
              child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Your saved edits will appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _muted))))
        else
          SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
              sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                final item = _recent[index];
                return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _card(
                        child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                    color: ProStudioTheme.raised,
                                    borderRadius: BorderRadius.circular(14)),
                                child: const Icon(Icons.video_file_rounded,
                                    color: _violet)),
                            title: Text(item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: _ink, fontWeight: FontWeight.w800)),
                            subtitle: Text(
                                '${item.clips.length} clips · ${_date(item.updatedAt)}'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _open(item))));
              }, childCount: _recent.length)))
      ]);

  Widget _editor() {
    final project = _project!;
    final player = _player;
    return Column(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
          child: Row(children: [
            IconButton(
                onPressed: () => setState(() => _project = null),
                icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(
                child: Text(project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: _ink))),
            IconButton(
                tooltip: 'Undo',
                onPressed: _undo.isEmpty ? null : _undoEdit,
                icon: const Icon(Icons.undo_rounded)),
            IconButton(
                tooltip: 'Redo',
                onPressed: _redo.isEmpty ? null : _redoEdit,
                icon: const Icon(Icons.redo_rounded)),
            IconButton(onPressed: _save, icon: const Icon(Icons.save_outlined))
          ])),
      Expanded(
          child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
              children: [
            _card(
                child: Column(children: [
              AspectRatio(
                  aspectRatio: player?.value.isInitialized == true
                      ? player!.value.aspectRatio
                      : 16 / 9,
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: player?.value.isInitialized == true
                          ? Stack(alignment: Alignment.center, children: [
                              VideoPlayer(player!),
                              if (_showSafeZones)
                                const Positioned.fill(
                                    child: IgnorePointer(
                                        child: CustomPaint(
                                            painter: _SafeZonePainter()))),
                              if (project.texts
                                  .where((t) => (player
                                              .value.position.inMilliseconds >=
                                          t.startMs &&
                                      player.value.position.inMilliseconds <=
                                          t.endMs))
                                  .isNotEmpty)
                                Positioned(
                                    bottom: 18,
                                    left: 12,
                                    right: 12,
                                    child: Text(project.texts.last.text,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 19,
                                            shadows: [
                                              Shadow(
                                                  color: Colors.black,
                                                  blurRadius: 8)
                                            ]))),
                              IconButton.filled(
                                  onPressed: () => player.value.isPlaying
                                      ? player.pause()
                                      : player.play(),
                                  icon: Icon(player.value.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded))
                            ])
                          : const ColoredBox(
                              color: Color(0xFF151A29),
                              child: Center(
                                  child: Icon(Icons.movie_rounded,
                                      color: Colors.white54, size: 48))))),
              if (player?.value.isInitialized == true)
                Slider(
                    value: player!.value.position.inMilliseconds
                        .clamp(0, player.value.duration.inMilliseconds)
                        .toDouble(),
                    max: player.value.duration.inMilliseconds
                        .toDouble()
                        .clamp(1, double.infinity),
                    onChanged: (value) =>
                        player.seekTo(Duration(milliseconds: value.round())))
            ])),
            const SizedBox(height: 12),
            Row(children: [
              const Expanded(
                  child: Text('MONITOR / SOURCE', style: ProStudioTheme.mono)),
              TextButton.icon(
                  onPressed: () =>
                      setState(() => _showSafeZones = !_showSafeZones),
                  icon: Icon(
                      _showSafeZones ? Icons.crop_free : Icons.crop_square,
                      size: 15),
                  label: Text(_showSafeZones ? 'Safe zones on' : 'Safe zones'))
            ]),
            _timeline(project),
            const SizedBox(height: 12),
            _tools(project),
            if (_busy)
              Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: LinearProgressIndicator(
                      value: _progress > 0 ? _progress : null,
                      borderRadius: BorderRadius.circular(8))),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.all(8),
                  child:
                      Text(_error!, style: const TextStyle(color: Colors.red))),
          ])),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                  onPressed: _busy ? null : _export,
                  icon: const Icon(Icons.ios_share_rounded),
                  label: const Text('Export & Share'),
                  style: FilledButton.styleFrom(
                      backgroundColor: _violet,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.all(15)))))
    ]);
  }

  Widget _timeline(VideoEditorProject project) => _card(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
              child: Text('MULTI-TRACK TIMELINE',
                  style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.1,
                      color: _muted,
                      fontWeight: FontWeight.w900))),
          IconButton(
              onPressed: _addClip,
              icon:
                  const Icon(Icons.add_circle_outline_rounded, color: _violet))
        ]),
        Padding(
            padding: const EdgeInsets.only(left: 54, bottom: 2),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(
                    5,
                    (index) => Text('${index * 5}s',
                        style: ProStudioTheme.mono.copyWith(fontSize: 8))))),
        ...['VIDEO', 'TEXT + CAPTIONS', 'AUDIO'].asMap().entries.map((entry) {
          final index = entry.key;
          return Padding(
              padding: const EdgeInsets.only(top: 8),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 48,
                    child: Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: Text(entry.value,
                            style: const TextStyle(
                                fontSize: 8,
                                letterSpacing: .4,
                                fontWeight: FontWeight.w900,
                                color: _muted)))),
                Expanded(
                    child: index == 0
                        ? _clipTrack(project)
                        : index == 1
                            ? _textTrack(project)
                            : _audioTrack(project))
              ]));
        })
      ]));
  Widget _clipTrack(VideoEditorProject project) => SizedBox(
      height: 62,
      child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          buildDefaultDragHandles: true,
          itemCount: project.clips.length,
          onReorder: (oldIndex, newIndex) {
            if (newIndex > oldIndex) newIndex--;
            final list = [...project.clips];
            final clip = list.removeAt(oldIndex);
            list.insert(newIndex, clip);
            _change((p) => p.copyWith(clips: list));
            _open(_project!);
          },
          itemBuilder: (context, index) {
            final clip = project.clips[index];
            return Container(
                key: ValueKey(clip.id),
                width: 118,
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: const Color(0xFFE8E5FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _violet.withValues(alpha: .24))),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.video_file_rounded,
                          size: 17, color: _violet),
                      const Spacer(),
                      Text(_basename(clip.path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 10,
                              color: _ink,
                              fontWeight: FontWeight.w700))
                    ]));
          }));
  Widget _textTrack(VideoEditorProject p) =>
      Wrap(spacing: 5, runSpacing: 5, children: [
        for (final text in p.texts)
          InputChip(
              label:
                  Text(text.text, maxLines: 1, overflow: TextOverflow.ellipsis),
              onDeleted: () => _change((value) => value.copyWith(
                  texts: value.texts.where((t) => t.id != text.id).toList())),
              backgroundColor: text.style == 'caption'
                  ? const Color(0xFFFFE5F1)
                  : const Color(0xFFE5F7FB))
      ]);
  Widget _audioTrack(VideoEditorProject p) => p.musicPath == null
      ? const Text('No music track',
          style: TextStyle(fontSize: 11, color: _muted))
      : InputChip(
          avatar: const Icon(Icons.music_note_rounded, size: 16, color: _cyan),
          label: Text(_basename(p.musicPath!),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          onDeleted: () => _change((v) => v.copyWith(musicPath: '')));

  Widget _tools(VideoEditorProject project) => _card(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('EDITING TOOLS',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.1,
                color: _muted,
                fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _tool(Icons.content_cut_rounded, 'Split', () {
            final clip = project.clips.first;
            final at = _player?.value.position.inMilliseconds ?? 0;
            if (at <= clip.trimStartMs + 250) return;
            final list = [...project.clips];
            list.insert(
                1,
                clip.copyWith(
                    id: 'clip_${DateTime.now().microsecondsSinceEpoch}',
                    trimStartMs: at));
            list[0] = clip.copyWith(trimEndMs: at);
            _change((p) => p.copyWith(clips: list));
          }),
          _tool(Icons.copy_rounded, 'Duplicate', () {
            if (project.clips.isNotEmpty) {
              _change((p) => p.copyWith(clips: [
                    ...p.clips,
                    project.clips.last.copyWith(
                        id: 'clip_${DateTime.now().microsecondsSinceEpoch}')
                  ]));
            }
          }),
          _tool(Icons.delete_sweep_rounded, 'Ripple delete', () {
            if (project.clips.length > 1) {
              _change((p) =>
                  p.copyWith(clips: p.clips.sublist(0, p.clips.length - 1)));
            }
          }),
          _tool(Icons.speed_rounded, 'Speed', () {
            final options = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
            showModalBottomSheet<double>(
                context: context,
                builder: (context) => _choiceSheet(
                    'Playback speed',
                    options.map((v) => '$v×').toList(),
                    options.map((v) => v).toList())).then((value) {
              if (value != null) {
                _change((p) {
                  final clips = [...p.clips];
                  clips[0] = clips[0].copyWith(speed: value);
                  return p.copyWith(clips: clips);
                });
              }
            });
          }),
          _tool(
              Icons.rotate_right_rounded,
              'Rotate',
              () => _change((p) {
                    final c = [...p.clips];
                    c[0] = c[0].copyWith(quarterTurns: c[0].quarterTurns + 1);
                    return p.copyWith(clips: c);
                  })),
          _tool(Icons.text_fields_rounded, 'Text', () => _addText()),
          _tool(Icons.music_note_rounded, 'Music', _addMusic),
          _tool(Icons.auto_awesome_rounded, 'AI captions', _autoCaptions,
              accent: _pink),
        ]),
        const SizedBox(height: 12),
        Text(
            'Clip trim · ${project.clips.first.trimStartMs}–${project.clips.first.trimEndMs < 0 ? 'end' : project.clips.first.trimEndMs} ms',
            style: const TextStyle(color: _muted, fontSize: 11)),
        RangeSlider(
            values: RangeValues(
                project.clips.first.trimStartMs.toDouble().clamp(0, 10000),
                project.clips.first.trimEndMs < 0
                    ? 10000
                    : project.clips.first.trimEndMs.toDouble().clamp(
                        project.clips.first.trimStartMs.toDouble() + 500,
                        10000)),
            min: 0,
            max: 10000,
            onChanged: (value) {
              final clips = [...project.clips];
              clips[0] = clips[0].copyWith(
                  trimStartMs: value.start.round(),
                  trimEndMs: value.end.round());
              _change((p) => p.copyWith(clips: clips));
            }),
        _slider('Brightness', project.clips.first.brightness, -1, 1,
            (v) => _mapClip(project, (clip) => clip.copyWith(brightness: v))),
        _slider('Contrast', project.clips.first.contrast, 0.5, 1.8,
            (v) => _mapClip(project, (clip) => clip.copyWith(contrast: v))),
        _slider('Saturation', project.clips.first.saturation, 0, 2,
            (v) => _mapClip(project, (clip) => clip.copyWith(saturation: v))),
        _slider('Clip volume', project.clips.first.volume, 0, 1,
            (v) => _mapClip(project, (clip) => clip.copyWith(volume: v))),
      ]));
  void _mapClip(
      VideoEditorProject p, VideoEditorClip Function(VideoEditorClip) change) {
    final clips = [...p.clips];
    clips[0] = change(clips[0]);
    _change((v) => v.copyWith(clips: clips));
  }

  Widget _slider(String label, double value, double min, double max,
          ValueChanged<double> onChanged) =>
      Row(children: [
        SizedBox(
            width: 82,
            child: Text(label,
                style: const TextStyle(fontSize: 11, color: _muted))),
        Expanded(
            child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: onChanged))
      ]);

  Widget _choiceSheet(String title, List<String> labels, List<double> values) =>
      SafeArea(
          child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w900, fontSize: 19)),
            ...List.generate(
                labels.length,
                (i) => ListTile(
                    title: Text(labels[i]),
                    onTap: () => Navigator.pop(context, values[i])))
          ]));
  Widget _tool(IconData icon, String label, VoidCallback onTap,
          {Color accent = _violet}) =>
      InkWell(
          onTap: _busy ? null : onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                  color: accent.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Icon(icon, color: accent, size: 19),
                const SizedBox(height: 4),
                Text(label,
                    style: const TextStyle(
                        fontSize: 9, fontWeight: FontWeight.w800, color: _ink))
              ])));
  Widget _feature(IconData icon, String title, String subtitle, Color color) =>
      _card(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color),
        const SizedBox(height: 8),
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w900, color: _ink)),
        Text(subtitle, style: const TextStyle(fontSize: 10, color: _muted))
      ]));
  Widget _card({required Widget child}) => Container(
      padding: const EdgeInsets.all(13),
      decoration: ProStudioTheme.panelDecoration(radius: 15),
      child: child);
  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(value), behavior: SnackBarBehavior.floating));
  }

  String _basename(String path) => path.split(RegExp(r'[/\\]')).last;
  String _date(DateTime value) => '${value.month}/${value.day}/${value.year}';

  @override
  void dispose() {
    _player?.removeListener(_playerChanged);
    _player?.dispose();
    super.dispose();
  }
}

class _SafeZonePainter extends CustomPainter {
  const _SafeZonePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ProStudioTheme.cyan.withValues(alpha: .7)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    final outer = Rect.fromLTWH(
        size.width * .05, size.height * .05, size.width * .9, size.height * .9);
    final titleSafe = Rect.fromLTWH(
        size.width * .1, size.height * .1, size.width * .8, size.height * .8);
    canvas.drawRect(outer, paint);
    paint.color = ProStudioTheme.pink.withValues(alpha: .65);
    canvas.drawRect(titleSafe, paint);
    canvas.drawLine(Offset(size.width / 2, outer.top),
        Offset(size.width / 2, outer.bottom), paint..color = Colors.white24);
    canvas.drawLine(Offset(outer.left, size.height / 2),
        Offset(outer.right, size.height / 2), paint);
  }

  @override
  bool shouldRepaint(covariant _SafeZonePainter oldDelegate) => false;
}
