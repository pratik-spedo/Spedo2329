import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../models/image_editor_models.dart';

class ImageEditorProject {
  final String path;
  final String sourcePath;
  final PhotoEditDocument document;
  final DateTime savedAt;
  const ImageEditorProject(
      this.path, this.sourcePath, this.document, this.savedAt);
}

class ImageEditorService {
  Future<Directory> _projectsDirectory() async {
    final documents = await getApplicationDocumentsDirectory();
    final directory =
        Directory('${documents.path}${Platform.pathSeparator}spedo_projects');
    if (!await directory.exists()) await directory.create(recursive: true);
    return directory;
  }

  Future<String> autosave(String sourcePath, PhotoEditDocument document,
      {String? projectPath}) async {
    final directory = await _projectsDirectory();
    final path = projectPath ??
        '${directory.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}.spedoedit.json';
    await File(path).writeAsString(
        '''{"sourcePath":${_quote(sourcePath)},"savedAt":${_quote(DateTime.now().toIso8601String())},"document":${document.encode()}}''');
    return path;
  }

  Future<List<ImageEditorProject>> loadProjects() async {
    final directory = await _projectsDirectory();
    final projects = <ImageEditorProject>[];
    await for (final entity in directory.list()) {
      if (entity is! File || !entity.path.endsWith('.spedoedit.json')) continue;
      try {
        final data = await entity.readAsString();
        final decoded = _decodeProject(data, entity.path);
        if (await File(decoded.sourcePath).exists()) projects.add(decoded);
      } catch (error) {
        debugPrint('Skipping unreadable editor project: $error');
      }
    }
    projects.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return projects;
  }

  Future<ImageEditorProject> loadProject(String path) async =>
      _decodeProject(await File(path).readAsString(), path);

  ImageEditorProject _decodeProject(String raw, String path) {
    final value = jsonDecode(raw) as Map<String, dynamic>;
    return ImageEditorProject(
        path,
        value['sourcePath'] as String,
        PhotoEditDocument.fromJson(
            Map<String, dynamic>.from(value['document'] as Map)),
        DateTime.tryParse(value['savedAt'] as String? ?? '') ?? DateTime.now());
  }

  String _quote(String value) =>
      '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

  Future<Uint8List> render(String sourcePath, PhotoEditDocument document,
      {String format = 'PNG', int quality = 92, int? maxDimension}) async {
    final bytes = await File(sourcePath).readAsBytes();
    return compute(_renderIsolate, <String, dynamic>{
      'bytes': bytes,
      'document': document.toJson(),
      'format': format,
      'quality': quality,
      'maxDimension': maxDimension,
    });
  }

  Future<List<File>> recentProjects() async {
    final directory = await _projectsDirectory();
    final files = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.spedoedit.json'))
        .toList();
    files
        .sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    return files;
  }

