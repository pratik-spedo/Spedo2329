import 'dart:convert';
import 'dart:math' as math;

class EditorLayer {
  final String id;
  final String type;
  final String name;
  final bool visible;
  final bool locked;
  final double opacity;
  final String blendMode;
  final String text;
  final int color;
  final double x;
  final double y;
  final double scale;
  final double rotation;
  final List<List<double>> points;
  final String? imagePath;

  const EditorLayer({
    required this.id,
    required this.type,
    required this.name,
    this.visible = true,
    this.locked = false,
    this.opacity = 1,
    this.blendMode = 'Normal',
    this.text = '',
    this.color = 0xFF0F172A,
    this.x = .5,
    this.y = .5,
    this.scale = 1,
    this.rotation = 0,
    this.points = const [],
    this.imagePath,
  });

  EditorLayer copyWith(
          {bool? visible, bool? locked, double? opacity, String? blendMode}) =>
      EditorLayer(
        id: id,
        type: type,
        name: name,
        visible: visible ?? this.visible,
        locked: locked ?? this.locked,
        opacity: opacity ?? this.opacity,
        blendMode: blendMode ?? this.blendMode,
        text: text,
        color: color,
        x: x,
        y: y,
        scale: scale,
        rotation: rotation,
        points: points,
        imagePath: imagePath,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'visible': visible,
        'locked': locked,
        'opacity': opacity,
        'blendMode': blendMode,
        'text': text,
        'color': color,
        'x': x,
        'y': y,
        'scale': scale,
        'rotation': rotation,
        'points': points,
        'imagePath': imagePath,
      };

  factory EditorLayer.fromJson(Map<String, dynamic> json) => EditorLayer(
        id: json['id'] as String? ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        type: json['type'] as String? ?? 'text',
        name: json['name'] as String? ?? 'Layer',
        visible: json['visible'] as bool? ?? true,
        locked: json['locked'] as bool? ?? false,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1,
        blendMode: json['blendMode'] as String? ?? 'Normal',
        text: json['text'] as String? ?? '',
        color: json['color'] as int? ?? 0xFF0F172A,
        x: (json['x'] as num?)?.toDouble() ?? .5,
        y: (json['y'] as num?)?.toDouble() ?? .5,
        scale: (json['scale'] as num?)?.toDouble() ?? 1,
        rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
        points: (json['points'] as List? ?? const [])
            .map((point) =>
                (point as List).map((v) => (v as num).toDouble()).toList())
            .toList(),
        imagePath: json['imagePath'] as String?,
      );
}

class PhotoEditDocument {
  final Map<String, double> adjustments;
  final Map<String, Map<String, double>> hsl;
  final Map<String, List<List<double>>> curves;
  final String? preset;
  final double presetIntensity;
  final int rotation;
  final double straighten;
  final bool flipHorizontal;
  final bool flipVertical;
  final String cropRatio;
  final List<EditorLayer> layers;
  final int? backgroundColor;
  final int lutSize;
  final List<List<double>> lutData;

  const PhotoEditDocument({
    this.adjustments = const {},
    this.hsl = const {},
    this.curves = const {},
    this.preset,
    this.presetIntensity = 1,
    this.rotation = 0,
    this.straighten = 0,
    this.flipHorizontal = false,
    this.flipVertical = false,
    this.cropRatio = 'Free',
    this.layers = const [],
    this.backgroundColor,
    this.lutSize = 0,
    this.lutData = const [],
  });

  PhotoEditDocument updateAdjustment(String name, double value) =>
      PhotoEditDocument(
        adjustments: {...adjustments, name: value},
        hsl: hsl,
        curves: curves,
        preset: preset,
        presetIntensity: presetIntensity,
        rotation: rotation,
        straighten: straighten,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        cropRatio: cropRatio,
        layers: layers,
        backgroundColor: backgroundColor,
        lutSize: lutSize,
        lutData: lutData,
      );

