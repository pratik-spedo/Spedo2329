import 'dart:convert';
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spedo_ai/core/config/app_config.dart';
import 'package:spedo_ai/models/companion_state.dart';
import 'package:spedo_ai/models/spedo_device.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';
import 'package:spedo_ai/services/iot_nodemcu_service.dart';
import 'package:spedo_ai/services/jarvis_routines_service.dart';
import 'package:spedo_ai/services/jarvis_safety_guard.dart';
import 'package:spedo_ai/services/local_knowledge_service.dart';
import 'package:spedo_ai/services/local_memory_learner.dart';
import 'package:spedo_ai/services/native_bridge_service.dart';
import 'package:spedo_ai/services/voice_pool_fallback_service.dart';

class AiFileAttachment {
  final String name;
  final String mimeType;
  final Uint8List bytes;

  const AiFileAttachment({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  bool get isText =>
      mimeType.startsWith('text/') ||
      const {
        'application/json',
        'application/xml',
        'application/javascript',
        'application/x-yaml',
      }.contains(mimeType);
}

class AiBrainReply {
  final String text;
  final String source;
  final CompanionEmotion emotion;

  const AiBrainReply({
    required this.text,
    required this.source,
    required this.emotion,
  });
}

class AiBrainService {
  static const String _memoryPrefsKey = 'spedo_personal_memories_v1';

  final NativeBridgeService nativeBridge;
  final IotNodeMcuService iotService;

  const AiBrainService({
    required this.nativeBridge,
    required this.iotService,
  });

  Future<AiBrainReply> processQuery({
    required String query,
    required String languageCode,
    required String customApiKey,
    required List<SpedoDevice> devices,
    String companionId = '23',
    String userName = '',
    String? authToken,
    bool preferFastKnowledge = false,
    bool userPoolOnly = false,
    String bondContext = '',
    String masterSystemPrompt = '',
    List<VoicePoolAccount> voicePoolAccounts = const [],
    VoicePoolFallbackService? voicePoolFallbackService,
    List<AiFileAttachment> attachments = const [],
  }) async {
    final trimmed = query.trim();
    final lower = trimmed.toLowerCase();
    final is29 = companionId == '29';
    final firstName = _cleanFirstName(userName);
    final promptPrefs = await SharedPreferences.getInstance();
    final savedMemories =
        (promptPrefs.getStringList(_memoryPrefsKey) ?? const <String>[])
            .take(8)
            .join('; ');
    final effectiveMasterPrompt = [
      masterSystemPrompt.trim(),
      if (savedMemories.isNotEmpty) 'Recent personal memories: $savedMemories',
    ].where((part) => part.isNotEmpty).join('\n\n');

    // 0. Safety Confirmation Gate (for WhatsApp send / Notification reply)
    final guard = JarvisSafetyGuard.instance;
    if (guard.pending != null) {
      if (guard.isConfirmationYes(lower)) {
        final action = guard.consumePending()!;
        final ok = await action.execute();
        return AiBrainReply(
          text: ok
              ? _localized(
                  languageCode,
                  gu: 'થઈ ગયું! "${action.summary}" મોકલી દીધું.',
                  hi: 'हो गया! "${action.summary}" भेज दिया।',
                  en: 'Done! Sent "${action.summary}".',
                )
              : _localized(
                  languageCode,
                  gu: 'આ કામ પૂરું ન થઈ શક્યું. કૃપા કરીને Accessibility અથવા Notification Access તપાસો.',
                  hi: 'यह काम पूरा नहीं हो सका। कृपया Accessibility या Notification Access जांचें।',
                  en: 'Could not complete that action. Please check Accessibility or Notification Access.',
                ),
          source: 'local_safety',
          emotion:
              ok ? CompanionEmotion.celebrating : CompanionEmotion.thinking,
        );
      }
      if (guard.isConfirmationNo(lower)) {
        guard.clearPending();
        return AiBrainReply(
          text: _localized(
            languageCode,
            gu: 'સારું, મેં રદ કરી દીધું.',
            hi: 'ठीक है, मैंने रद्द कर दिया।',
            en: 'Okay, cancelled.',
          ),
          source: 'local_safety',
          emotion: CompanionEmotion.normal,
        );
      }
    }

    // 0.1 Block high-risk banking / UPI / OTP / password commands for safety
    if (guard.isBlockedSensitiveCommand(lower)) {
      return AiBrainReply(
        text: _localized(
          languageCode,
          gu: 'તમારી સુરક્ષા માટે હું બેંકિંગ, UPI પેમેન્ટ, OTP કે પાસવર્ડના કામ ઓટોમેટિક નથી કરતો. કૃપા કરીને તે જાતે પૂરું કરો.',
          hi: 'आपकी सुरक्षा के लिए मैं बैंकिंग, UPI पेमेंट, OTP या पासवर्ड वाले काम ऑटोमेटिक नहीं करता। कृपया इन्हें खुद पूरा करें।',
          en: 'For your security, I never automate banking, UPI payments, OTP, PIN, or password actions. Please complete that manually.',
        ),
        source: 'local_safety',
        emotion: CompanionEmotion.thinking,
      );
    }

    if (attachments.isNotEmpty) {
      final connectivity = await Connectivity().checkConnectivity();
      if (connectivity.contains(ConnectivityResult.none)) {
        return AiBrainReply(
          text: _localized(
            languageCode,
            gu: 'ફાઇલનું વિશ્લેષણ કરવા ઇન્ટરનેટ જરૂરી છે. કનેક્શન તપાસીને ફરી મોકલો.',
            hi: 'फ़ाइल का विश्लेषण करने के लिए इंटरनेट ज़रूरी है। कनेक्शन जाँचकर फिर भेजें।',
            en: 'An internet connection is required to analyze attachments. Check your connection and try again.',
          ),
          source: 'attachment_offline',
          emotion: CompanionEmotion.thinking,
        );
      }
      final attachmentReply = await _trySupabaseCloudBrain(
        query: trimmed.isEmpty ? 'Please review the attached files.' : trimmed,
        languageCode: languageCode,
        companionId: companionId,
        userName: firstName,
        authToken: authToken,
        preferFastKnowledge: false,
        bondContext: bondContext,
        masterSystemPrompt: effectiveMasterPrompt,
        attachments: attachments,
      );
      return attachmentReply ??
          AiBrainReply(
            text: _localized(
              languageCode,
              gu: 'ફાઇલ મોકલી છે, પણ Cloud AI સુધી પહોંચી શક્યું નથી. કૃપા કરીને થોડી વારમાં ફરી પ્રયત્ન કરો.',
              hi: 'फ़ाइल भेजी गई, लेकिन Cloud AI तक नहीं पहुँच सकी। थोड़ी देर बाद फिर कोशिश करें।',
              en: 'I could not reach Cloud AI with those files. Please try again shortly.',
            ),
            source: 'attachment_cloud_offline',
            emotion: CompanionEmotion.thinking,
          );
    }

    // 0.2 Jarvis Smart Routines (Phone + ESP8266 Smart Home in one command)
    final routine = await const JarvisRoutinesService().tryRunRoutine(
      lower: lower,
      nativeBridge: nativeBridge,
      iotService: iotService,
      devices: devices,
      authToken: authToken ?? '',
    );
    if (routine != null) {
      return AiBrainReply(
        text: _localized(
          languageCode,
          gu: routine.messageGu,
          hi: routine.messageHi,
          en: routine.messageEn,
        ),
        source: 'routine:${routine.routineId}',
        emotion: CompanionEmotion.celebrating,
      );
    }

    // 00. Morning Jarvis Briefing ("મારો દિવસ શરૂ કર" / "Morning briefing")
    final briefingReply = await _tryMorningBriefing(
      lower: lower,
      lang: languageCode,
      is29: is29,
      firstName: firstName,
    );
    if (briefingReply != null) {
      return briefingReply;
    }

    // 0A. Smart Time-Based Reminder & System Alarm Engine (100% Offline Native Android)
    final reminderAlarmReply = await _tryReminderOrAlarm(
      raw: trimmed,
      lower: lower,
      lang: languageCode,
      is29: is29,
    );
    if (reminderAlarmReply != null) {
      return reminderAlarmReply;
    }

    // 0B. Spedo Personal Memory Engine (100% Offline & Permanent: "યાદ રાખ" / "Remember" / Recall / Clear)
    final memoryReply = await _tryPersonalMemory(
      raw: trimmed,
      lower: lower,
      lang: languageCode,
      is29: is29,
    );
    if (memoryReply != null) {
      return memoryReply;
    }

    // 1. Layer 1: Offline Local Jarvis & Smart Conversational Engine (Instant, 0 API Key)
    final localReply = await _tryLocalEngine(
      raw: trimmed,
      lower: lower,
      lang: languageCode,
      devices: devices,
      is29: is29,
      firstName: firstName,
      authToken: authToken,
    );
    if (localReply != null) {
      return localReply;
    }

    // 1B. Zero-API Auto-Memory Learner (quietly remembers exams, birthdays, goals, favorites)
    await const LocalMemoryLearner().tryAutoLearn(trimmed);

    // 1C. Zero-API Offline Knowledge & Small-Talk Pack (JEE/Science formulas, small-talk, GK)
    final kbHit = await LocalKnowledgeService.instance.lookup(
      lowerQuery: lower,
      languageCode: languageCode,
    );
    if (kbHit != null) {
      return AiBrainReply(
        text: kbHit.text,
        source: 'local_knowledge:${kbHit.category}',
        emotion: kbHit.category == 'smalltalk'
            ? CompanionEmotion.happy
            : CompanionEmotion.speaking,
      );
    }

    // Check internet connectivity before live search / cloud AI
    final connectivity = await Connectivity().checkConnectivity();
    if (connectivity.contains(ConnectivityResult.none)) {
      return AiBrainReply(
        text: _localized(
          languageCode,
          gu: is29
              ? 'અત્યારે ઇન્ટરનેટ બંધ છે, પણ ચિંતા ન કરો — હું ઓફલાઇનમાં પણ રિમાઇન્ડર, અલાર્મ, મેમરી, કોલ, ટોર્ચ, વોલ્યુમ અને Spedo Device માટે તમારી સાથે જ છું!'
              : 'બોસ, ઇન્ટરનેટ બંધ છે — પણ 23 ઓફલાઇનમાં પણ ફુલ પાવરમાં છે! રિમાઇન્ડર, અલાર્મ, મેમરી, કોલ, ટોર્ચ, ગણિત કે Spedo Device હમણાં જ ચલાવી દઉં.',
          hi: is29
              ? 'अभी इंटरनेट बंद है, पर चिंता मत कीजिए — मैं ऑफलाइन में भी रिमाइंडर, अलार्म, मेमोरी, कॉल, टॉर्च और Spedo Device के लिए आपके साथ हूँ।'
              : 'बॉस, इंटरनेट बंद है — लेकिन 23 ऑफलाइन में भी फुल पावर में है! रिमाइंडर, अलार्म, मेमोरी, कॉल, टॉर्च या Spedo Device अभी चला सकता हूँ।',
          en: is29
              ? 'You are offline right now, no worries — I am still right here for reminders, alarms, memory, calls, torch, and Spedo Device.'
              : 'No internet right now, boss — but 23 is still running at full offline power for reminders, alarms, memory, calls, torch, and Spedo Device!',
        ),
        source: 'local',
        emotion: CompanionEmotion.thinking,
      );
    }

    // User-owned Gemini pool keys are always tried before user-owned text pools and server keys.
    if (!userPoolOnly) {
      final triedKeys = <String>{};
      for (final account in voicePoolAccounts.where((account) =>
          account.provider == VoicePoolProvider.gemini &&
          account.enabled &&
          !account.isCoolingDown)) {
        final key = account.apiKey.trim();
        if (key.isEmpty || !triedKeys.add(key)) continue;
        final cloudReply = await _tryGeminiCloud(
          trimmed: trimmed,
          languageCode: languageCode,
          key: key,
          proxy: '',
          is29: is29,
          masterSystemPrompt: effectiveMasterPrompt,
        );
        if (cloudReply != null) return cloudReply;
      }

      final legacyKey = customApiKey.trim();
      if (legacyKey.isNotEmpty && triedKeys.add(legacyKey)) {
        final cloudReply = await _tryGeminiCloud(
          trimmed: trimmed,
          languageCode: languageCode,
          key: legacyKey,
          proxy: '',
          is29: is29,
          masterSystemPrompt: effectiveMasterPrompt,
        );
        if (cloudReply != null) return cloudReply;
      }
    }

    // User-owned Groq models and OpenRouter free are the next choice. Attachments
    // stay on the server path because this fallback accepts text only.
    if (attachments.isEmpty && voicePoolFallbackService != null) {
      try {
        final poolReply = await voicePoolFallbackService.reply(
          text: trimmed,
          companionId: companionId,
          languageCode: languageCode,
          userName: userName,
          accounts: userPoolOnly
              ? voicePoolAccounts
              : voicePoolAccounts
                  .where(
                      (account) => account.provider != VoicePoolProvider.gemini)
                  .toList(),
          masterSystemPrompt: effectiveMasterPrompt,
        );
        return AiBrainReply(
          text: poolReply.text,
          source: 'voice_pool_${poolReply.provider.toLowerCase()}',
          emotion: CompanionEmotion.speaking,
        );
      } catch (_) {
        // Continue to the configured server fallback when every user key fails.
      }
    }
    if (userPoolOnly) {
      return const AiBrainReply(
          text: '',
          source: 'no_user_provider',
          emotion: CompanionEmotion.thinking);
    }

    // Configured proxy and Supabase-owned keys are last-resort fallbacks.
    final proxy = AppConfig.defaultProxyEndpoint.trim();
    if (proxy.isNotEmpty) {
      final cloudReply = await _tryGeminiCloud(
        trimmed: trimmed,
        languageCode: languageCode,
        key: '',
        proxy: proxy,
        is29: is29,
        masterSystemPrompt: effectiveMasterPrompt,
      );
      if (cloudReply != null) return cloudReply;
    }

    final supabaseBrainReply = await _trySupabaseCloudBrain(
      query: trimmed,
      languageCode: languageCode,
      companionId: companionId,
      userName: firstName,
      authToken: authToken,
      preferFastKnowledge: preferFastKnowledge,
      bondContext: bondContext,
      masterSystemPrompt: effectiveMasterPrompt,
    );
    if (supabaseBrainReply != null) {
      return supabaseBrainReply;
    }

    // 3. Clean Cloud Offline / Retry Reply (Old News/Weather/ISRO fallback removed)
    return AiBrainReply(
      text: _localized(
        languageCode,
        gu: is29
            ? 'અત્યારે Cloud AI સાથે કનેક્ટ થઈ શક્યું નથી. કૃપા કરીને ઇન્ટરનેટ તપાસીને ફરી બોલો.'
            : 'બોસ, અત્યારે Cloud AI સર્વર રિસ્પોન્ડ નથી કરી રહ્યું. ઇન્ટરનેટ ચેક કરીને ફરી પ્રયત્ન કરો.',
        hi: is29
            ? 'अभी Cloud AI से कनेक्ट नहीं हो पाया। कृपया इंटरनेट जाँचकर फिर बोलें।'
            : 'बॉस, अभी Cloud AI सर्वर रिस्पॉन्ड नहीं कर रहा। इंटरनेट चेक करके फिर कोशिश करें।',
        en: is29
            ? 'Could not reach Cloud AI right now. Please check your internet and try again.'
            : 'Cloud AI is unreachable right now, boss. Check your internet and try again.',
      ),
      source: 'cloud_offline',
      emotion: CompanionEmotion.thinking,
    );
  }

  String _cleanFirstName(String userName) {
    final clean = userName.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'spedo user') return '';
    return clean.split(RegExp(r'\s+')).first;
  }

  Future<AiBrainReply?> _tryMorningBriefing({
    required String lower,
    required String lang,
    required bool is29,
    required String firstName,
  }) async {
    final isBriefing = lower.contains('morning briefing') ||
        lower.contains('start my day') ||
        lower.contains('my day') ||
        lower.contains('મારો દિવસ શરૂ') ||
        lower.contains('સુપ્રભાત બ્રીફિંગ') ||
        lower.contains('બ્રીફિંગ') ||
        lower.contains('मेरा दिन शुरू') ||
        lower.contains('मॉर्निंग ब्रीफिंग');
    if (!isBriefing) return null;

    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final dateStr = '${now.day}/${now.month}/${now.year}';
    final namePart = firstName.isNotEmpty ? ' $firstName' : '';

    final stats = await nativeBridge.getMobileDoctorStats();
    final pct = stats['batteryPct'] ?? 0;

    final quotesGu = [
      'નાના પગલાં રોજ લેવાથી જ મોટી સફળતા બને છે!',
      'આજનો દિવસ નવી શરૂઆત અને મોટી જીત માટે છે!',
      'તમારી મહેનત જ તમારી સૌથી મોટી તાકાત છે!',
      'સતત પ્રયાસ કરનાર ક્યારેય હારતો નથી!',
      'આજે એક નવું લક્ષ્ય પૂરું કરીને બતાવો!',
    ];
    final quotesHi = [
      'छोटे-छोटे कदम ही रोज़ बड़ी सफलता बनाते हैं!',
      'आज का दिन नई शुरुआत और बड़ी जीत के लिए है!',
      'आपकी मेहनत ही आपकी सबसे बड़ी ताकत है!',
      'लगातार प्रयास करने वाला कभी नहीं हारता!',
      'आज एक नया लक्ष्य पूरा करके दिखाइए!',
    ];
    final quotesEn = [
      'Small consistent steps build extraordinary wins!',
      'Today is a fresh start for something great!',
      'Your focus and effort are your biggest superpower!',
      'Keep moving forward — progress beats perfection!',
      'Make today count with one bold step!',
    ];
    final qIdx = now.day % quotesGu.length;
    final quote = _localized(
      lang,
      gu: quotesGu[qIdx],
      hi: quotesHi[qIdx],
      en: quotesEn[qIdx],
    );

    final greeting = _localized(
      lang,
      gu: is29
          ? 'સુપ્રભાત$namePart! હું 29 છું — આશા છે તમારો દિવસ ખૂબ જ સુંદર જાય.'
          : 'સુપ્રભાત$namePart! હું 23 છું — ચાલો આજે ફુલ એનર્જી સાથે દિવસ શરૂ કરીએ!',
      hi: is29
          ? 'सुप्रभात$namePart! मैं 29 हूँ — उम्मीद है आपका दिन बहुत सुंदर हो।'
          : 'सुप्रभात$namePart! मैं 23 हूँ — चलिए फुल एनर्जी के साथ दिन शुरू करते हैं!',
      en: is29
          ? 'Good morning$namePart! I am 29 — wishing you a calm and wonderful day.'
          : 'Good morning$namePart! 23 here — let us kick off today at full power!',
    );

    final coreInfo = _localized(
      lang,
      gu: 'તારીખ $dateStr, સમય $hh:$mm, ફોન બેટરી $pct%. આજનો વિચાર: $quote',
      hi: 'तारीख $dateStr, समय $hh:$mm, फोन बैटरी $pct%। आज का विचार: $quote',
      en: 'Date $dateStr, time $hh:$mm, battery $pct%. Thought for today: $quote',
    );

    final connectivity = await Connectivity().checkConnectivity();
    if (connectivity.contains(ConnectivityResult.none)) {
      return AiBrainReply(
        text: '$greeting $coreInfo',
        source: 'morning_briefing',
        emotion: CompanionEmotion.celebrating,
      );
    }

    return AiBrainReply(
      text: '$greeting $coreInfo',
      source: 'morning_briefing',
      emotion: CompanionEmotion.celebrating,
    );
  }

  String _normalizeDigits(String input) {
    const guDigits = ['૦', '૧', '૨', '૩', '૪', '૫', '૬', '૭', '૮', '૯'];
    const hiDigits = ['०', '१', '२', '३', '४', '५', '६', '७', '८', '९'];
    var out = input;
    for (int i = 0; i < 10; i++) {
      out = out.replaceAll(guDigits[i], '$i').replaceAll(hiDigits[i], '$i');
    }
    return out;
  }

  Future<AiBrainReply?> _tryReminderOrAlarm({
    required String raw,
    required String lower,
    required String lang,
    required bool is29,
  }) async {
    final normLower = _normalizeDigits(lower);
    final normRaw = _normalizeDigits(raw);

    // 1. Time-based Reminder
    final isReminderIntent = normLower.contains('remind') ||
        normLower.contains('રિમાઇન્ડર') ||
        normLower.contains('યાદ અપાવ') ||
        normLower.contains('yad apav') ||
        normLower.contains('યાદ દેવડાવ') ||
        normLower.contains('याद दिला') ||
        normLower.contains('रिमाइंडर');

    if (isReminderIntent) {
      final durMatch = RegExp(
        r'(\d+)\s*(sec|second|seconds|સેકન્ડ|સેકંડ|सेकंड|min|mins|minute|minutes|મિનિટ|मिनट|hr|hrs|hour|hours|કલાક|kalak|घंटा|घंटे)',
        caseSensitive: false,
      ).firstMatch(normLower);

      if (durMatch != null) {
        final amount = int.tryParse(durMatch.group(1) ?? '') ?? 0;
        final unit = (durMatch.group(2) ?? '').toLowerCase();
        if (amount > 0) {
          int delaySeconds = amount * 60;
          String unitLabelGu = 'મિનિટ';
          String unitLabelHi = 'मिनट';
          String unitLabelEn = amount == 1 ? 'minute' : 'minutes';

          if (unit.startsWith('sec') ||
              unit.contains('સેક') ||
              unit.contains('सेक')) {
            delaySeconds = amount;
            unitLabelGu = 'સેકન્ડ';
            unitLabelHi = 'सेकंड';
            unitLabelEn = amount == 1 ? 'second' : 'seconds';
          } else if (unit.startsWith('h') ||
              unit.contains('કલાક') ||
              unit.contains('kalak') ||
              unit.contains('घंट')) {
            delaySeconds = amount * 3600;
            unitLabelGu = 'કલાક';
            unitLabelHi = 'घंटे';
            unitLabelEn = amount == 1 ? 'hour' : 'hours';
          }

          var taskText = normRaw
              .replaceAll(
                RegExp(
                  r'(\d+)\s*(sec|second|seconds|સેકન્ડ|સેકંડ|सेकंड|min|mins|minute|minutes|મિનિટ|मिनट|hr|hrs|hour|hours|કલાક|kalak|घंटा|घंटे)',
                  caseSensitive: false,
                ),
                ' ',
              )
              .replaceAll(
                RegExp(
                  r'(remind me|reminder|in|after|to|for|પછી|pachi|યાદ અપાવજે|યાદ અપાવજો|યાદ અપાવ|yad apavje|yad apav|રિમાઇન્ડર|બાદ|बाद|याद दिलाना|याद दिलाओ|रिमाइंडर)',
                  caseSensitive: false,
                ),
                ' ',
              )
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();

          if (taskText.isEmpty) {
            taskText = _localized(
              lang,
              gu: 'તમારું સેટ કરેલું રિમાઇન્ડર',
              hi: 'आपका सेट किया गया रिमाइंडर',
              en: 'Your scheduled reminder',
            );
          }

          final ok = await nativeBridge.scheduleReminder(
            delaySeconds: delaySeconds,
            title: 'Spedo AI Reminder',
            message: taskText,
          );

          return AiBrainReply(
            text: ok
                ? _localized(
                    lang,
                    gu: is29
                        ? 'ચોક્કસ! $amount $unitLabelGu પછી હું તમને પ્રેમથી "$taskText" યાદ અપાવી દઈશ.'
                        : 'ડન બોસ! $amount $unitLabelGu પછી 23 તમને "$taskText" યાદ અપાવી દેશે.',
                    hi: is29
                        ? 'ज़रूर! $amount $unitLabelHi बाद मैं आपको प्यार से "$taskText" याद दिला दूँगी।'
                        : 'डन बॉस! $amount $unitLabelHi बाद 23 आपको "$taskText" याद दिला देगा।',
                    en: is29
                        ? 'Of course! I will gently remind you about "$taskText" in $amount $unitLabelEn.'
                        : 'Locked in, boss! 23 will remind you about "$taskText" in $amount $unitLabelEn.',
                  )
                : _localized(
                    lang,
                    gu: 'રિમાઇન્ડર સેટ ન થઈ શક્યું. સેટિંગ્સમાંથી Notification પરમિશન ચાલુ કરો.',
                    hi: 'रिमाइंडर सेट नहीं हो सका। सेटिंग्स से Notification अनुमति चालू करें।',
                    en: 'Could not schedule reminder. Please enable Notification permission in Settings.',
                  ),
            source: 'local_reminder',
            emotion:
                ok ? CompanionEmotion.celebrating : CompanionEmotion.thinking,
          );
        }
      }
    }

    // 2. System Alarm
    final isAlarmIntent = normLower.contains('alarm') ||
        normLower.contains('અલાર્મ') ||
        normLower.contains('એલાર્મ') ||
        normLower.contains('अलार्म') ||
        normLower.contains('wake me') ||
        normLower.contains('ઉઠાડજે') ||
        normLower.contains('उठा देना');

    if (isAlarmIntent) {
      final timeMatch = RegExp(
        r'(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?',
        caseSensitive: false,
      ).firstMatch(normLower);

      if (timeMatch != null) {
        var hour = int.tryParse(timeMatch.group(1) ?? '') ?? -1;
        final minute = int.tryParse(timeMatch.group(2) ?? '0') ?? 0;
        final meridiem = (timeMatch.group(3) ?? '').toLowerCase();

        if (hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59) {
          final isEveningOrNight = meridiem.startsWith('p') ||
              normLower.contains('સાંજે') ||
              normLower.contains('રાત્રે') ||
              normLower.contains('બપોરે') ||
              normLower.contains('sanje') ||
              normLower.contains('ratre') ||
              normLower.contains('शाम') ||
              normLower.contains('रात') ||
              normLower.contains('दोपहर');
          final isMorning = meridiem.startsWith('a') ||
              normLower.contains('સવારે') ||
              normLower.contains('savare') ||
              normLower.contains('सुबह');

          if (isEveningOrNight && hour < 12) {
            hour += 12;
          } else if (isMorning && hour == 12) {
            hour = 0;
          }

          final ok = await nativeBridge.setAlarm(
            hour: hour,
            minute: minute,
            message: 'Spedo AI Alarm',
          );

          final hh = hour.toString().padLeft(2, '0');
          final mm = minute.toString().padLeft(2, '0');
          return AiBrainReply(
            text: ok
                ? _localized(
                    lang,
                    gu: is29
                        ? 'ચોક્કસ! $hh:$mm નો અલાર્મ સેટ કરી દીધો છે, નિશ્ચિંત રહો.'
                        : 'ડન બોસ! $hh:$mm નો અલાર્મ સેટ થઈ ગયો છે!',
                    hi: is29
                        ? 'ज़रूर! $hh:$mm का अलार्म सेट कर दिया है, निश्चिंत रहिए।'
                        : 'डन बॉस! $hh:$mm का अलार्म सेट हो गया है!',
                    en: is29
                        ? 'All set! Your alarm for $hh:$mm is ready, rest easy.'
                        : 'Boom! Alarm locked in for $hh:$mm, boss.',
                  )
                : _localized(
                    lang,
                    gu: 'અલાર્મ એપ ખુલી શકી નહીં. ફોનમાં Clock એપ ચેક કરો.',
                    hi: 'अलार्म सेट नहीं हो सका। फोन में Clock ऐप चेक करें।',
                    en: 'Could not set the system alarm. Please check your Clock app.',
                  ),
            source: 'local_alarm',
            emotion:
                ok ? CompanionEmotion.celebrating : CompanionEmotion.thinking,
          );
        }
      }
    }

    return null;
  }

  Future<List<String>> _loadMemories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_memoryPrefsKey) ?? <String>[];
  }

  Future<void> _saveMemories(List<String> list) async {
    final prefs = await SharedPreferences.getInstance();
    final capped = list.length > 100 ? list.sublist(list.length - 100) : list;
    await prefs.setStringList(_memoryPrefsKey, capped);
  }

  Future<AiBrainReply?> _tryPersonalMemory({
    required String raw,
    required String lower,
    required String lang,
    required bool is29,
  }) async {
    final saveTriggers = [
      'યાદ રાખજે કે ',
      'યાદ રાખ કે ',
      'યાદ રાખજે ',
      'યાદ રાખ ',
      'याद रखना कि ',
      'याद रख कि ',
      'याद रख ',
      'remember that ',
      'remember ',
      'yad rakh ke ',
      'yad rakh ',
    ];
    for (final trig in saveTriggers) {
      if (lower.startsWith(trig)) {
        final fact = raw.substring(trig.length).trim();
        if (fact.isEmpty) break;
        final mems = await _loadMemories();
        if (!mems.contains(fact)) {
          mems.add(fact);
          await _saveMemories(mems);
        }
        return AiBrainReply(
          text: _localized(
            lang,
            gu: is29
                ? 'ચોક્કસ, મેં સાચવીને યાદ રાખી લીધું છે: "$fact"'
                : 'પાક્કું બોસ! 23 ના બ્રેઇનમાં સેવ થઈ ગયું: "$fact"',
            hi: is29
                ? 'ज़रूर, मैंने संभालकर याद रख लिया है: "$fact"'
                : 'पक्का बॉस! 23 की मेमोरी में सेव हो गया: "$fact"',
            en: is29
                ? 'Saved safely to your personal memory: "$fact"'
                : 'Locked into 23 memory vault, boss: "$fact"',
          ),
          source: 'personal_memory',
          emotion: CompanionEmotion.celebrating,
        );
      }
    }

    if (lower.contains('clear memory') ||
        lower.contains('forget all') ||
        lower.contains('મેમરી સાફ') ||
        lower.contains('મેમરી ડિલીટ')) {
      await _saveMemories(<String>[]);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'તમારી બધી પર્સનલ મેમરી સાફ કરી દીધી છે.',
          hi: 'आपकी सभी पर्सनल मेमोरी साफ कर दी गई है।',
          en: 'Cleared all your saved personal memories.',
        ),
        source: 'personal_memory',
        emotion: CompanionEmotion.working,
      );
    }

    if (lower.contains('my memor') ||
        lower.contains('what did i tell you to remember') ||
        lower.contains('મારી મેમરી') ||
        lower.contains('શું યાદ રાખવા') ||
        lower.contains('मेरी मेमोरी') ||
        lower.contains('क्या याद रखने')) {
      final mems = await _loadMemories();
      if (mems.isEmpty) {
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'તમે હજી કંઈ યાદ રાખવા કહ્યું નથી. બોલો "યાદ રાખ ..." અને હું તરત સેવ કરી લઈશ!',
            hi: 'आपने अभी तक कुछ याद रखने को नहीं कहा है। बोलिए "याद रख ..." और मैं सेव कर लूँगा!',
            en: 'You have no saved memories yet. Say "Remember ..." and I will keep it forever!',
          ),
          source: 'personal_memory',
          emotion: CompanionEmotion.happy,
        );
      }
      final recent = mems.reversed.take(5).join(' • ');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'મને તમારી આ ${mems.length} વાતો યાદ છે: $recent',
          hi: 'मुझे आपकी ये ${mems.length} बातें याद हैं: $recent',
          en: 'I remember ${mems.length} things for you: $recent',
        ),
        source: 'personal_memory',
        emotion: CompanionEmotion.happy,
      );
    }

    final mems = await _loadMemories();
    if (mems.isNotEmpty) {
      final stopWords = <String>{
        'what',
        'where',
        'when',
        'is',
        'are',
        'my',
        'the',
        'in',
        'on',
        'at',
        'of',
        'મારી',
        'મારું',
        'મારો',
        'ક્યાં',
        'શું',
        'છે',
        'હતી',
        'હતું',
        'કે',
        'मेरा',
        'मेरी',
        'कहाँ',
        'क्या',
        'है',
        'था',
        'थी',
      };
      final queryTokens = lower
          .replaceAll(RegExp(r'[?!.,]'), ' ')
          .split(RegExp(r'\s+'))
          .where((w) => w.length >= 2 && !stopWords.contains(w))
          .toList();

      if (queryTokens.isNotEmpty) {
        String? bestMatch;
        int bestScore = 0;
        for (final fact in mems.reversed) {
          final fLow = fact.toLowerCase();
          int score = 0;
          for (final tok in queryTokens) {
            if (fLow.contains(tok)) score++;
          }
          if (score > bestScore) {
            bestScore = score;
            bestMatch = fact;
          }
        }
        if (bestMatch != null &&
            bestScore >= 1 &&
            (queryTokens.length == 1 ||
                bestScore >= 2 ||
                lower.contains('માર') ||
                lower.contains('my ') ||
                lower.contains('ક્યાં') ||
                lower.contains('where'))) {
          return AiBrainReply(
            text: _localized(
              lang,
              gu: 'તમારી યાદદાસ્ત મુજબ: $bestMatch',
              hi: 'आपकी सेव की गई मेमोरी के अनुसार: $bestMatch',
              en: 'From your personal memory: $bestMatch',
            ),
            source: 'personal_memory',
            emotion: CompanionEmotion.happy,
          );
        }
      }
    }

    return null;
  }

  Future<AiBrainReply?> _tryGeminiCloud({
    required String trimmed,
    required String languageCode,
    required String key,
    required String proxy,
    required bool is29,
    required String masterSystemPrompt,
  }) async {
    try {
      final langName = languageCode == 'gu'
          ? 'Gujarati'
          : languageCode == 'hi'
              ? 'Hindi'
              : 'English';

      final uri = key.isNotEmpty
          ? Uri.parse('${AppConfig.geminiFlashBaseUrl}?key=$key')
          : Uri.parse(proxy);

      final body = {
        'systemInstruction': {
          'parts': [
            {
              'text': masterSystemPrompt.trim().isEmpty
                  ? 'You are companion ${is29 ? '29' : '23'}, a personal researcher and problem-solving partner. Reply naturally in $langName.'
                  : masterSystemPrompt.trim()
            },
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': trimmed},
            ]
          }
        ],
        'tools': [
          {'google_search': {}}
        ],
      };

      var response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 400) {
        final fallbackBody = Map<String, dynamic>.from(body)..remove('tools');
        response = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(fallbackBody),
            )
            .timeout(const Duration(seconds: 10));
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = data['candidates'] as List<dynamic>?;
        final text = candidates?.isNotEmpty == true
            ? (candidates!.first['content']?['parts']?[0]?['text'] ?? '')
                .toString()
                .trim()
            : '';
        if (text.isNotEmpty) {
          final emotion = _inferEmotionFromReply(trimmed, text);
          return AiBrainReply(text: text, source: 'cloud', emotion: emotion);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<AiBrainReply?> _tryLocalEngine({
    required String raw,
    required String lower,
    required String lang,
    required List<SpedoDevice> devices,
    required bool is29,
    required String firstName,
    String? authToken,
  }) async {
    final namePart = firstName.isNotEmpty ? ' $firstName' : '';
    // Volume Control (Offline Native Android)
    if (lower.contains('volume') ||
        lower.contains('વોલ્યુમ') ||
        lower.contains('અવાજ') ||
        lower.contains('आवाज़') ||
        lower.contains('mute') ||
        lower.contains('મ્યૂટ')) {
      String action = 'up';
      if (lower.contains('unmute') || lower.contains('અનમ્યૂટ')) {
        action = 'unmute';
      } else if (lower.contains('mute') ||
          lower.contains('silent') ||
          lower.contains('મ્યૂટ') ||
          lower.contains('બંધ')) {
        action = 'mute';
      } else if (lower.contains('max') ||
          lower.contains('full') ||
          lower.contains('ફુલ')) {
        action = 'max';
      } else if (lower.contains('down') ||
          lower.contains('low') ||
          lower.contains('decrease') ||
          lower.contains('ઓછો') ||
          lower.contains('ઘટાડ') ||
          lower.contains('कम')) {
        action = 'down';
      }
      await nativeBridge.adjustVolume(action);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: action == 'mute'
              ? 'ફોનનો અવાજ મ્યૂટ કરી દીધો છે.'
              : action == 'down'
                  ? 'અવાજ ઓછો કરી દીધો છે.'
                  : 'અવાજ વધારી દીધો છે.',
          hi: action == 'mute'
              ? 'वॉल्यूम म्यूट कर दिया गया है।'
              : action == 'down'
                  ? 'आवाज़ कम कर दी गई है।'
                  : 'आवाज़ बढ़ा दी गई है।',
          en: action == 'mute'
              ? 'Volume muted.'
              : action == 'down'
                  ? 'Volume lowered.'
                  : 'Volume increased.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    // Brightness Control (Offline Native Android)
    if (lower.contains('brightness') ||
        lower.contains('બ્રાઇટનેસ') ||
        lower.contains('ब्राइटनेस')) {
      double level = 0.75;
      if (lower.contains('full') ||
          lower.contains('max') ||
          lower.contains('high') ||
          lower.contains('વધાર') ||
          lower.contains('ફુલ') ||
          lower.contains('बढ़ा')) {
        level = 1.0;
      } else if (lower.contains('low') ||
          lower.contains('min') ||
          lower.contains('down') ||
          lower.contains('ઓછી') ||
          lower.contains('ઘટાડ') ||
          lower.contains('कम')) {
        level = 0.25;
      }
      await nativeBridge.setBrightness(level);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: level >= 0.8
              ? 'સ્ક્રીનની બ્રાઇટનેસ ફુલ કરી દીધી છે.'
              : 'સ્ક્રીનની બ્રાઇટનેસ ઓછી કરી દીધી છે.',
          hi: level >= 0.8
              ? 'स्क्रीन की ब्राइटनेस बढ़ा दी गई है।'
              : 'स्क्रीन की ब्राइटनेस कम कर दी गई है।',
          en: level >= 0.8
              ? 'Screen brightness set to high.'
              : 'Screen brightness lowered.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    if (lower == 'hi' ||
        lower == 'hello' ||
        lower == 'hey' ||
        lower == 'hii' ||
        lower.contains('namaste') ||
        lower.contains('નમસ્તે') ||
        lower.contains('હાય') ||
        lower.contains('હેલો')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: is29
              ? 'હાય$namePart! હું 29 છું — તમારી Spedo AI સાથી. કેમ છો? બોલો, આજે હું તમારી શું મદદ કરું?'
              : 'હેય$namePart! હું 23 છું — Spedo AI નો ફુલ-એનર્જી સાથી! બોલો બોસ, આજે કયું મિશન પૂરું કરીએ?',
          hi: is29
              ? 'हाय$namePart! मैं 29 हूँ — आपकी Spedo AI साथी। बताइए, आज मैं आपकी क्या मदद करूँ?'
              : 'हे$namePart! मैं 23 हूँ — Spedo AI का फुल-एनर्जी दोस्त! बोलो बॉस, आज कौन सा काम करें?',
          en: is29
              ? 'Hi$namePart! I am 29, your warm Spedo AI companion. How can I help you today?'
              : 'Hey$namePart! 23 here, your energetic Spedo AI buddy! What mission are we tackling today?',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    if (lower.contains('good morning') || lower.contains('સુપ્રભાત')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: is29
              ? 'સુપ્રભાત$namePart! તમારો દિવસ શાંત, ખુશખુશાલ અને સફળ જાય — તમારું ધ્યાન રાખજો!'
              : 'સુપ્રભાત$namePart! 23 તૈયાર છે — ચાલો આજે કમાલ કરી દઈએ!',
          hi: is29
              ? 'सुप्रभात$namePart! आपका दिन शांत, खुशहाल और सफल हो — अपना ध्यान रखिएगा!'
              : 'सुप्रभात$namePart! 23 तैयार है — चलिए आज कमाल करते हैं!',
          en: is29
              ? 'Good morning$namePart! Wishing you a peaceful and wonderful day ahead!'
              : 'Good morning$namePart! 23 is charged up — let us crush today!',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    if (lower.contains('good night') || lower.contains('શુભ રાત્રી')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: is29
              ? 'શુભ રાત્રી$namePart! મીઠી નીંદર લો અને સરસ આરામ કરો, હું સવારે અહીં જ રાહ જોઈશ.'
              : 'ગુડ નાઇટ$namePart! ફુલ રિચાર્જ થઈ જાવ, કાલે ફરી ધમાલ કરીશું!',
          hi: is29
              ? 'शुभ रात्रि$namePart! आराम से सोइए, मैं सुबह यहीं आपकी मदद के लिए रहूँगी।'
              : 'गुड नाइट$namePart! फुल रिचार्ज हो जाइए, कल फिर धमाल करेंगे!',
          en: is29
              ? 'Good night$namePart! Sleep peacefully, I will be right here in the morning.'
              : 'Good night$namePart! Recharge well — 23 will see you at full power tomorrow!',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    if (lower.contains('thank') ||
        lower.contains('આભાર') ||
        lower.contains('ધન્યવાદ') ||
        lower.contains('shukriya')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: is29
              ? 'અરે, તમારી મદદ કરીને મને ખૂબ ખુશી થઈ! જ્યારે જરૂર હોય ત્યારે બોલાવી લેજો.'
              : 'એની ટાઇમ બોસ! 23 હંમેશા તમારી ટીમમાં છે!',
          hi: is29
              ? 'अरे, आपकी मदद करके मुझे बहुत खुशी हुई! जब भी ज़रूरत हो, बुला लीजिएगा।'
              : 'एनी टाइम बॉस! 23 हमेशा आपकी टीम में है!',
          en: is29
              ? 'Always happy to help you! Just call me anytime you need anything.'
              : 'Anytime, boss! 23 always has your back!',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    if (lower.contains('joke') ||
        lower.contains('જોક') ||
        lower.contains('ચુટકુલો')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'ટીચરે પૂછ્યું: કમ્પ્યુટર અને માણસમાં શું ફરક? વિદ્યાર્થી બોલ્યો: કમ્પ્યુટરમાં મેમરી ફુલ થાય તો હેંગ થાય, અને માણસમાં ખાલી હોય તો પણ હેંગ થાય!',
          hi: 'टीचर: कंप्यूटर और इंसान में क्या फर्क है? छात्र: कंप्यूटर की मेमोरी फुल हो तो हैंग होता है, इंसान की खाली हो तो भी!',
          en: 'Why did the smartphone need glasses? Because it lost all its contacts!',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    if (lower.contains('motivat') ||
        lower.contains('સુવિચાર') ||
        lower.contains('મહેનત')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'નાના-નાના પગલાં જ મોટી સફળતા બનાવે છે — આજે જે શરૂ કર્યું છે તે પૂરું કરીને જ રહેજો!',
          hi: 'छोटे-छोटे कदम ही बड़ी सफलता बनाते हैं — बस लगातार आगे बढ़ते रहिए!',
          en: 'Small consistent steps build extraordinary results. Keep pushing forward!',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    if (lower.contains('kem cho') ||
        lower.contains('કેમ છો') ||
        lower.contains('how are you') ||
        lower.contains('kaise ho')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'હું એકદમ મજામાં અને ફુલ એનર્જીમાં છું! તમે કેમ છો?',
          hi: 'मैं बिल्कुल बढ़िया और फुल एनर्जी में हूँ! आप कैसे हैं?',
          en: 'I am feeling awesome and charged up! How are you doing?',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    if (lower.contains('who are you') ||
        lower.contains('your name') ||
        lower.contains('તારું નામ') ||
        lower.contains('કોણ છો')) {
      return AiBrainReply(
        text: _localized(
          lang,
          gu: is29
              ? 'હું 29 છું — પ્રતીકે બનાવેલા Spedo AI ની સ્માર્ટ અને પ્રેમાળ સાથી! 23 મારો પાર્ટનર છે.'
              : 'હું 23 છું — પ્રતીકે બનાવેલા Spedo AI નો ફાસ્ટ અને સ્માર્ટ બડી! 29 મારી પાર્ટનર છે.',
          hi: is29
              ? 'मैं 29 हूँ — प्रतीक द्वारा बनाए गए Spedo AI की स्मार्ट और प्यारी साथी! 23 मेरा पार्टनर है।'
              : 'मैं 23 हूँ — प्रतीक द्वारा बनाए गए Spedo AI का फास्ट और स्मार्ट बडी! 29 मेरी पार्टनर है।',
          en: is29
              ? 'I am 29, the warm and caring companion of Spedo AI created by Pratik — partnered with 23!'
              : 'I am 23, the fast and energetic buddy of Spedo AI created by Pratik — partnered with 29!',
        ),
        source: 'local',
        emotion: CompanionEmotion.celebrating,
      );
    }

    final pctMatch =
        RegExp(r'(\d+(?:\.\d+)?)\s*%\s*(?:of|ના)\s*(\d+(?:\.\d+)?)')
            .firstMatch(lower);
    if (pctMatch != null) {
      final p = double.parse(pctMatch.group(1)!);
      final total = double.parse(pctMatch.group(2)!);
      final ans = (p / 100.0) * total;
      final fmt = ans == ans.roundToDouble()
          ? ans.toInt().toString()
          : ans.toStringAsFixed(2);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: '$total ના $p% = $fmt થાય.',
          hi: '$total का $p% = $fmt होता है।',
          en: '$p% of $total is $fmt.',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    final mathMatch =
        RegExp(r'^(\d+(?:\.\d+)?)\s*([+\-*/x])\s*(\d+(?:\.\d+)?)$')
            .firstMatch(lower);
    if (mathMatch != null) {
      final a = double.parse(mathMatch.group(1)!);
      final op = mathMatch.group(2)!;
      final b = double.parse(mathMatch.group(3)!);
      double ans = 0;
      if (op == '+') ans = a + b;
      if (op == '-') ans = a - b;
      if (op == '*' || op == 'x') ans = a * b;
      if (op == '/' && b != 0) ans = a / b;
      final formatted = ans == ans.roundToDouble()
          ? ans.toInt().toString()
          : ans.toStringAsFixed(2);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'જવાબ છે: $formatted',
          hi: 'जवाब है: $formatted',
          en: 'The answer is $formatted.',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    final unitMatch =
        RegExp(r'^(\d+(?:\.\d+)?)\s*(km|kg|c|f)\s*(?:to|in)\s*(m|g|f|c)$')
            .firstMatch(lower);
    if (unitMatch != null) {
      final v = double.parse(unitMatch.group(1)!);
      final from = unitMatch.group(2)!;
      final to = unitMatch.group(3)!;
      double? res;
      if (from == 'km' && to == 'm') res = v * 1000;
      if (from == 'kg' && to == 'g') res = v * 1000;
      if (from == 'c' && to == 'f') res = (v * 9 / 5) + 32;
      if (from == 'f' && to == 'c') res = (v - 32) * 5 / 9;
      if (res != null) {
        final fmt = res.toStringAsFixed(res == res.roundToDouble() ? 0 : 2);
        return AiBrainReply(
          text: '$v $from = $fmt $to',
          source: 'local',
          emotion: CompanionEmotion.happy,
        );
      }
    }

    if (lower.contains('time') ||
        lower.contains('સમય') ||
        lower.contains('समय') ||
        lower.contains('ketla vagya')) {
      final now = DateTime.now();
      final hh = now.hour.toString().padLeft(2, '0');
      final mm = now.minute.toString().padLeft(2, '0');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'અત્યારે સમય $hh:$mm થયો છે.',
          hi: 'अभी समय $hh:$mm हुआ है।',
          en: 'The current time is $hh:$mm.',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    if (lower.contains('date') ||
        lower.contains('તારીખ') ||
        lower.contains('तारीख')) {
      final now = DateTime.now();
      final d = '${now.day}/${now.month}/${now.year}';
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'આજની તારીખ $d છે.',
          hi: 'आज की तारीख $d है।',
          en: 'Today is $d.',
        ),
        source: 'local',
        emotion: CompanionEmotion.happy,
      );
    }

    if (lower.contains('torch') ||
        lower.contains('flash') ||
        lower.contains('ટોર્ચ') ||
        lower.contains('टॉर्च')) {
      final enable = !(lower.contains('off') ||
          lower.contains('bandh') ||
          lower.contains('બંધ') ||
          lower.contains('बंद'));
      await nativeBridge.toggleTorch(enable);
      return AiBrainReply(
        text: _localized(
          lang,
          gu: enable ? 'ટોર્ચ ચાલુ કરી દીધી છે.' : 'ટોર્ચ બંધ કરી દીધી છે.',
          hi: enable ? 'टॉर्च चालू कर दी गई है।' : 'टॉर्च बंद कर दी गई है।',
          en: enable ? 'Flashlight turned ON.' : 'Flashlight turned OFF.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    if (lower.contains('bluetooth') || lower.contains('બ્લુટુથ')) {
      Future.delayed(const Duration(milliseconds: 450), () {
        nativeBridge.openBluetoothSettings();
      });
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'બ્લુટુથ સેટિંગ્સ ખોલી દીધું છે.',
          hi: 'ब्लूटूथ सेटिंग्स खोल दी गई हैं।',
          en: 'Opened Bluetooth settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    if (lower.contains('mobile data') || lower.contains('ડેટા')) {
      Future.delayed(const Duration(milliseconds: 450), () {
        nativeBridge.openMobileDataSettings();
      });
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'મોબાઇલ ડેટા સેટિંગ્સ ખોલી દીધું છે.',
          hi: 'मोबाइल डेटा सेटिंग्स खोल दी गई हैं।',
          en: 'Opened Mobile Data settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    if (lower.contains('battery') ||
        lower.contains('બેટરી') ||
        lower.contains('बैटरी') ||
        lower.contains('ram')) {
      final stats = await nativeBridge.getMobileDoctorStats();
      final pct = stats['batteryPct'] ?? 0;
      final temp = stats['batteryTempC'] ?? 0;
      final usedRam = stats['usedRamMb'] ?? 0;
      final totalRam = stats['totalRamMb'] ?? 0;
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'બેટરી $pct% ($temp°C) છે અને RAM $usedRam MB / $totalRam MB વપરાય છે.',
          hi: 'बैटरी $pct% ($temp°C) है और RAM $usedRam MB / $totalRam MB उपयोग में है।',
          en: 'Battery is at $pct% ($temp°C) and RAM usage is $usedRam MB / $totalRam MB.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    for (final dev in devices) {
      if (lower.contains(dev.name.toLowerCase()) ||
          lower.contains(dev.hubName.toLowerCase()) ||
          lower.contains(dev.type.toLowerCase())) {
        final turnOn = !(lower.contains('off') ||
            lower.contains('bandh') ||
            lower.contains('બંધ') ||
            lower.contains('बंद'));
        final ok = await iotService.toggleDevice(
          dev,
          turnOn,
          authToken: authToken ?? '',
        );
        return AiBrainReply(
          text: _localized(
            lang,
            gu: ok
                ? '${dev.hubName} → ${dev.name} ${turnOn ? "ચાલુ" : "બંધ"} કરી દીધું છે.'
                : '${dev.name} માટે Spedo cloud command મોકલી શકાઈ નહીં. Internet અને sign-in તપાસો.',
            hi: ok
                ? '${dev.hubName} → ${dev.name} ${turnOn ? "चालू" : "बंद"} कर दिया गया है।'
                : '${dev.name} के लिए Spedo cloud command नहीं भेज सके। Internet और sign-in जाँचें।',
            en: ok
                ? 'Turned ${dev.name} (${dev.hubName}) ${turnOn ? "ON" : "OFF"}.'
                : 'Could not send the Spedo cloud command for ${dev.name}. Check internet and sign-in.',
          ),
          source: 'local',
          emotion:
              ok ? CompanionEmotion.celebrating : CompanionEmotion.thinking,
        );
      }
    }

    // One-shot Open App + Search ("open youtube and search ...", "open amazon and search ...", "search ... on flipkart")
    final openAndSearchEn = RegExp(
      r'^(?:open|launch|start)\s+(.+?)\s+(?:and|&|then|ane|અને|aur|और)\s+(?:search|serch|find|look for|play|khojo|sodho|શોધો|સર્ચ)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    final openAndSearchDirect = RegExp(
      r'^(?:open|launch|start)\s+([a-zA-Z0-9 ]+?)\s+(?:search|serch|play)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    final searchOnApp = RegExp(
      r'^(?:search|serch|find|play)\s+(.+?)\s+(?:on|in)\s+([a-zA-Z0-9 ]+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    String? comboApp;
    String? comboQuery;
    if (openAndSearchEn != null) {
      comboApp = openAndSearchEn.group(1)?.trim();
      comboQuery = openAndSearchEn.group(2)?.trim();
    } else if (openAndSearchDirect != null) {
      comboApp = openAndSearchDirect.group(1)?.trim();
      comboQuery = openAndSearchDirect.group(2)?.trim();
    } else if (searchOnApp != null) {
      comboQuery = searchOnApp.group(1)?.trim();
      comboApp = searchOnApp.group(2)?.trim();
    }
    if (comboApp != null &&
        comboApp.isNotEmpty &&
        comboQuery != null &&
        comboQuery.isNotEmpty) {
      final targetApp = comboApp;
      final targetQuery = comboQuery;
      Future.delayed(const Duration(milliseconds: 400), () {
        nativeBridge.openAppAndSearch(targetApp, targetQuery);
      });
      return AiBrainReply(
        text: _localized(
          lang,
          gu: '$targetApp ખોલીને "$targetQuery" સર્ચ કરી રહ્યો છું!',
          hi: '$targetApp खोलकर "$targetQuery" सर्च कर रहा हूँ!',
          en: 'Opening $targetApp and searching for "$targetQuery"!',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    // In-app Shorts, Reels, Video Open/Play/Pause & Scroll controls
    final cleanCmd = lower.replaceAll(RegExp(r'[.,!?]+$'), '').trim();
    final wantsShorts = cleanCmd == 'shorts' ||
        cleanCmd == 'reels' ||
        cleanCmd == 'શોર્ટ્સ' ||
        cleanCmd == 'शॉर्ट्स' ||
        cleanCmd == 'रील्स' ||
        RegExp(
          r'^(open|play|start|show|launch|kholo|khol|chalu)\s+(youtube\s+)?(shorts|reels)$',
        ).hasMatch(cleanCmd) ||
        RegExp(
          r'(shorts|reels|શોર્ટ્સ|शॉर्ट्स|रील्स)\s+(kholo|khol|chalu|open|ખોલો|ખોલ|ચાલુ|खोलो|खोल|चालू)',
        ).hasMatch(cleanCmd);
    final wantsNextShort = cleanCmd == 'aagal' ||
        cleanCmd == 'આગળ' ||
        cleanCmd == 'अगला' ||
        cleanCmd.contains('next short') ||
        cleanCmd.contains('next reel') ||
        cleanCmd.contains('next video') ||
        cleanCmd.contains('aagal no video') ||
        cleanCmd.contains('aagal video') ||
        cleanCmd.contains('aagal no short') ||
        cleanCmd.contains('aagal scroll') ||
        cleanCmd.contains('આગળનો વીડિયો') ||
        cleanCmd.contains('આગળનો શોર્ટ') ||
        cleanCmd.contains('આગળ વીડિયો') ||
        cleanCmd.contains('આગળ સ્ક્રોલ') ||
        cleanCmd.contains('अगला वीडियो') ||
        cleanCmd.contains('अगला शॉर्ट');
    final wantsPrevShort = cleanCmd == 'pachal' ||
        cleanCmd == 'પાછળ' ||
        cleanCmd == 'पिछला' ||
        cleanCmd.contains('prev short') ||
        cleanCmd.contains('previous short') ||
        cleanCmd.contains('prev reel') ||
        cleanCmd.contains('previous reel') ||
        cleanCmd.contains('previous video') ||
        cleanCmd.contains('pachal no video') ||
        cleanCmd.contains('pachal video') ||
        cleanCmd.contains('pachal no short') ||
        cleanCmd.contains('પાછળનો વીડિયો') ||
        cleanCmd.contains('પાછળનો શોર્ટ') ||
        cleanCmd.contains('પાછળ વીડિયો') ||
        cleanCmd.contains('पिछला वीडियो') ||
        cleanCmd.contains('पिछला शॉर्ट');
    final wantsScrollDown = cleanCmd.contains('scroll down') ||
        cleanCmd.contains('niche scroll') ||
        cleanCmd.contains('niche ja') ||
        cleanCmd.contains('નીચે સ્ક્રોલ') ||
        cleanCmd.contains('नीचे स्क्रॉल');
    final wantsScrollUp = cleanCmd.contains('scroll up') ||
        cleanCmd.contains('upar scroll') ||
        cleanCmd.contains('upar ja') ||
        cleanCmd.contains('ઉપર સ્ક્રોલ') ||
        cleanCmd.contains('ऊपर स्क्रॉल');
    final wantsOpenVideo = cleanCmd == 'open video' ||
        cleanCmd == 'start video' ||
        cleanCmd == 'play first video' ||
        cleanCmd.contains('first video') ||
        cleanCmd.contains('video khol') ||
        cleanCmd.contains('video chalu') ||
        cleanCmd.contains('વીડિયો ખોલ') ||
        cleanCmd.contains('વીડિયો ચાલુ');
    final wantsPlayPause = cleanCmd == 'pause' ||
        cleanCmd == 'pause video' ||
        cleanCmd == 'resume video' ||
        cleanCmd == 'play video' ||
        cleanCmd.contains('video rok') ||
        cleanCmd.contains('video bandh') ||
        cleanCmd.contains('વીડિયો રોક') ||
        cleanCmd.contains('वीडियो रोक');
    final wantsGoBack = cleanCmd == 'go back' ||
        cleanCmd == 'back' ||
        cleanCmd == 'navigate back' ||
        cleanCmd == 'back button' ||
        cleanCmd == 'pacha' ||
        cleanCmd == 'pachu' ||
        cleanCmd == 'pachhu' ||
        cleanCmd == 'બેક' ||
        cleanCmd == 'પાછા' ||
        cleanCmd == 'પાછું' ||
        cleanCmd == 'बैक' ||
        cleanCmd == 'पीछे' ||
        cleanCmd == 'वापस' ||
        cleanCmd.contains('go back') ||
        cleanCmd.contains('back ja') ||
        cleanCmd.contains('back karo') ||
        cleanCmd.contains('back kar') ||
        cleanCmd.contains('pacha ja') ||
        cleanCmd.contains('pachu ja') ||
        cleanCmd.contains('pachhu ja') ||
        cleanCmd.contains('pacha aav') ||
        cleanCmd.contains('pachhu aav') ||
        cleanCmd.contains('pachal ja') ||
        cleanCmd.contains('પાછા જા') ||
        cleanCmd.contains('પાછું જા') ||
        cleanCmd.contains('પાછા આવ') ||
        cleanCmd.contains('પાછળ જા') ||
        cleanCmd.contains('બેક જા') ||
        cleanCmd.contains('બેક કર') ||
        cleanCmd.contains('પીછે જાઓ') ||
        cleanCmd.contains('पीछे जाओ') ||
        cleanCmd.contains('वापस जाओ') ||
        cleanCmd.contains('बैक करो');
    final wantsGoHome = cleanCmd == 'home' ||
        cleanCmd == 'go home' ||
        cleanCmd == 'home screen' ||
        cleanCmd == 'હોમ' ||
        cleanCmd == 'होम' ||
        cleanCmd.contains('home par ja') ||
        cleanCmd.contains('home screen') ||
        cleanCmd.contains('હોમ પર જા') ||
        cleanCmd.contains('હોમ સ્ક્રીન') ||
        cleanCmd.contains('होम स्क्रीन') ||
        cleanCmd.contains('होम पर जाओ');

    AiBrainReply screenActionReply({
      required bool ok,
      required String okGu,
      required String okHi,
      required String okEn,
    }) {
      if (ok) {
        return AiBrainReply(
          text: _localized(lang, gu: okGu, hi: okHi, en: okEn),
          source: 'local',
          emotion: CompanionEmotion.working,
        );
      }
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'આ ક્રિયા માટે Settings માં Spedo Accessibility Service ચાલુ કરો.',
          hi: 'इस काम के लिए Settings में Spedo Accessibility Service चालू करें।',
          en: 'Please enable Spedo Accessibility Service in Settings for this action.',
        ),
        source: 'local',
        emotion: CompanionEmotion.thinking,
      );
    }

    if (wantsNextShort) {
      final ok = await nativeBridge.performScreenAction('next_short');
      return screenActionReply(
        ok: ok,
        okGu: 'આગળનો વીડિયો સ્ક્રોલ કર્યો.',
        okHi: 'अगला वीडियो स्क्रॉल किया।',
        okEn: 'Swiped to next video.',
      );
    }
    if (wantsPrevShort) {
      final ok = await nativeBridge.performScreenAction('prev_short');
      return screenActionReply(
        ok: ok,
        okGu: 'પાછળનો વીડિયો ખોલ્યો.',
        okHi: 'पिछला वीडियो खोला।',
        okEn: 'Swiped to previous video.',
      );
    }
    if (wantsScrollDown) {
      final ok = await nativeBridge.performScreenAction('scroll_down');
      return screenActionReply(
        ok: ok,
        okGu: 'નીચે સ્ક્રોલ કર્યું.',
        okHi: 'नीचे स्क्रॉल किया।',
        okEn: 'Scrolled down.',
      );
    }
    if (wantsScrollUp) {
      final ok = await nativeBridge.performScreenAction('scroll_up');
      return screenActionReply(
        ok: ok,
        okGu: 'ઉપર સ્ક્રોલ કર્યું.',
        okHi: 'ऊपर स्क्रॉल किया।',
        okEn: 'Scrolled up.',
      );
    }
    if (wantsShorts) {
      final ok = await nativeBridge.performScreenAction('open_shorts');
      return ok
          ? AiBrainReply(
              text: _localized(
                lang,
                gu: 'Shorts ખોલી રહ્યો છું!',
                hi: 'Shorts खोल रहा हूँ!',
                en: 'Opening Shorts!',
              ),
              source: 'local',
              emotion: CompanionEmotion.celebrating,
            )
          : screenActionReply(ok: false, okGu: '', okHi: '', okEn: '');
    }
    if (wantsOpenVideo) {
      final ok = await nativeBridge.performScreenAction('open_video');
      return ok
          ? AiBrainReply(
              text: _localized(
                lang,
                gu: 'વીડિયો ચાલુ કરી રહ્યો છું!',
                hi: 'वीडियो चालू कर रहा हूँ!',
                en: 'Opening the video!',
              ),
              source: 'local',
              emotion: CompanionEmotion.celebrating,
            )
          : screenActionReply(ok: false, okGu: '', okHi: '', okEn: '');
    }
    if (wantsPlayPause) {
      final ok = await nativeBridge.performScreenAction('play_pause');
      return screenActionReply(
        ok: ok,
        okGu: 'વીડિયો Play/Pause કર્યો.',
        okHi: 'वीडियो Play/Pause किया।',
        okEn: 'Toggled video playback.',
      );
    }
    if (wantsGoBack) {
      final ok = await nativeBridge.performScreenAction('go_back');
      return screenActionReply(
        ok: ok,
        okGu: 'પાછા ગયા.',
        okHi: 'पीछे गए।',
        okEn: 'Went back.',
      );
    }
    if (wantsGoHome) {
      final ok = await nativeBridge.performScreenAction('go_home');
      return screenActionReply(
        ok: ok,
        okGu: 'હોમ સ્ક્રીન પર આવી ગયા.',
        okHi: 'होम स्क्रीन पर आ गए।',
        okEn: 'Returned to home screen.',
      );
    }

    if (lower.startsWith('open ') ||
        lower.endsWith(' kholo') ||
        lower.endsWith(' chalu kar') ||
        lower.endsWith(' ખોલો') ||
        lower.endsWith(' ચાલુ કર')) {
      final appName = lower
          .replaceFirst('open ', '')
          .replaceAll(' kholo', '')
          .replaceAll(' chalu kar', '')
          .replaceAll(' ખોલો', '')
          .replaceAll(' ચાલુ કર', '')
          .trim();
      Future.delayed(const Duration(milliseconds: 450), () {
        nativeBridge.openAppByName(appName);
      });
      return AiBrainReply(
        text: _localized(
          lang,
          gu: '$appName ખોલી રહ્યો છું.',
          hi: '$appName खोल रहा हूँ।',
          en: 'Opening $appName.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    // Call by Phone Number OR Contact Name ("call papa", "પપ્પાને કોલ કર", "call 9876543210")
    String? callTarget;
    if (lower.startsWith('call ')) {
      callTarget = raw.substring(5).trim();
    } else if (lower.contains('ને કોલ') ||
        lower.contains('ને ફોન') ||
        lower.contains('ne call') ||
        lower.contains('को कॉल')) {
      callTarget = raw
          .replaceAll(
            RegExp(
              r'(ને કોલ કરજે|ને કોલ કરો|ને કોલ કર|ને કોલ|ને ફોન કરજે|ને ફોન કર|ને ફોન|ne call karje|ne call kar|ne call|को कॉल करो|को कॉल कर|को कॉल)',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
    }

    if (callTarget != null && callTarget.isNotEmpty) {
      final isPhoneNumber = RegExp(r'^[\d+\-\s()]{5,}$').hasMatch(callTarget);
      if (isPhoneNumber) {
        final targetNum = callTarget;
        Future.delayed(const Duration(milliseconds: 450), () {
          nativeBridge.makePhoneCall(targetNum);
        });
        return AiBrainReply(
          text: _localized(
            lang,
            gu: '$callTarget પર ડાયલર ખોલી રહ્યો છું.',
            hi: '$callTarget पर डायलर खोल रहा हूँ।',
            en: 'Opening dialer for $callTarget.',
          ),
          source: 'local',
          emotion: CompanionEmotion.working,
        );
      } else {
        final matched = await nativeBridge.callContactByName(callTarget);
        if (matched == 'PERMISSION_REQUIRED') {
          return AiBrainReply(
            text: _localized(
              lang,
              gu: 'કોન્ટેક્ટ નામથી કોલ કરવા Contacts પરમિશન Allow કરો અને ફરી બોલો.',
              hi: 'कॉन्टैक्ट नाम से कॉल करने के लिए Contacts अनुमति Allow करें और फिर बोलें।',
              en: 'Please allow Contacts permission and try calling "$callTarget" again.',
            ),
            source: 'local',
            emotion: CompanionEmotion.thinking,
          );
        }
        return AiBrainReply(
          text: matched.isNotEmpty
              ? _localized(
                  lang,
                  gu: '$matched ને કોલ કરવા ડાયલર ખોલી દીધું છે.',
                  hi: '$matched को कॉल करने के लिए डायलर खोल दिया गया है।',
                  en: 'Opening dialer for $matched.',
                )
              : _localized(
                  lang,
                  gu: 'તમારા કોન્ટેક્ટ્સમાં "$callTarget" નામ મળ્યું નહીં.',
                  hi: 'आपके कॉन्टैक्ट्स में "$callTarget" नाम नहीं मिला।',
                  en: 'Could not find "$callTarget" in your contacts.',
                ),
          source: 'local',
          emotion: matched.isNotEmpty
              ? CompanionEmotion.working
              : CompanionEmotion.thinking,
        );
      }
    }

    // Direct Phone Call Answer / End commands
    if (cleanCmd == 'answer call' ||
        cleanCmd == 'pick up call' ||
        cleanCmd == 'receive call' ||
        cleanCmd.contains('call upad') ||
        cleanCmd.contains('phone upad') ||
        cleanCmd.contains('કોલ ઉપાડ') ||
        cleanCmd.contains('ફોન ઉપાડ') ||
        cleanCmd.contains('कॉल उठा') ||
        cleanCmd.contains('फोन उठा')) {
      final ok = await nativeBridge.answerPhoneCall();
      return AiBrainReply(
        text: ok
            ? _localized(
                lang,
                gu: 'કોલ ઉપાડી લીધો!',
                hi: 'कॉल उठा लिया!',
                en: 'Answered the call!',
              )
            : _localized(
                lang,
                gu: 'કોલ ઉપાડવા માટે Settings માં Phone Calls પરમિશન ચાલુ કરો.',
                hi: 'कॉल उठाने के लिए Settings में Phone Calls अनुमति चालू करें।',
                en: 'Please grant Phone Calls permission in Settings to answer calls.',
              ),
        source: 'local',
        emotion: ok ? CompanionEmotion.happy : CompanionEmotion.thinking,
      );
    }
    if (cleanCmd == 'end call' ||
        cleanCmd == 'cut call' ||
        cleanCmd == 'hang up' ||
        cleanCmd.contains('call kap') ||
        cleanCmd.contains('phone muk') ||
        cleanCmd.contains('કોલ કાપ') ||
        cleanCmd.contains('ફોન મૂક') ||
        cleanCmd.contains('कॉल काट') ||
        cleanCmd.contains('फोन काट')) {
      final ok = await nativeBridge.endPhoneCall();
      return AiBrainReply(
        text: ok
            ? _localized(
                lang,
                gu: 'કોલ કાપી દીધો.',
                hi: 'कॉल काट दिया।',
                en: 'Ended the call.',
              )
            : _localized(
                lang,
                gu: 'કોલ કાપવા માટે Settings માં Phone Calls પરમિશન ચાલુ કરો.',
                hi: 'कॉल काटने के लिए Settings में Phone Calls अनुमति चालू करें।',
                en: 'Please grant Phone Calls permission in Settings to end calls.',
              ),
        source: 'local',
        emotion: ok ? CompanionEmotion.working : CompanionEmotion.thinking,
      );
    }

    if (lower.startsWith('whatsapp ')) {
      final parts = raw.substring(9).trim().split(' ');
      if (parts.length >= 2) {
        final phone = parts.first;
        final msg = parts.sublist(1).join(' ');
        JarvisSafetyGuard.instance.setPending(
          kind: 'whatsapp_send',
          summary: msg,
          execute: () => nativeBridge.sendWhatsAppMessage(
            phone,
            msg,
            autoSend: true,
          ),
        );
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'સુરક્ષા માટે પૂછું છું: $phone ને WhatsApp પર "$msg" મોકલું? ("હા" અથવા "ના" બોલો)',
            hi: 'सुरक्षा के लिए पूछ रहा हूँ: $phone को WhatsApp पर "$msg" भेजूं? ("हाँ" या "नहीं" बोलें)',
            en: 'Safety check: Send "$msg" on WhatsApp to $phone? Say "yes" or "no".',
          ),
          source: 'local_safety',
          emotion: CompanionEmotion.thinking,
        );
      }
    }

    // Jarvis Notification Reader & Safe Voice Reply
    final wantsReadNotifs = cleanCmd == 'read notifications' ||
        cleanCmd == 'read messages' ||
        cleanCmd == 'check notifications' ||
        cleanCmd == 'notifications' ||
        cleanCmd.contains('notification vanch') ||
        cleanCmd.contains('message vanch') ||
        cleanCmd.contains('નોટિફિકેશન વાંચ') ||
        cleanCmd.contains('મેસેજ વાંચ') ||
        cleanCmd.contains('नोटिफिकेशन पढ़ो') ||
        cleanCmd.contains('मैसेज पढ़ो');
    if (wantsReadNotifs) {
      final enabled = await nativeBridge.isNotificationAccessEnabled();
      if (!enabled) {
        await nativeBridge.openNotificationAccessSettings();
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'મેસેજ વાંચવા માટે Settings માં "Spedo AI Notification Reader" ચાલુ કરો.',
            hi: 'मैसेज पढ़ने के लिए Settings में "Spedo AI Notification Reader" चालू करें।',
            en: 'Please enable "Spedo AI Notification Reader" in Settings to read notifications.',
          ),
          source: 'local',
          emotion: CompanionEmotion.thinking,
        );
      }
      final list = await nativeBridge.getRecentNotifications(limit: 4);
      if (list.isEmpty) {
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'અત્યારે કોઈ નવું નોટિફિકેશન નથી.',
            hi: 'अभी कोई नया नोटिफिकेशन नहीं है।',
            en: 'You have no recent notifications right now.',
          ),
          source: 'local',
          emotion: CompanionEmotion.happy,
        );
      }
      final summary = list.map((n) {
        final app = (n['appName'] ?? '').toString();
        final title = (n['title'] ?? '').toString();
        final text = (n['text'] ?? '').toString();
        return '$app — $title: $text';
      }).join('. ');
      return AiBrainReply(
        text: summary,
        source: 'local_notifications',
        emotion: CompanionEmotion.speaking,
      );
    }

    final replyMatch = RegExp(
      r'^(?:reply|jawab\s+aap|જવાબ\s+આપ|रिप्लाई)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (replyMatch != null) {
      final replyBody = (replyMatch.group(1) ?? '').trim();
      if (replyBody.isNotEmpty) {
        final enabled = await nativeBridge.isNotificationAccessEnabled();
        if (!enabled) {
          await nativeBridge.openNotificationAccessSettings();
          return AiBrainReply(
            text: _localized(
              lang,
              gu: 'રિપ્લાય મોકલવા માટે પહેલા Settings માં Spedo AI Notification Reader ચાલુ કરો.',
              hi: 'रिप्लाई भेजने के लिए पहले Settings में Spedo AI Notification Reader चालू करें।',
              en: 'Enable Spedo AI Notification Reader in Settings first to reply.',
            ),
            source: 'local',
            emotion: CompanionEmotion.thinking,
          );
        }
        final list = await nativeBridge.getRecentNotifications(limit: 10);
        Map<String, dynamic>? target;
        for (final item in list) {
          if (item['canReply'] == true) {
            target = item;
            break;
          }
        }
        if (target == null) {
          return AiBrainReply(
            text: _localized(
              lang,
              gu: 'રિપ્લાય કરી શકાય તેવો કોઈ તાજો મેસેજ મળ્યો નહીં.',
              hi: 'रिप्लाई करने लायक कोई हालिया मैसेज नहीं मिला।',
              en: 'No recent notification supports direct reply.',
            ),
            source: 'local',
            emotion: CompanionEmotion.thinking,
          );
        }
        final nid = (target['id'] ?? '').toString();
        final sender =
            (target['title'] ?? target['appName'] ?? 'contact').toString();
        JarvisSafetyGuard.instance.setPending(
          kind: 'notification_reply',
          summary: replyBody,
          execute: () => nativeBridge.replyToNotification(nid, replyBody),
        );
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'સુરક્ષા માટે પૂછું છું: $sender ને "$replyBody" રિપ્લાય મોકલું? ("હા" અથવા "ના" બોલો)',
            hi: 'सुरक्षा के लिए पूछ रहा हूँ: $sender को "$replyBody" रिप्लाई भेजूं? ("हाँ" या "नहीं" बोलें)',
            en: 'Safety check: Reply "$replyBody" to $sender? Say "yes" or "no".',
          ),
          source: 'local_safety',
          emotion: CompanionEmotion.thinking,
        );
      }
    }

    // Jarvis System Quick Actions & Settings Panels
    if (cleanCmd.contains('screenshot') ||
        cleanCmd.contains('સ્ક્રીનશોટ') ||
        cleanCmd.contains('स्क्रीनशॉट')) {
      final ok = await nativeBridge.performScreenAction('take_screenshot');
      return screenActionReply(
        ok: ok,
        okGu: 'સ્ક્રીનશોટ લઈ લીધો!',
        okHi: 'स्क्रीनशॉट ले लिया!',
        okEn: 'Screenshot captured!',
      );
    }
    if (cleanCmd == 'lock screen' ||
        cleanCmd == 'lock phone' ||
        cleanCmd.contains('screen lock kar') ||
        cleanCmd.contains('phone lock kar') ||
        cleanCmd.contains('સ્ક્રીન લોક') ||
        cleanCmd.contains('ફોન લોક') ||
        cleanCmd.contains('स्क्रीन लॉक')) {
      final ok = await nativeBridge.performScreenAction('lock_screen');
      return screenActionReply(
        ok: ok,
        okGu: 'સ્ક્રીન લોક કરી દીધી.',
        okHi: 'स्क्रीन लॉक कर दी।',
        okEn: 'Screen locked.',
      );
    }
    if (cleanCmd.contains('open notifications') ||
        cleanCmd.contains('notification panel') ||
        cleanCmd.contains('નોટિફિકેશન પેનલ')) {
      final ok = await nativeBridge.performScreenAction('open_notifications');
      return screenActionReply(
        ok: ok,
        okGu: 'નોટિફિકેશન પેનલ ખોલી.',
        okHi: 'नोटिफिकेशन पैनल खोला।',
        okEn: 'Opened notifications panel.',
      );
    }
    if (cleanCmd.contains('quick settings') ||
        cleanCmd.contains('control panel') ||
        cleanCmd.contains('કન્ટ્રોલ પેનલ')) {
      final ok = await nativeBridge.performScreenAction('open_quick_settings');
      return screenActionReply(
        ok: ok,
        okGu: 'ક્વિક સેટિંગ્સ ખોલ્યા.',
        okHi: 'क्विक सेटिंग्स खोलीं।',
        okEn: 'Opened quick settings.',
      );
    }
    if (cleanCmd.contains('recent apps') ||
        cleanCmd.contains('recents') ||
        cleanCmd.contains('રીસન્ટ એપ્સ')) {
      final ok = await nativeBridge.performScreenAction('open_recents');
      return screenActionReply(
        ok: ok,
        okGu: 'રીસન્ટ એપ્સ ખોલ્યા.',
        okHi: 'रीसेंट ऐप्स खोले।',
        okEn: 'Opened recent apps.',
      );
    }
    if (cleanCmd.contains('wifi') ||
        cleanCmd.contains('wi-fi') ||
        cleanCmd.contains('વાઇફાઇ')) {
      await nativeBridge.openSystemPanel('wifi');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'Wi-Fi સેટિંગ્સ ખોલી દીધા.',
          hi: 'Wi-Fi सेटिंग्स खोल दीं।',
          en: 'Opened Wi-Fi settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }
    if (cleanCmd.contains('hotspot') || cleanCmd.contains('હોટસ્પોટ')) {
      await nativeBridge.openSystemPanel('hotspot');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'Hotspot સેટિંગ્સ ખોલી દીધા.',
          hi: 'Hotspot सेटिंग्स खोल दीं।',
          en: 'Opened Hotspot settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }
    if (cleanCmd.contains('dnd') ||
        cleanCmd.contains('do not disturb') ||
        cleanCmd.contains('ડૂ નોટ ડિસ્ટર્બ')) {
      await nativeBridge.openSystemPanel('dnd');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'Do Not Disturb સેટિંગ્સ ખોલી દીધા.',
          hi: 'Do Not Disturb सेटिंग्स खोल दीं।',
          en: 'Opened Do Not Disturb settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }
    if (cleanCmd.contains('display setting') ||
        cleanCmd.contains('ડિસ્પ્લે સેટિંગ')) {
      await nativeBridge.openSystemPanel('display');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'Display સેટિંગ્સ ખોલી દીધા.',
          hi: 'Display सेटिंग्स खोल दीं।',
          en: 'Opened Display settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }
    if (cleanCmd.contains('location setting') ||
        cleanCmd.contains('gps setting') ||
        cleanCmd.contains('લોકેશન સેટિંગ')) {
      await nativeBridge.openSystemPanel('location');
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'Location સેટિંગ્સ ખોલી દીધા.',
          hi: 'Location सेटिंग्स खोल दीं।',
          en: 'Opened Location settings.',
        ),
        source: 'local',
        emotion: CompanionEmotion.working,
      );
    }

    // Jarvis Screen Agent direct voice commands
    if (cleanCmd == 'read screen' ||
        cleanCmd == 'what is on screen' ||
        cleanCmd.contains('screen vanch') ||
        cleanCmd.contains('સ્ક્રીન વાંચ') ||
        cleanCmd.contains('स्क्रीन पढ़ो')) {
      final tree = await nativeBridge.getScreenTree();
      if (tree['blocked'] == true) {
        return AiBrainReply(
          text: _localized(
            lang,
            gu: 'આ બેંકિંગ/સિક્યુર એપ છે, તેથી સુરક્ષા માટે હું તેની સ્ક્રીન નથી વાંચતો.',
            hi: 'यह बैंकिंग/सुरक्षित ऐप है, इसलिए सुरक्षा के लिए मैं इसकी स्क्रीन नहीं पढ़ता।',
            en: 'This is a sensitive banking or secure app, so I will not read its screen.',
          ),
          source: 'local_safety',
          emotion: CompanionEmotion.thinking,
        );
      }
      final rawEls = (tree['elements'] as List<dynamic>?) ?? const [];
      if (tree['ok'] != true || rawEls.isEmpty) {
        return screenActionReply(ok: false, okGu: '', okHi: '', okEn: '');
      }
      final labels = rawEls
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => (e['text'] ?? e['desc'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .take(8)
          .toList();
      return AiBrainReply(
        text: _localized(
          lang,
          gu: 'સ્ક્રીન પર દેખાય છે: ${labels.join(", ")}',
          hi: 'स्क्रीन पर दिख रहा है: ${labels.join(", ")}',
          en: 'On screen I see: ${labels.join(", ")}',
        ),
        source: 'local_screen_agent',
        emotion: CompanionEmotion.speaking,
      );
    }

    final clickMatch = RegExp(
      r'^(?:click|tap|press|ક્લિક\s+કર|ટેપ\s+કર|क्लिक\s+करो|क्लिक)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (clickMatch != null) {
      final target = (clickMatch.group(1) ?? '').trim();
      if (target.isNotEmpty) {
        final ok = await nativeBridge.clickScreenText(target);
        return screenActionReply(
          ok: ok,
          okGu: '"$target" પર ક્લિક કર્યું.',
          okHi: '"$target" पर क्लिक किया।',
          okEn: 'Tapped "$target".',
        );
      }
    }

    final typeMatch = RegExp(
      r'^(?:type|write|ટાઇપ\s+કર|લખ|टाइप\s+करो|टाइप)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw.trim());
    if (typeMatch != null) {
      final textToType = (typeMatch.group(1) ?? '').trim();
      if (textToType.isNotEmpty) {
        final ok = await nativeBridge.typeScreenText(textToType);
        return screenActionReply(
          ok: ok,
          okGu: '"$textToType" ટાઇપ કર્યું.',
          okHi: '"$textToType" टाइप किया।',
          okEn: 'Typed "$textToType".',
        );
      }
    }

    return null;
  }

  CompanionEmotion _inferEmotionFromReply(String query, String reply) {
    final combined = '${query.toLowerCase()} ${reply.toLowerCase()}';
    if (combined.contains('congrat') ||
        combined.contains('awesome') ||
        combined.contains('અભિનંદન') ||
        combined.contains('વાહ')) {
      return CompanionEmotion.celebrating;
    }
    if (combined.contains('search') ||
        combined.contains('news') ||
        combined.contains('માહિતી')) {
      return CompanionEmotion.advanceSearch;
    }
    if (combined.contains('happy') || combined.contains('hello')) {
      return CompanionEmotion.happy;
    }
    return CompanionEmotion.speaking;
  }

  String _localized(
    String lang, {
    required String gu,
    required String hi,
    required String en,
  }) {
    if (lang == 'gu') return gu;
    if (lang == 'hi') return hi;
    return en;
  }

  Future<
      ({
        String ephemeralToken,
        String model,
        int keyIndex,
        int totalGeminiKeys
      })?> fetchSupabaseLiveToken({
    String? authToken,
    List<int> excludeKeyIndices = const [],
  }) async {
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();
    if (baseUrl.isEmpty || anonKey.isEmpty || jwt.isEmpty) return null;
    final uri = Uri.parse('$baseUrl/functions/v1/spedo-ai-brain');
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'apikey': anonKey,
                'Authorization': 'Bearer $jwt',
              },
              body: jsonEncode({
                'mode': 'live_token',
                if (excludeKeyIndices.isNotEmpty)
                  'excludeKeyIndices': excludeKeyIndices,
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          final data =
              jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
          if (data is Map) {
            final token = (data['ephemeralToken'] ?? '').toString().trim();
            final model = (data['model'] ?? '').toString().trim();
            final keyIdx = (data['keyIndex'] as num?)?.toInt() ?? 0;
            final totalKeys = (data['totalGeminiKeys'] as num?)?.toInt() ?? 1;
            if (token.isNotEmpty) {
              return (
                ephemeralToken: token,
                model: model,
                keyIndex: keyIdx,
                totalGeminiKeys: totalKeys,
              );
            }
          }
        }
      } catch (_) {
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
      }
    }
    return null;
  }

  Future<AiBrainReply?> _trySupabaseCloudBrain({
    required String query,
    required String languageCode,
    required String companionId,
    required String userName,
    String? authToken,
    bool preferFastKnowledge = false,
    String bondContext = '',
    String masterSystemPrompt = '',
    List<AiFileAttachment> attachments = const [],
  }) async {
    final baseUrl = AppConfig.supabaseUrl.trim();
    final anonKey = AppConfig.supabaseAnonKey.trim();
    final jwt = (authToken ?? '').trim();
    if (baseUrl.isEmpty || anonKey.isEmpty || jwt.isEmpty) return null;

    try {
      final prefs = await SharedPreferences.getInstance();
      final memList = prefs.getStringList(_memoryPrefsKey) ?? <String>[];
      final memContext = memList.take(8).join('; ');

      final uri = Uri.parse('$baseUrl/functions/v1/spedo-ai-brain');
      http.Response? res;
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          res = await http
              .post(
                uri,
                headers: {
                  'Content-Type': 'application/json',
                  'apikey': anonKey,
                  'Authorization': 'Bearer $jwt',
                },
                body: jsonEncode({
                  'query': query,
                  'language': languageCode,
                  'companionId': companionId,
                  'userName': userName,
                  'memoryContext': memContext,
                  if (bondContext.trim().isNotEmpty) 'bondContext': bondContext,
                  if (masterSystemPrompt.trim().isNotEmpty)
                    'masterSystemPrompt': masterSystemPrompt,
                  if (preferFastKnowledge) 'preferFastKnowledge': true,
                  if (attachments.isNotEmpty)
                    'attachments': attachments
                        .map(
                          (file) => {
                            'name': file.name,
                            'mimeType': file.mimeType,
                            if (file.isText)
                              'content': utf8.decode(
                                file.bytes,
                                allowMalformed: true,
                              )
                            else
                              'dataBase64': base64Encode(file.bytes),
                          },
                        )
                        .toList(),
                }),
              )
              .timeout(Duration(seconds: attachments.isEmpty ? 22 : 45));
          if (res.statusCode == 200) break;
        } catch (_) {
          res = null;
        }
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 600));
        }
      }

      if (res == null || res.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true))
          as Map<String, dynamic>;
      final replyText = (data['reply'] ?? '').toString().trim();
      final action = attachments.isNotEmpty
          ? 'none'
          : (data['action'] ?? 'none').toString().trim().toLowerCase();
      final target = (data['target'] ?? '').toString().trim();
      final emotionStr =
          (data['emotion'] ?? 'happy').toString().trim().toLowerCase();
      final provider = (data['provider'] ?? 'cloud_ai').toString();

      if (action == 'youtube_play') {
        Future.delayed(const Duration(milliseconds: 350), () {
          nativeBridge.openYouTubeSearch(target.isNotEmpty ? target : query);
        });
      } else if (action == 'open_app' && target.isNotEmpty) {
        Future.delayed(const Duration(milliseconds: 350), () {
          nativeBridge.openAppByName(target);
        });
      } else if (action == 'check_stats') {
        final stats = await nativeBridge.getMobileDoctorStats();
        final freeGb = stats['freeStorageGb'] ?? '0';
        final totalGb = stats['totalStorageGb'] ?? '0';
        final usedRam = stats['usedRamMb'] ?? 0;
        final totalRam = stats['totalRamMb'] ?? 0;
        final pct = stats['batteryPct'] ?? 0;
        final temp = stats['batteryTempC'] ?? 0;
        return AiBrainReply(
          text: _localized(
            languageCode,
            gu: 'તમારા ફોનમાં $freeGb GB સ્પેસ ખાલી છે (કુલ $totalGb GB), RAM $usedRam / $totalRam MB અને બેટરી $pct% ($temp°C) છે.',
            hi: 'आपके फोन में $freeGb GB स्पेस खाली है (कुल $totalGb GB), RAM $usedRam / $totalRam MB और बैटरी $pct% ($temp°C) है।',
            en: 'Free storage is $freeGb GB of $totalGb GB, RAM $usedRam / $totalRam MB, battery $pct% ($temp°C).',
          ),
          source: provider,
          emotion: CompanionEmotion.working,
        );
      } else if (action == 'call_contact' && target.isNotEmpty) {
        await nativeBridge.callContactByName(target);
      } else if (action == 'toggle_torch') {
        await nativeBridge.toggleTorch(target.toLowerCase() != 'off');
      } else if (action == 'volume') {
        await nativeBridge.adjustVolume(target.isNotEmpty ? target : 'up');
      } else if (action == 'brightness') {
        await nativeBridge
            .setBrightness(target.toLowerCase() == 'low' ? 0.25 : 1.0);
      } else if (action == 'go_back') {
        await nativeBridge.performScreenAction('go_back');
      } else if (action == 'go_home') {
        await nativeBridge.performScreenAction('go_home');
      }

      if (replyText.isEmpty) return null;

      CompanionEmotion emo = CompanionEmotion.happy;
      if (emotionStr == 'celebrating') {
        emo = CompanionEmotion.celebrating;
      } else if (emotionStr == 'working') {
        emo = CompanionEmotion.working;
      } else if (emotionStr == 'thinking') {
        emo = CompanionEmotion.thinking;
      } else if (emotionStr == 'normal') {
        emo = CompanionEmotion.normal;
      }

      return AiBrainReply(
        text: replyText,
        source: provider,
        emotion: emo,
      );
    } catch (_) {
      return null;
    }
  }
}