  static Uint8List _renderIsolate(Map<String, dynamic> args) {
    final sourceBytes = args['bytes'] as Uint8List;
    var image = img.decodeImage(sourceBytes);
    if (image == null) {
      throw const FormatException('The selected photo could not be decoded.');
    }
    final document = PhotoEditDocument.fromJson(
        Map<String, dynamic>.from(args['document'] as Map));

    final totalRotation =
        (document.rotation + document.straighten.round()) % 360;
    if (totalRotation != 0) image = img.copyRotate(image, angle: totalRotation);
    if (document.flipHorizontal) image = img.flipHorizontal(image);
    if (document.flipVertical) image = img.flipVertical(image);
    image = _cropToRatio(image, document.cropRatio);
    image = _applyPixels(image, document);
    if (document.backgroundColor != null) {
      image = _replaceTransparentBackground(image, document.backgroundColor!);
    }

    for (final layer
        in document.layers.where((item) => item.visible && item.opacity > 0)) {
      final color = layer.color;
      final alpha = ((color >> 24) & 0xff) * layer.opacity;
      if (layer.type == 'image' && layer.imagePath != null) {
        final overlayFile = File(layer.imagePath!);
        if (overlayFile.existsSync()) {
          final overlay = img.decodeImage(overlayFile.readAsBytesSync());
          if (overlay != null) _compositeOverlay(image, overlay, layer);
        }
      } else if (layer.type == 'text' && layer.text.trim().isNotEmpty) {
        img.drawString(image, layer.text,
            font: img.arial24,
            x: (layer.x * image.width).round(),
            y: (layer.y * image.height).round(),
            color: img.ColorRgba8((color >> 16) & 0xff, (color >> 8) & 0xff,
                color & 0xff, alpha.round()));
      } else if (layer.type == 'shape') {
        final x = (layer.x * image.width).round();
        final y = (layer.y * image.height).round();
        final radius = (24 * layer.scale).round().clamp(6, 300);
        final shapeColor = img.ColorRgba8((color >> 16) & 0xff,
            (color >> 8) & 0xff, color & 0xff, alpha.round());
        if (layer.name.toLowerCase().contains('circle')) {
          img.fillCircle(image, x: x, y: y, radius: radius, color: shapeColor);
        } else {
          img.fillRect(image,
              x1: x,
              y1: y,
              x2: x + radius * 2,
              y2: y + radius,
              color: shapeColor);
        }
      } else if (layer.type == 'brush' && layer.points.length > 1) {
        for (var i = 1; i < layer.points.length; i++) {
          final a = layer.points[i - 1];
          final b = layer.points[i];
          img.drawLine(image,
              x1: (a[0] * image.width).round(),
              y1: (a[1] * image.height).round(),
              x2: (b[0] * image.width).round(),
              y2: (b[1] * image.height).round(),
              color: img.ColorRgba8((color >> 16) & 0xff, (color >> 8) & 0xff,
                  color & 0xff, alpha.round()),
              thickness: math.max(1, (4 * layer.scale).round()));
        }
      }
    }

    final maxDimension = args['maxDimension'] as int?;
    if (maxDimension == -2) {
      image = img.copyResize(image,
          width: image.width * 2,
          height: image.height * 2,
          interpolation: img.Interpolation.cubic);
    } else if (maxDimension != null &&
        maxDimension > 0 &&
        math.max(image.width, image.height) > maxDimension) {
      final ratio = maxDimension / math.max(image.width, image.height);
      image = img.copyResize(image,
          width: (image.width * ratio).round(),
          height: (image.height * ratio).round(),
          interpolation: img.Interpolation.cubic);
    }
    final format = args['format'] as String;
    final List<int> encoded = switch (format) {
      'JPG' => img.encodeJpg(image, quality: args['quality'] as int),
      'WebP' => img.encodeWebP(image, quality: args['quality'] as int),
      _ => img.encodePng(image),
    };
    return Uint8List.fromList(encoded);
  }