  PhotoEditDocument updateCurve(String channel, List<List<double>> points) =>
      PhotoEditDocument(
        adjustments: adjustments,
        hsl: hsl,
        curves: {...curves, channel: points},
        preset: preset,
        presetIntensity: presetIntensity,
        rotation: rotation,
        straighten: straighten,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        cropRatio: cropRatio,
        layers: layers,
        backgroundColor: backgroundColor,
        lutSize: lutSize,
        lutData: lutData,
      );

  PhotoEditDocument updateHsl(String channel, String axis, double value) =>
      PhotoEditDocument(
        adjustments: adjustments,
        hsl: {
          ...hsl,
          channel: {...(hsl[channel] ?? const {}), axis: value}
        },
        curves: curves,
        preset: preset,
        presetIntensity: presetIntensity,
        rotation: rotation,
        straighten: straighten,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
        cropRatio: cropRatio,
        layers: layers,
        backgroundColor: backgroundColor,
        lutSize: lutSize,
        lutData: lutData,
      );

  Map<String, dynamic> toJson() => {
        'adjustments': adjustments,
        'hsl': hsl,
        'curves': curves,
        'preset': preset,
        'presetIntensity': presetIntensity,
        'rotation': rotation,
        'straighten': straighten,
        'flipHorizontal': flipHorizontal,
        'flipVertical': flipVertical,
        'cropRatio': cropRatio,
        'layers': layers.map((layer) => layer.toJson()).toList(),
        'backgroundColor': backgroundColor,
        'lutSize': lutSize,
        'lutData': lutData,
      };

  factory PhotoEditDocument.fromJson(Map<String, dynamic> json) =>
      PhotoEditDocument(
        adjustments: (json['adjustments'] as Map? ?? {})
            .map((k, v) => MapEntry('$k', (v as num).toDouble())),
        hsl: (json['hsl'] as Map? ?? {}).map((k, v) => MapEntry('$k',
            (v as Map).map((a, b) => MapEntry('$a', (b as num).toDouble())))),
        curves: (json['curves'] as Map? ?? {}).map((k, v) => MapEntry(
            '$k',
            (v as List)
                .map((p) =>
                    (p as List).map((n) => (n as num).toDouble()).toList())
                .toList())),
        preset: json['preset'] as String?,
        presetIntensity: (json['presetIntensity'] as num?)?.toDouble() ?? 1,
        rotation: json['rotation'] as int? ?? 0,
        straighten: (json['straighten'] as num?)?.toDouble() ?? 0,
        flipHorizontal: json['flipHorizontal'] as bool? ?? false,
        flipVertical: json['flipVertical'] as bool? ?? false,
        cropRatio: json['cropRatio'] as String? ?? 'Free',
        layers: (json['layers'] as List? ?? const [])
            .map((v) =>
                EditorLayer.fromJson(Map<String, dynamic>.from(v as Map)))
            .toList(),
        backgroundColor: json['backgroundColor'] as int?,
        lutSize: json['lutSize'] as int? ?? 0,
        lutData: (json['lutData'] as List? ?? const [])
            .map((v) => (v as List).map((n) => (n as num).toDouble()).toList())
            .toList(),
      );

  String encode() => jsonEncode(toJson());
}

class EditorHistoryEntry {
  final String title;
  final PhotoEditDocument document;
  const EditorHistoryEntry(this.title, this.document);
}

const studioPresetNames = [
  'Vivid Daylight',
  'Golden Hour',
  'Pastel Pop',
  'Teal & Orange',
  'Crisp B&W',
  'Warm Film',
  'Studio Portrait',
  'Fresh Mint',
  'Soft Matte',
  'Cinematic Blue',
  'Rose Glow',
  'Clean Neutral',
];

List<List<double>> defaultCurve() => [
      [0, 0],
      [.25, .25],
      [.5, .5],
      [.75, .75],
      [1, 1]
    ];

double clampUnit(double value) => math.max(0, math.min(1, value));
