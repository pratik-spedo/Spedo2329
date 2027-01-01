import 'dart:convert';

class VideoEditorClip {
  final String id;
  final String path;
  final int trimStartMs;
  final int trimEndMs;
  final double speed;
  final double volume;
  final double brightness;
  final double contrast;
  final double saturation;
  final double exposure;
  final String preset;
  final int quarterTurns;
  final bool flipH;
  final bool flipV;
  final bool muted;

  const VideoEditorClip({
    required this.id,
    required this.path,
    this.trimStartMs = 0,
    this.trimEndMs = -1,
    this.speed = 1,
    this.volume = 1,
    this.brightness = 0,
    this.contrast = 1,
    this.saturation = 1,
    this.exposure = 0,
    this.preset = 'none',
    this.quarterTurns = 0,
    this.flipH = false,
    this.flipV = false,
    this.muted = false,
  });

  VideoEditorClip copyWith(
          {String? id,
          int? trimStartMs,
          int? trimEndMs,
          double? speed,
          double? volume,
          double? brightness,
          double? contrast,
          double? saturation,
          double? exposure,
          String? preset,
          int? quarterTurns,
          bool? flipH,
          bool? flipV,
          bool? muted}) =>
      VideoEditorClip(
          id: id ?? this.id,
          path: path,
          trimStartMs: trimStartMs ?? this.trimStartMs,
          trimEndMs: trimEndMs ?? this.trimEndMs,
          speed: speed ?? this.speed,
          volume: volume ?? this.volume,
          brightness: brightness ?? this.brightness,
          contrast: contrast ?? this.contrast,
          saturation: saturation ?? this.saturation,
          exposure: exposure ?? this.exposure,
          preset: preset ?? this.preset,
          quarterTurns: quarterTurns ?? this.quarterTurns,
          flipH: flipH ?? this.flipH,
          flipV: flipV ?? this.flipV,
          muted: muted ?? this.muted);

  Map<String, Object?> toJson() => {
        'id': id,
        'path': path,
        'trimStartMs': trimStartMs,
        'trimEndMs': trimEndMs,
        'speed': speed,
        'volume': volume,
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'exposure': exposure,
        'preset': preset,
        'quarterTurns': quarterTurns,
        'flipH': flipH,
        'flipV': flipV,
        'muted': muted
      };

  factory VideoEditorClip.fromJson(Map<String, Object?> json) =>
      VideoEditorClip(
          id: json['id'] as String? ??
              DateTime.now().microsecondsSinceEpoch.toString(),
          path: json['path'] as String? ?? '',
          trimStartMs: (json['trimStartMs'] as num?)?.toInt() ?? 0,
          trimEndMs: (json['trimEndMs'] as num?)?.toInt() ?? -1,
          speed: (json['speed'] as num?)?.toDouble() ?? 1,
          volume: (json['volume'] as num?)?.toDouble() ?? 1,
          brightness: (json['brightness'] as num?)?.toDouble() ?? 0,
          contrast: (json['contrast'] as num?)?.toDouble() ?? 1,
          saturation: (json['saturation'] as num?)?.toDouble() ?? 1,
          exposure: (json['exposure'] as num?)?.toDouble() ?? 0,
          preset: json['preset'] as String? ?? 'none',
          quarterTurns: (json['quarterTurns'] as num?)?.toInt() ?? 0,
          flipH: json['flipH'] == true,
          flipV: json['flipV'] == true,
          muted: json['muted'] == true);
}

class VideoEditorText {
  final String id;
  final String text;
  final int startMs;
  final int endMs;
  final String style;
  const VideoEditorText(
      {required this.id,
      required this.text,
      required this.startMs,
      required this.endMs,
      this.style = 'caption'});
  Map<String, Object?> toJson() => {
        'id': id,
        'text': text,
        'startMs': startMs,
        'endMs': endMs,
        'style': style
      };
  factory VideoEditorText.fromJson(Map<String, Object?> json) =>
      VideoEditorText(
          id: json['id'] as String? ?? '',
          text: json['text'] as String? ?? '',
          startMs: (json['startMs'] as num?)?.toInt() ?? 0,
          endMs: (json['endMs'] as num?)?.toInt() ?? 3000,
          style: json['style'] as String? ?? 'caption');
}

class VideoEditorProject {
  final String id;
  final String name;
  final DateTime updatedAt;
  final List<VideoEditorClip> clips;
  final List<VideoEditorText> texts;
  final String? musicPath;
  final double musicVolume;
  final double aspectRatio;

  const VideoEditorProject(
      {required this.id,
      required this.name,
      required this.updatedAt,
      this.clips = const [],
      this.texts = const [],
      this.musicPath,
      this.musicVolume = 0.7,
      this.aspectRatio = 9 / 16});

  VideoEditorProject copyWith(
          {String? name,
          DateTime? updatedAt,
          List<VideoEditorClip>? clips,
          List<VideoEditorText>? texts,
          String? musicPath,
          double? musicVolume,
          double? aspectRatio}) =>
      VideoEditorProject(
          id: id,
          name: name ?? this.name,
          updatedAt: updatedAt ?? DateTime.now(),
          clips: clips ?? this.clips,
          texts: texts ?? this.texts,
          musicPath: musicPath ?? this.musicPath,
          musicVolume: musicVolume ?? this.musicVolume,
          aspectRatio: aspectRatio ?? this.aspectRatio);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'clips': clips.map((clip) => clip.toJson()).toList(),
        'texts': texts.map((text) => text.toJson()).toList(),
        'musicPath': musicPath,
        'musicVolume': musicVolume,
        'aspectRatio': aspectRatio
      };
  String encode() => jsonEncode(toJson());
  factory VideoEditorProject.fromJson(Map<String, Object?> json) =>
      VideoEditorProject(
          id: json['id'] as String? ??
              DateTime.now().microsecondsSinceEpoch.toString(),
          name: json['name'] as String? ?? 'Untitled project',
          updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
              DateTime.now(),
          clips: (json['clips'] as List? ?? [])
              .whereType<Map>()
              .map(
                  (v) => VideoEditorClip.fromJson(Map<String, Object?>.from(v)))
              .toList(),
          texts: (json['texts'] as List? ?? [])
              .whereType<Map>()
              .map(
                  (v) => VideoEditorText.fromJson(Map<String, Object?>.from(v)))
              .toList(),
          musicPath: json['musicPath'] as String?,
          musicVolume: (json['musicVolume'] as num?)?.toDouble() ?? 0.7,
          aspectRatio: (json['aspectRatio'] as num?)?.toDouble() ?? 9 / 16);
}
