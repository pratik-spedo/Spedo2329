import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:spedo_ai/core/config/app_config.dart';

class CreatorTool {
  final int rank;
  final String name;
  final String url;
  final String badge;
  final String bestForEn;
  final String bestForGu;
  final String bestForHi;
  final bool inAppCapable;
  final int accentHex;

  const CreatorTool({
    required this.rank,
    required this.name,
    required this.url,
    required this.badge,
    required this.bestForEn,
    required this.bestForGu,
    required this.bestForHi,
    this.inAppCapable = false,
    required this.accentHex,
  });

  String bestFor(String lang) {
    if (lang == 'gu') return bestForGu;
    if (lang == 'hi') return bestForHi;
    return bestForEn;
  }
}

class GeneratedImageResult {
  final Uint8List bytes;
  final String mimeType;
  final String promptUsed;
  final bool usedFallback;

  const GeneratedImageResult({
    required this.bytes,
    required this.mimeType,
    required this.promptUsed,
    this.usedFallback = false,
  });
}

class CreatorStudioService {
  const CreatorStudioService();

  static const List<String> imageStyles = [
    'Auto',
    'Cinematic',
    'Realistic Photo',
    '3D Render',
    'Anime',
    'Logo & Icon',
    'Cyberpunk',
    'Digital Painting',
    'Pencil Sketch',
  ];

  static const List<String> videoMotions = [
    'Drone Flyover',
    'Slow Zoom In',
    'Orbit 360°',
    'Handheld Action',
    'Golden Hour',
    '60fps Slow-Mo',
    'Time-Lapse',
  ];

  static const List<Map<String, dynamic>> aspectRatios = [
    {'label': '1:1', 'w': 768, 'h': 768},
    {'label': '9:16', 'w': 576, 'h': 1024},
    {'label': '16:9', 'w': 1024, 'h': 576},
    {'label': '4:3', 'w': 896, 'h': 672},
  ];

