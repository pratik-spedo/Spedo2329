import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:spedo_ai/models/video_editor_models.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';
import 'package:spedo_ai/services/voice_pool_store.dart';

class VideoEditorService {
  static const _channel = MethodChannel('com.spedo.ai/video_editor');
  final VoicePoolStore _poolStore;
  void Function(double progress)? _onExportProgress;

  VideoEditorService({VoicePoolStore? poolStore})
      : _poolStore = poolStore ?? VoicePoolStore() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onExportProgress') {
        final progress = call.arguments as num?;
        if (progress != null) _onExportProgress?.call(progress / 100);
      }
      return null;
    });
  }

  Future<Directory> _projectDirectory() async {
    final root = await getApplicationDocumentsDirectory();
    final directory =
        Directory('${root.path}${Platform.pathSeparator}video_projects');
    await directory.create(recursive: true);
    return directory;
  }

  Future<List<VideoEditorProject>> recentProjects() async {
    final directory = await _projectDirectory();
    final projects = <VideoEditorProject>[];
    await for (final entity in directory.list()) {
      if (entity is! File || !entity.path.endsWith('.spedovid.json')) continue;
      try {
        projects.add(VideoEditorProject.fromJson(
            jsonDecode(await entity.readAsString()) as Map<String, Object?>));
      } catch (_) {
        // Ignore an incomplete autosave and preserve all other projects.
      }
    }
    projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return projects;
  }

  Future<void> saveProject(VideoEditorProject project) async {
    final directory = await _projectDirectory();
    final target = File(
        '${directory.path}${Platform.pathSeparator}${project.id}.spedovid.json');
    final temporary = File('${target.path}.tmp');
    await temporary.writeAsString(project.encode(), flush: true);
    if (await target.exists()) await target.delete();
    await temporary.rename(target.path);
  }

  Future<String?> pickVideo() async {
    final result = await FilePicker.platform
        .pickFiles(type: FileType.video, allowMultiple: false);
    return result?.files.single.path;
  }

  Future<String?> pickAudio() async {
    final result = await FilePicker.platform
        .pickFiles(type: FileType.audio, allowMultiple: false);
    return result?.files.single.path;
  }

  Future<String> export(VideoEditorProject project,
      {required String quality,
      required String format,
      required void Function(double progress) onProgress}) async {
    _onExportProgress = onProgress;
    onProgress(0);
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('export', {
        'project': project.toJson(),
        'quality': quality,
        'format': format,
      });
      final path = result?['path'] as String?;
      if (path == null || path.isEmpty) {
        throw StateError('Video export did not return a file.');
      }
      onProgress(1);
      return path;
    } finally {
      _onExportProgress = null;
    }
  }

  Future<String?> extractAudio(String videoPath) async =>
      _channel.invokeMethod<String>('extractAudio', {'path': videoPath});

  Future<bool> saveVideoToGallery(String path) async =>
      await _channel.invokeMethod<bool>('saveVideoToGallery', {'path': path}) ??
      false;

  Future<List<VideoEditorText>> autoCaptions(String videoPath) async {
    final accounts = await _poolStore.load();
    final groqAccounts = accounts
        .where((a) =>
            a.provider == VoicePoolProvider.groq &&
            a.enabled &&
            !a.isCoolingDown &&
            a.apiKey.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.priority.compareTo(b.priority));
    if (groqAccounts.isEmpty) {
      throw StateError(
          'Connect an active Groq account in AI API Pool to create captions.');
    }
    final file = File(videoPath);
    if (!await file.exists()) {
      throw StateError('The selected video file is no longer available.');
    }
    Object? lastError;
    for (final account in groqAccounts) {
      try {
        final request = http.MultipartRequest('POST',
            Uri.https('api.groq.com', '/openai/v1/audio/transcriptions'))
          ..headers['Authorization'] = 'Bearer ${account.apiKey}'
          ..fields['model'] = 'whisper-large-v3-turbo'
          ..fields['response_format'] = 'verbose_json'
          ..fields['timestamp_granularities[]'] = 'segment'
          ..files.add(await http.MultipartFile.fromPath('file', file.path));
        final streamed =
            await request.send().timeout(const Duration(minutes: 4));
        final response = await http.Response.fromStream(streamed);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(
              'Groq transcription failed (${response.statusCode}).');
        }
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final segments = body['segments'] as List? ?? const [];
        final captions = <VideoEditorText>[];
        for (final raw in segments) {
          if (raw is! Map) continue;
          final text = (raw['text'] as String? ?? '').trim();
          if (text.isEmpty) continue;
          final start = ((raw['start'] as num?)?.toDouble() ?? 0) * 1000;
          final end =
              ((raw['end'] as num?)?.toDouble() ?? start / 1000 + 2) * 1000;
          captions.add(VideoEditorText(
              id: '${DateTime.now().microsecondsSinceEpoch}_${captions.length}',
              text: text,
              startMs: max(0, start.round()),
              endMs: max(start.round() + 500, end.round())));
        }
        if (captions.isEmpty) {
          throw const FormatException('No speech was found in this video.');
        }
        return captions;
      } catch (error) {
        lastError = error;
      }
    }
    throw StateError(
        'Could not generate captions with the connected Groq keys. $lastError');
  }
}