  static img.Image _applyPixels(img.Image source, PhotoEditDocument document) {
    final adjustments = document.adjustments;
    final exposure =
        math.pow(2, (adjustments['Exposure'] ?? 0) / 100).toDouble();
    final contrast = 1 + (adjustments['Contrast'] ?? 0) / 100;
    final saturation = 1 + (adjustments['Saturation'] ?? 0) / 100;
    final vibrance = (adjustments['Vibrance'] ?? 0) / 100;
    final temperature = (adjustments['Temperature'] ?? 0) * 0.35;
    final tint = (adjustments['Tint'] ?? 0) * 0.25;
    final preset = document.preset ?? '';
    final strength = document.presetIntensity;
    final clarity = 1 + (adjustments['Sharpen / Clarity'] ?? 0) / 180;
    final vignette = (adjustments['Vignette'] ?? 0) / 100;
    final output =
        img.Image(width: source.width, height: source.height, numChannels: 4);
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final pixel = source.getPixel(x, y);
        var r = pixel.r.toDouble();
        var g = pixel.g.toDouble();
        var b = pixel.b.toDouble();
        final lum = .2126 * r + .7152 * g + .0722 * b;
        final shadow = (1 - lum / 255).clamp(0.0, 1.0);
        final highlight = (lum / 255).clamp(0.0, 1.0);
        r = ((r - 128) * contrast + 128) * exposure +
            temperature +
            (adjustments['Whites'] ?? 0) * highlight * .65 +
            (adjustments['Shadows'] ?? 0) * shadow * .45 +
            (adjustments['Blacks'] ?? 0) * shadow * .3;
        g = ((g - 128) * contrast + 128) * exposure +
            tint +
            (adjustments['Whites'] ?? 0) * highlight * .65 +
            (adjustments['Shadows'] ?? 0) * shadow * .45 +
            (adjustments['Blacks'] ?? 0) * shadow * .3;
        b = ((b - 128) * contrast + 128) * exposure -
            temperature +
            (adjustments['Whites'] ?? 0) * highlight * .65 +
            (adjustments['Shadows'] ?? 0) * shadow * .45 +
            (adjustments['Blacks'] ?? 0) * shadow * .3;
        final originalSat =
            [r, g, b].reduce(math.max) - [r, g, b].reduce(math.min);
        final satFactor = saturation + vibrance * (1 - originalSat / 255);
        final gray = .299 * r + .587 * g + .114 * b;
        r = (gray + (r - gray) * satFactor - 128) * clarity + 128;
        g = (gray + (g - gray) * satFactor - 128) * clarity + 128;
        b = (gray + (b - gray) * satFactor - 128) * clarity + 128;
        final hsl = _rgbToHsl(r / 255, g / 255, b / 255);
        final channel = _hslChannel(hsl.$1);
        final channelEdits = document.hsl[channel];
        if (channelEdits != null) {
          final hue = (hsl.$1 + (channelEdits['Hue'] ?? 0) / 360) % 1;
          final sat = (hsl.$2 * (1 + (channelEdits['Saturation'] ?? 0) / 100))
              .clamp(0.0, 1.0);
          final light =
              (hsl.$3 + (channelEdits['Luminance'] ?? 0) / 200).clamp(0.0, 1.0);
          final adjusted = _hslToRgb(hue, sat, light);
          r = adjusted.$1 * 255;
          g = adjusted.$2 * 255;
          b = adjusted.$3 * 255;
        }
        if (vignette != 0) {
          final dx = (x / source.width - .5) * 2;
          final dy = (y / source.height - .5) * 2;
          final edge = (dx * dx + dy * dy).clamp(0.0, 1.0);
          final factor = 1 - vignette * edge * .72;
          r *= factor;
          g *= factor;
          b *= factor;
        }
        if (preset == 'Crisp B&W') {
          r = gray;
          g = gray;
          b = gray;
        }
        if (preset == 'Golden Hour' ||
            preset == 'Warm Film' ||
            preset == 'Rose Glow') {
          r += 22 * strength;
          b -= 12 * strength;
        }
        if (preset == 'Teal & Orange' || preset == 'Cinematic Blue') {
          r += 10 * strength;
          g += 4 * strength;
          b += 17 * strength;
        }
        if (preset == 'Fresh Mint') {
          g += 16 * strength;
          b += 8 * strength;
        }
        if (preset == 'Pastel Pop' || preset == 'Soft Matte') {
          r = r * (1 - .12 * strength) + 25 * strength;
          g = g * (1 - .12 * strength) + 25 * strength;
          b = b * (1 - .12 * strength) + 25 * strength;
        }
        r = _curve(r / 255, document.curves['R'] ?? document.curves['RGB']) *
            255;
        g = _curve(g / 255, document.curves['G'] ?? document.curves['RGB']) *
            255;
        b = _curve(b / 255, document.curves['B'] ?? document.curves['RGB']) *
            255;
        if (document.lutSize > 1 && document.lutData.isNotEmpty) {
          final lutIndex =
              _lutIndex(r / 255, g / 255, b / 255, document.lutSize);
          final lutColor = document.lutData[lutIndex];
          final mix = document.presetIntensity;
          r = r * (1 - mix) + lutColor[0] * 255 * mix;
          g = g * (1 - mix) + lutColor[1] * 255 * mix;
          b = b * (1 - mix) + lutColor[2] * 255 * mix;
        }
        output.setPixelRgba(x, y, r.round().clamp(0, 255),
            g.round().clamp(0, 255), b.round().clamp(0, 255), pixel.a.round());
      }
    }
    return output;
  }

  static void _compositeOverlay(
      img.Image base, img.Image source, EditorLayer layer) {
    final targetWidth =
        (base.width * .38 * layer.scale).round().clamp(1, base.width);
    final targetHeight = (targetWidth * source.height / source.width)
        .round()
        .clamp(1, base.height);
    final overlay = img.copyResize(source,
        width: targetWidth,
        height: targetHeight,
        interpolation: img.Interpolation.cubic);
    final startX = (layer.x * base.width).round();
    final startY = (layer.y * base.height).round();
    for (var y = 0; y < overlay.height; y++) {
      for (var x = 0; x < overlay.width; x++) {
        final dx = startX + x;
        final dy = startY + y;
        if (dx < 0 || dy < 0 || dx >= base.width || dy >= base.height) continue;
        final top = overlay.getPixel(x, y);
        final bottom = base.getPixel(dx, dy);
        final alpha = top.a / 255 * layer.opacity;
        double blend(double a, double b) => switch (layer.blendMode) {
              'Multiply' => a * b / 255,
              'Screen' => 255 - (255 - a) * (255 - b) / 255,
              'Overlay' => a < 128
                  ? 2 * a * b / 255
                  : 255 - 2 * (255 - a) * (255 - b) / 255,
              'Hard Light' => b < 128
                  ? 2 * a * b / 255
                  : 255 - 2 * (255 - a) * (255 - b) / 255,
              'Soft Light' => (a * (1 - alpha) + b * alpha).clamp(0, 255),
              _ => b,
            };
        final r = bottom.r * (1 - alpha) +
            blend(bottom.r.toDouble(), top.r.toDouble()) * alpha;
        final g = bottom.g * (1 - alpha) +
            blend(bottom.g.toDouble(), top.g.toDouble()) * alpha;
        final b = bottom.b * (1 - alpha) +
            blend(bottom.b.toDouble(), top.b.toDouble()) * alpha;
        base.setPixelRgba(
            dx, dy, r.round(), g.round(), b.round(), bottom.a.round());
      }
    }
  }

  static img.Image _replaceTransparentBackground(img.Image source, int color) {
    final output =
        img.Image(width: source.width, height: source.height, numChannels: 4);
    final br = (color >> 16) & 0xff;
    final bg = (color >> 8) & 0xff;
    final bb = color & 0xff;
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final pixel = source.getPixel(x, y);
        final alpha = pixel.a.toDouble() / 255;
        output.setPixelRgba(
            x,
            y,
            (pixel.r * alpha + br * (1 - alpha)).round(),
            (pixel.g * alpha + bg * (1 - alpha)).round(),
            (pixel.b * alpha + bb * (1 - alpha)).round(),
            255);
      }
    }
    return output;
  }

  static img.Image _cropToRatio(img.Image source, String ratioName) {
    final ratio = switch (ratioName) {
      '1:1' => 1.0,
      '4:5' => 4 / 5,
      '3:4' => 3 / 4,
      '9:16' => 9 / 16,
      '16:9' => 16 / 9,
      _ => 0.0,
    };
    if (ratio == 0) return source;
    var width = source.width;
    var height = source.height;
    if (width / height > ratio) {
      width = (height * ratio).round().clamp(1, source.width);
    } else {
      height = (width / ratio).round().clamp(1, source.height);
    }
    return img.copyCrop(source,
        x: (source.width - width) ~/ 2,
        y: (source.height - height) ~/ 2,
        width: width,
        height: height);
  }

  static int _lutIndex(double r, double g, double b, int size) {
    final ri = (r.clamp(0.0, 1.0) * (size - 1)).round();
    final gi = (g.clamp(0.0, 1.0) * (size - 1)).round();
    final bi = (b.clamp(0.0, 1.0) * (size - 1)).round();
    return (bi * size * size + gi * size + ri).clamp(0, size * size * size - 1);
  }

  static String _hslChannel(double hue) {
    final degrees = hue * 360;
    if (degrees < 10 || degrees >= 345) return 'Red';
    if (degrees < 45) return 'Orange';
    if (degrees < 70) return 'Yellow';
    if (degrees < 160) return 'Green';
    if (degrees < 195) return 'Aqua';
    if (degrees < 260) return 'Blue';
    if (degrees < 300) return 'Purple';
    return 'Magenta';
  }

  static (double, double, double) _rgbToHsl(double r, double g, double b) {
    final max = math.max(r, math.max(g, b));
    final min = math.min(r, math.min(g, b));
    final light = (max + min) / 2;
    if (max == min) return (0, 0, light);
    final delta = max - min;
    final saturation =
        light > .5 ? delta / (2 - max - min) : delta / (max + min);
    var hue = max == r
        ? (g - b) / delta + (g < b ? 6 : 0)
        : max == g
            ? (b - r) / delta + 2
            : (r - g) / delta + 4;
    hue /= 6;
    return (hue, saturation, light);
  }

  static (double, double, double) _hslToRgb(double h, double s, double l) {
    if (s == 0) return (l, l, l);
    final q = l < .5 ? l * (1 + s) : l + s - l * s;
    final p = 2 * l - q;
    double channel(double t) {
      if (t < 0) t += 1;
      if (t > 1) t -= 1;
      if (t < 1 / 6) return p + (q - p) * 6 * t;
      if (t < 1 / 2) return q;
      if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
      return p;
    }

    return (channel(h + 1 / 3), channel(h), channel(h - 1 / 3));
  }

  static double _curve(double value, List<List<double>>? points) {
    if (points == null || points.length < 2) return value;
    final sorted = [...points]..sort((a, b) => a[0].compareTo(b[0]));
    for (var i = 1; i < sorted.length; i++) {
      final left = sorted[i - 1];
      final right = sorted[i];
      if (value <= right[0]) {
        final span = right[0] - left[0];
        final t = span == 0 ? 0.0 : (value - left[0]) / span;
        final previous = i > 1 ? sorted[i - 2] : left;
        final next = i + 1 < sorted.length ? sorted[i + 1] : right;
        final leftSlope =
            (right[1] - previous[1]) / math.max(.0001, right[0] - previous[0]);
        final rightSlope =
            (next[1] - left[1]) / math.max(.0001, next[0] - left[0]);
        final t2 = t * t;
        final t3 = t2 * t;
        final mapped = (2 * t3 - 3 * t2 + 1) * left[1] +
            (t3 - 2 * t2 + t) * span * leftSlope +
            (-2 * t3 + 3 * t2) * right[1] +
            (t3 - t2) * span * rightSlope;
        return mapped.clamp(0.0, 1.0);
      }
    }
    return sorted.last[1].clamp(0.0, 1.0);
  }
}