  static const List<CreatorTool> topImageTools = [
    CreatorTool(
      rank: 1,
      name: 'Midjourney',
      url: 'https://www.midjourney.com/',
      badge: 'PRO',
      bestForEn: 'Artistic expression, cinematic portraits & rich mood',
      bestForGu: 'કલાત્મક, સિનેમેટિક પોર્ટ્રેટ અને બેસ્ટ વિઝ્યુઅલ લુક',
      bestForHi: 'आर्टिस्टिक, सिनेमैटिक पोर्ट्रेट और शानदार मूड',
      accentHex: 0xFF38BDF8,
    ),
    CreatorTool(
      rank: 2,
      name: 'FLUX (Black Forest Labs)',
      url: 'https://bfl.ai/',
      badge: 'IN-APP',
      bestForEn: 'High prompt accuracy, natural hands & crisp text',
      bestForGu: 'ચોક્કસ પ્રોમ્પ્ટ રિઝલ્ટ — Spedo ની અંદર જ ચાલે!',
      bestForHi: 'सटीक प्रॉम्प्ट रिज़ल्ट — Spedo के अंदर ही उपलब्ध!',
      inAppCapable: true,
      accentHex: 0xFF34D399,
    ),
    CreatorTool(
      rank: 3,
      name: 'ChatGPT Images',
      url: 'https://chatgpt.com/',
      badge: 'FREEMIUM',
      bestForEn: 'Conversational image creation & step-by-step edits',
      bestForGu: 'ચેટ કરીને ઈમેજ બનાવવી અને સરળતાથી બદલવી',
      bestForHi: 'चैट करके इमेज बनाना और आसानी से एडिट करना',
      accentHex: 0xFF10B981,
    ),
    CreatorTool(
      rank: 4,
      name: 'Ideogram',
      url: 'https://ideogram.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'Posters, thumbnails, logos & perfect text inside art',
      bestForGu: 'પોસ્ટર, YouTube થમ્બનેલ, લોગો અને સ્પષ્ટ ટેક્સ્ટ',
      bestForHi: 'पोस्टर, थंबनेल, लोगो और साफ टेक्स्ट डिज़ाइन',
      accentHex: 0xFFF472B6,
    ),
    CreatorTool(
      rank: 5,
      name: 'Google Imagen / Gemini',
      url: 'https://gemini.google.com/',
      badge: 'IN-APP',
      bestForEn: 'Real-world scenes, spatial logic & rapid edits',
      bestForGu: 'રિયલ સીન અને ઝડપી એડિટ્સ — Spedo Cloud સાથે જોડાયેલ',
      bestForHi: 'रियल सीन और तेज़ एडिट्स — Spedo Cloud सपोर्ट',
      inAppCapable: true,
      accentHex: 0xFF60A5FA,
    ),
    CreatorTool(
      rank: 6,
      name: 'Stable Diffusion',
      url: 'https://stability.ai/',
      badge: 'OPEN',
      bestForEn: 'Maximum customization, styles & developer control',
      bestForGu: 'સંપૂર્ણ કસ્ટમાઇઝેશન અને ઓપન-સોર્સ પાવર',
      bestForHi: 'पूरी कस्टमाइज़ेशन और ओपन-सोर्स कंट्रोल',
      accentHex: 0xFFA855F7,
    ),
    CreatorTool(
      rank: 7,
      name: 'Recraft',
      url: 'https://www.recraft.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'Clean SVG vectors, icons & consistent brand assets',
      bestForGu: 'ક્લીન વેક્ટર (SVG), આઇકન અને બ્રાન્ડ ડિઝાઇન',
      bestForHi: 'क्लीन वेक्टर (SVG), आइकन और ब्रांड डिज़ाइन',
      accentHex: 0xFFFBBF24,
    ),
    CreatorTool(
      rank: 8,
      name: 'Adobe Firefly',
      url: 'https://firefly.adobe.com/',
      badge: 'SAFE',
      bestForEn: 'Commercially safe art & Photoshop Generative Fill',
      bestForGu: 'કોમર્શિયલ-સેફ ડિઝાઇન અને ફોટોશોપ એડિટિંગ',
      bestForHi: 'कमर्शियल-सेफ डिज़ाइन और फोटोशॉप इंटीग्रेशन',
      accentHex: 0xFFFB7185,
    ),
    CreatorTool(
      rank: 9,
      name: 'Leonardo.Ai',
      url: 'https://leonardo.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'Game assets, 3D concept art & fantasy worlds',
      bestForGu: 'ગેમ એસેટ્સ, 3D કન્સેપ્ટ આર્ટ અને ફૅન્ટસી સીન',
      bestForHi: 'गेम एसेट्स, 3D कॉन्सेप्ट आर्ट और फैंटेसी सीन',
      accentHex: 0xFF818CF8,
    ),
    CreatorTool(
      rank: 10,
      name: 'Krea AI',
      url: 'https://www.krea.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'Real-time sketching, product staging & 4K upscaling',
      bestForGu: 'રિયલ-ટાઇમ સ્કેચથી ઈમેજ અને અપસ્કેલિંગ',
      bestForHi: 'रियल-टाइम स्केच से इमेज और अपस्केलिंग',
      accentHex: 0xFF2DD4BF,
    ),
  ];

  static const List<CreatorTool> topVideoTools = [
    CreatorTool(
      rank: 1,
      name: 'Runway (Gen-Series)',
      url: 'https://runwayml.com/',
      badge: 'FREEMIUM',
      bestForEn: 'Cinematic filmmaking, camera controls & keyframes',
      bestForGu: 'સિનેમેટિક વીડિયો, કેમેરા મૂવમેન્ટ અને પ્રો-એડિટિંગ',
      bestForHi: 'सिनेमैटिक वीडियो, कैमरा कंट्रोल और प्रो-एडिटिंग',
      accentHex: 0xFF38BDF8,
    ),
    CreatorTool(
      rank: 2,
      name: 'Google Veo (Flow)',
      url: 'https://labs.google/fx/tools/flow',
      badge: 'PRO',
      bestForEn: 'Photorealistic physics, lighting & storytelling clips',
      bestForGu: 'રિયલિસ્ટિક લાઇટિંગ, ફિઝિક્સ અને સ્ટોરી વીડિયો',
      bestForHi: 'रियलिस्टिक लाइटिंग, फिज़िक्स और स्टोरी क्लिप्स',
      accentHex: 0xFF60A5FA,
    ),
    CreatorTool(
      rank: 3,
      name: 'Kling AI',
      url: 'https://klingai.com/',
      badge: 'FREEMIUM',
      bestForEn: 'High-speed action, smooth physics & multi-shot video',
      bestForGu: 'ફાસ્ટ એક્શન, સ્મૂથ મોશન અને મલ્ટી-શોટ વીડિયો',
      bestForHi: 'फास्ट एक्शन, स्मूथ मोशन और मल्टी-शॉट वीडियो',
      accentHex: 0xFF34D399,
    ),
    CreatorTool(
      rank: 4,
      name: 'Luma Dream Machine',
      url: 'https://lumalabs.ai/dream-machine',
      badge: 'FREEMIUM',
      bestForEn: '3D lighting, spatial depth & cinematic camera pans',
      bestForGu: '3D ડેપ્થ, લાઇટિંગ અને સ્મૂથ કેમેરા ઝૂમ/પેન',
      bestForHi: '3D डेप्थ, लाइटिंग और स्मूथ कैमरा मूवमेंट',
      accentHex: 0xFFA855F7,
    ),
    CreatorTool(
      rank: 5,
      name: 'HeyGen',
      url: 'https://www.heygen.com/',
      badge: 'FREEMIUM',
      bestForEn: 'Talking AI avatars, lip-sync & multilingual dubbing',
      bestForGu: 'બોલતા AI અવતાર, લિપ-સિંક અને મલ્ટી-લેંગ્વેજ વીડિયો',
      bestForHi: 'बोलते AI अवतार, लिप-सिंक और डबिंग वीडियो',
      accentHex: 0xFFF472B6,
    ),
    CreatorTool(
      rank: 6,
      name: 'Pika',
      url: 'https://pika.art/',
      badge: 'FREEMIUM',
      bestForEn: 'Quick stylized Reels/Shorts & playful motion FX',
      bestForGu: 'ઝડપી Reels/Shorts અને ક્રિએટિવ મોશન ઇફેક્ટ્સ',
      bestForHi: 'तेज़ Reels/Shorts और क्रिएटिव इफेक्ट्स',
      accentHex: 0xFFFBBF24,
    ),
    CreatorTool(
      rank: 7,
      name: 'Synthesia',
      url: 'https://www.synthesia.io/',
      badge: 'PRO',
      bestForEn: 'Educational explainers, tutorials & studio presenters',
      bestForGu: 'એજ્યુકેશનલ ટ્યુટોરિયલ અને પ્રેઝન્ટેશન વીડિયો',
      bestForHi: 'एजुकेशनल ट्यूटोरियल और प्रेज़ेंटेशन वीडियो',
      accentHex: 0xFF818CF8,
    ),
    CreatorTool(
      rank: 8,
      name: 'MiniMax (Hailuo AI)',
      url: 'https://hailuoai.video/',
      badge: 'FREEMIUM',
      bestForEn: 'Fast text-to-video & vivid human micro-expressions',
      bestForGu: 'ઝડપી ટેક્સ્ટ-ટુ-વીડિયો અને નેચરલ ચહેરાના ભાવ',
      bestForHi: 'तेज़ टेक्स्ट-टू-वीडियो और नेचुरल एक्सप्रेशंस',
      accentHex: 0xFF2DD4BF,
    ),
    CreatorTool(
      rank: 9,
      name: 'Higgsfield AI',
      url: 'https://higgsfield.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'Character consistency & multi-scene creator control',
      bestForGu: 'કેરેક્ટર કન્સિસ્ટન્સી અને મલ્ટી-સીન એનિમેશન',
      bestForHi: 'कैरेक्टर कंसिस्टेंसी और मल्टी-सीन एनीमेशन',
      accentHex: 0xFFFB7185,
    ),
    CreatorTool(
      rank: 10,
      name: 'PixVerse',
      url: 'https://app.pixverse.ai/',
      badge: 'FREEMIUM',
      bestForEn: 'High-energy viral shorts & trending transition FX',
      bestForGu: 'વાયરલ શોર્ટ વીડિયો અને ટ્રેન્ડિંગ ઇફેક્ટ્સ',
      bestForHi: 'वायरल शॉर्ट वीडियो और ट्रेंडिंग इफेक्ट्स',
      accentHex: 0xFF38BDF8,
    ),
  ];

  Future<String> enhancePrompt({
    required String idea,
    required String mediaType, // 'image' | 'video'
    required String style,
    required String aspectRatio,
    String? authToken,
  }) async {
    final clean = idea.trim();
    if (clean.isEmpty) return '';
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();

    if (baseUrl.isNotEmpty && anonKey.isNotEmpty && jwt.isNotEmpty) {
      try {
        final res = await http
            .post(
              Uri.parse('$baseUrl/functions/v1/spedo-ai-brain'),
              headers: {
                'Content-Type': 'application/json',
                'apikey': anonKey,
                'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'mode': 'enhance_prompt',
                'query': clean,
                'mediaType': mediaType,
                'style': style,
                'aspectRatio': aspectRatio,
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final data = jsonDecode(
            utf8.decode(res.bodyBytes, allowMalformed: true),
          );
          final out = (data is Map ? data['enhancedPrompt'] : '').toString().trim();
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }

    // Smart instant local enhancement fallback
    final suffix = mediaType == 'video'
        ? '$style motion, smooth camera framing, natural physics, dramatic lighting, crisp 4K detail, aspect ratio $aspectRatio'
        : '$style style, ultra-detailed, balanced lighting, sharp focus, rich colors, professional composition, aspect ratio $aspectRatio';
    return '$clean — $suffix';
  }

  /// Generates a real image right inside Spedo AI:
  /// 1) Tries secured Spedo Cloud server endpoint first (keys stay hidden on server).
  /// 2) Automatically falls back to keyless Pollinations Flux/Turbo so EVERY user works immediately!
  Future<GeneratedImageResult?> generateImage({
    required String prompt,
    required String style,
    required String aspectRatio,
    required int width,
    required int height,
    String? authToken,
    int? seed,
  }) async {
    final clean = prompt.trim();
    if (clean.isEmpty) return null;
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();

    if (baseUrl.isNotEmpty && anonKey.isNotEmpty && jwt.isNotEmpty) {
      try {
        final res = await http
            .post(
              Uri.parse('$baseUrl/functions/v1/spedo-ai-brain'),
              headers: {
                'Content-Type': 'application/json',
                'apikey': anonKey,
                'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'mode': 'generate_image',
                'query': clean,
                'style': style,
                'aspectRatio': aspectRatio,
              }),
            )
            .timeout(const Duration(seconds: 25));
        if (res.statusCode == 200) {
          final data = jsonDecode(
            utf8.decode(res.bodyBytes, allowMalformed: true),
          );
          if (data is Map) {
            final b64 = (data['imageBase64'] ?? '').toString().trim();
            final mime = (data['mimeType'] ?? 'image/png').toString();
            if (b64.isNotEmpty) {
              final bytes = base64Decode(b64);
              if (bytes.isNotEmpty) {
                return GeneratedImageResult(
                  bytes: bytes,
                  mimeType: mime,
                  promptUsed: clean,
                );
              }
            }
          }
        }
      } catch (_) {}
    }

    // Free, keyless instant fallback (Flux via Pollinations) so every user can create right away!
    final rawStylePrompt =
        style.isNotEmpty && style.toLowerCase() != 'auto' ? '$clean, $style style' : clean;
    final stylePrompt = rawStylePrompt.length > 420
        ? rawStylePrompt.substring(0, 420).trim()
        : rawStylePrompt;
    final actualSeed = seed ?? Random().nextInt(999999);
    final encoded = Uri.encodeComponent(stylePrompt);
    final fallbackUrl =
        'https://image.pollinations.ai/prompt/$encoded?width=$width&height=$height&seed=$actualSeed&nologo=true';
    try {
      final res = await http
          .get(Uri.parse(fallbackUrl))
          .timeout(const Duration(seconds: 35));
      if (res.statusCode == 200 && res.bodyBytes.length > 1000) {
        final ct = (res.headers['content-type'] ?? 'image/jpeg').split(';').first.trim();
        return GeneratedImageResult(
          bytes: res.bodyBytes,
          mimeType: ct.startsWith('image/') ? ct : 'image/jpeg',
          promptUsed: stylePrompt,
          usedFallback: true,
        );
      }
    } catch (_) {}
    return null;
  }
}
