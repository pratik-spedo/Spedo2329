import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:spedo_ai/models/voice_pool_account.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';

class VoicePoolScreen extends StatefulWidget {
  const VoicePoolScreen({super.key});

  @override
  State<VoicePoolScreen> createState() => _VoicePoolScreenState();
}

class _VoicePoolScreenState extends State<VoicePoolScreen>
    with WidgetsBindingObserver {
  VoicePoolProvider? _pendingProvider;
  bool _clipboardBusy = false;
  VoicePoolProvider? _openingProvider;
  String _clipboardOffer = '';
  String _clipboardBeforeConnect = '';
  final Map<VoicePoolProvider, TextEditingController> _keyControllers = {
    VoicePoolProvider.gemini: TextEditingController(),
    VoicePoolProvider.groq: TextEditingController(),
    VoicePoolProvider.nvidia: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(context
            .read<SpedoProvider>()
            .voicePoolRouter
            .refreshAllOpenRouterQuotas());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _pendingProvider != null) {
      _checkClipboard();
    }
  }

  Future<void> _openProviderKeyPage(VoicePoolProvider provider) async {
    if (_openingProvider != null) return;
    setState(() => _openingProvider = provider);
    try {
      _clipboardBeforeConnect =
          (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      _clipboardOffer = '';
      final url = switch (provider) {
        VoicePoolProvider.gemini => Uri.https('aistudio.google.com', '/apikey'),
        VoicePoolProvider.groq => Uri.https('console.groq.com', '/keys'),
        VoicePoolProvider.nvidia =>
          Uri.https('build.nvidia.com', '/settings/api-keys'),
        VoicePoolProvider.openRouter =>
          Uri.https('openrouter.ai', '/settings/keys'),
      };
      final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!opened) {
        _showMessage('Could not open the official key page.');
        return;
      }
      if (!mounted) return;
      setState(() => _pendingProvider = provider);
      unawaited(_checkClipboard());
    } catch (error) {
      _showMessage('Could not open the official key page: $error');
    } finally {
      if (mounted) setState(() => _openingProvider = null);
    }
  }

  Future<void> _checkClipboard() async {
    if (_clipboardBusy || _pendingProvider == null) return;
    _clipboardBusy = true;
    try {
      final value = _normalizeKey(
          (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '');
      final provider = _pendingProvider;
      if (provider == null) return;
      final valid = _isValidKey(provider, value);
      final router = context.read<SpedoProvider>().voicePoolRouter;
      final exists = router.accounts.any(
          (account) => account.provider == provider && account.apiKey == value);
      if (!valid ||
          exists ||
          value == _clipboardBeforeConnect ||
          value == _clipboardOffer ||
          !mounted) {
        return;
      }
      _clipboardOffer = value;
      final spedo = context.read<SpedoProvider>();
      await spedo.addVoicePoolAccount(provider, value);
      final verification = await router.verifyApiKey(provider, value);
      final account = router.accounts.lastWhere(
          (item) => item.provider == provider && item.apiKey == value);
      if (mounted) {
        setState(() => _pendingProvider = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(verification == null
              ? '${_providerName(provider)} key saved and verified.'
              : '${_providerName(provider)} key saved. $verification'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => spedo.removeVoicePoolAccount(account.id),
          ),
        ));
      }
    } catch (_) {
      // Clipboard access can be denied by the platform; manual entry remains available.
    } finally {
      _clipboardBusy = false;
    }
  }

  Future<void> _pasteIntoField(VoicePoolProvider provider) async {
    try {
      final value =
          (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      if (value == null || value.isEmpty) {
        _showMessage('Clipboard is empty. Copy your API key first.');
        return;
      }
      _keyControllers[provider]?.text = value;
    } catch (_) {
      _showMessage('Could not read the clipboard.');
    }
  }

  Future<void> _saveProviderKey(VoicePoolProvider provider) async {
    final controller = _keyControllers[provider];
    final key = _normalizeKey(controller?.text ?? '');
    if (!_isValidKey(provider, key)) {
      _showMessage(
          'That ${_providerName(provider)} key format looks incorrect.');
      return;
    }
    final spedo = context.read<SpedoProvider>();
    final existing = spedo.voicePoolRouter.accounts.any(
      (account) => account.provider == provider && account.apiKey == key,
    );
    if (existing) {
      controller?.clear();
      _showMessage('${_providerName(provider)} key is already saved.');
      return;
    }
    try {
      await spedo.addVoicePoolAccount(provider, key);
      controller?.clear();
      final verification =
          await spedo.voicePoolRouter.verifyApiKey(provider, key);
      if (!mounted) return;
      _showMessage(verification == null
          ? '${_providerName(provider)} key saved securely and verified with the provider.'
          : '${_providerName(provider)} key saved securely. $verification');
    } catch (error) {
      _showMessage('Could not save this key: $error');
    }
  }

  String _normalizeKey(String value) => value
      .trim()
      .replaceFirst(RegExp(r'^(Bearer\s+)', caseSensitive: false), '');

  bool _isValidKey(VoicePoolProvider provider, String key) {
    // Provider key formats and lengths change; reject only empty, very short,
    // or whitespace-contaminated values here. The provider API is authoritative.
    return key.trim().length >= 12 && !RegExp(r'\s').hasMatch(key.trim());
  }

  String _providerName(VoicePoolProvider provider) => switch (provider) {
        VoicePoolProvider.gemini => 'Gemini',
        VoicePoolProvider.groq => 'Groq',
        VoicePoolProvider.nvidia => 'NVIDIA NIM',
        VoicePoolProvider.openRouter => 'OpenRouter',
      };

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final controller in _keyControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final router = provider.voicePoolRouter;
    final accounts = router.accounts;
    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF04060F),
        title: const Text('AI API Pool',
            style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
              tooltip: 'Refresh OpenRouter live quota',
              onPressed: () => router.refreshAllOpenRouterQuotas(),
              icon:
                  const Icon(Icons.refresh_rounded, color: Color(0xFF67E8F9))),
        ],
      ),
      body: Stack(
        children: [
          const Positioned(
              top: -110,
              right: -80,
              child: _GlowOrb(color: Color(0xFF7C3AED), size: 240)),
          const Positioned(
              top: 330,
              left: -125,
              child: _GlowOrb(color: Color(0xFF0EA5E9), size: 250)),
          RefreshIndicator(
            onRefresh: router.refreshAllOpenRouterQuotas,
            color: const Color(0xFF67E8F9),
            backgroundColor: const Color(0xFF10172D),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _OpenRouterHeroCard(
                  connected: accounts.any((account) =>
                      account.provider == VoicePoolProvider.openRouter),
                  onConnect: () async {
                    try {
                      await router.beginOpenRouterOAuth();
                    } catch (error) {
                      _showMessage(error.toString());
                    }
                  },
                ),
                const SizedBox(height: 12),
                _ProviderSetupCard(
                  title: 'Google Gemini',
                  count: accounts
                      .where((account) =>
                          account.provider == VoicePoolProvider.gemini)
                      .length,
                  accent: const Color(0xFF38BDF8),
                  icon: Icons.auto_awesome_rounded,
                  hintText: 'Paste Gemini key (AIza...)',
                  controller: _keyControllers[VoicePoolProvider.gemini]!,
                  onGetKey: () =>
                      _openProviderKeyPage(VoicePoolProvider.gemini),
                  loading: _openingProvider == VoicePoolProvider.gemini,
                  onPaste: () => _pasteIntoField(VoicePoolProvider.gemini),
                  onSave: () => _saveProviderKey(VoicePoolProvider.gemini),
                ),
                const SizedBox(height: 10),
                _ProviderSetupCard(
                  title: 'Groq (Fast AI)',
                  count: accounts
                      .where((account) =>
                          account.provider == VoicePoolProvider.groq)
                      .length,
                  accent: const Color(0xFFF472B6),
                  icon: Icons.bolt_rounded,
                  hintText: 'Paste Groq key (gsk_...)',
                  controller: _keyControllers[VoicePoolProvider.groq]!,
                  onGetKey: () => _openProviderKeyPage(VoicePoolProvider.groq),
                  loading: _openingProvider == VoicePoolProvider.groq,
                  onPaste: () => _pasteIntoField(VoicePoolProvider.groq),
                  onSave: () => _saveProviderKey(VoicePoolProvider.groq),
                ),
                const SizedBox(height: 10),
                _ProviderSetupCard(
                  title: 'NVIDIA NIM',
                  count: accounts
                      .where((account) =>
                          account.provider == VoicePoolProvider.nvidia)
                      .length,
                  accent: const Color(0xFF76B900),
                  icon: Icons.memory_rounded,
                  hintText: 'Paste NVIDIA key (nvapi-...)',
                  controller: _keyControllers[VoicePoolProvider.nvidia]!,
                  onGetKey: () =>
                      _openProviderKeyPage(VoicePoolProvider.nvidia),
                  loading: _openingProvider == VoicePoolProvider.nvidia,
                  onPaste: () => _pasteIntoField(VoicePoolProvider.nvidia),
                  onSave: () => _saveProviderKey(VoicePoolProvider.nvidia),
                ),
                const SizedBox(height: 16),
                _SummaryCard(
                    activeCount: router.activeCount,
                    engine: router.activeEngine,
                    total: accounts.length,
                    remainingMinutes: router.totalEstimatedRemainingMinutes,
                    remainingFraction: router.totalEstimatedCapacityMinutes <= 0
                        ? 0
                        : (router.totalEstimatedRemainingMinutes /
                                router.totalEstimatedCapacityMinutes)
                            .clamp(0.0, 1.0),
                    onRefresh: router.refreshAllOpenRouterQuotas),
                if (router.statusMessage.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _StatusBanner(message: router.statusMessage),
                ],
                const SizedBox(height: 10),
                const Text(
                  'Your APIs power Normal Chat and Live Voice. Groq and NVIDIA quota status updates from response headers.',
                  style: TextStyle(color: Color(0xFFB8C6DF), fontSize: 12),
                ),
                const SizedBox(height: 20),
                Row(children: [
                  const Text('CONNECTED ACCOUNTS',
                      style: TextStyle(
                          color: Color(0xFFB8C6DF),
                          fontSize: 11,
                          letterSpacing: 1.3,
                          fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text('${accounts.length}',
                      style: const TextStyle(
                          color: Color(0xFF67E8F9),
                          fontWeight: FontWeight.w800))
                ]),
                const SizedBox(height: 10),
                if (accounts.isEmpty)
                  const _EmptyAccounts()
                else
                  for (var index = 0; index < accounts.length; index++) ...[
                    _AccountCard(
                      account: accounts[index],
                      index: index,
                      count: accounts.length,
                      onEnabled: (value) => provider.setVoicePoolEnabled(
                          accounts[index].id, value),
                      onMove: (offset) => provider.moveVoicePoolAccount(
                          accounts[index].id, offset),
                      onDelete: () =>
                          provider.removeVoicePoolAccount(accounts[index].id),
                    ),
                    const SizedBox(height: 10),
                  ],
                const Text(
                    'Keys are stored in encrypted Android device storage. Local speech recognition is used before any provider request.',
                    style: TextStyle(
                        color: Color(0xFF8492AA), fontSize: 11, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OpenRouterHeroCard extends StatelessWidget {
  final bool connected;
  final VoidCallback onConnect;

  const _OpenRouterHeroCard({required this.connected, required this.onConnect});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(23),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF20163D), Color(0xFF111A35), Color(0xFF0B1326)],
          ),
          border: Border.all(color: const Color(0x88A78BFA)),
          boxShadow: const [
            BoxShadow(
                color: Color(0x227C3AED), blurRadius: 24, spreadRadius: 1),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
              child: Text(
                '1-Tap Free AI Login',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900),
              ),
            ),
            if (connected)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0x2234D399),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: const Color(0x8834D399)),
                ),
                child: const Text('Connected',
                    style: TextStyle(
                        color: Color(0xFF6EE7B7),
                        fontSize: 10,
                        fontWeight: FontWeight.w800)),
              ),
          ]),
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0x22A78BFA),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: const Color(0x66A78BFA)),
            ),
            child: const Text('Easiest • No API Key Needed',
                style: TextStyle(
                    color: Color(0xFFE9D5FF),
                    fontSize: 10,
                    fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 10),
          const Text(
            'Sign in with Google or email and tap Authorize — Spedo AI automatically unlocks 25+ free AI models.',
            style:
                TextStyle(color: Color(0xFFD4D8E8), fontSize: 12, height: 1.45),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onConnect,
              icon: const Icon(Icons.login_rounded),
              label: const Text('Connect with 1-Tap Login'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                textStyle: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ]),
      );
}

class _ProviderSetupCard extends StatelessWidget {
  final String title;
  final int count;
  final Color accent;
  final IconData icon;
  final String hintText;
  final TextEditingController controller;
  final VoidCallback onGetKey;
  final bool loading;
  final VoidCallback onPaste;
  final VoidCallback onSave;

  const _ProviderSetupCard({
    required this.title,
    required this.count,
    required this.accent,
    required this.icon,
    required this.hintText,
    required this.controller,
    required this.onGetKey,
    required this.loading,
    required this.onPaste,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: const Color(0xE8101427),
          borderRadius: BorderRadius.circular(19),
          border: Border.all(color: accent.withValues(alpha: .45)),
          boxShadow: [
            BoxShadow(color: accent.withValues(alpha: .06), blurRadius: 18),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: accent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w800)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: count > 0
                    ? const Color(0x2234D399)
                    : const Color(0x221E293B),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                    color: count > 0
                        ? const Color(0x6634D399)
                        : const Color(0x55475569)),
              ),
              child: Text(
                count == 0
                    ? 'Not connected'
                    : '$count ${count == 1 ? 'key' : 'keys'} connected',
                style: TextStyle(
                  color: count > 0
                      ? const Color(0xFF6EE7B7)
                      : const Color(0xFFB6C1D2),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: loading ? null : onGetKey,
            icon: loading
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: accent,
                    ),
                  )
                : Icon(Icons.open_in_new_rounded, size: 16, color: accent),
            label: Text(loading ? 'Opening…' : '1. Get Free API Key'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: accent.withValues(alpha: .5)),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 2, bottom: 8),
            child: Text(
              'Copy your key, then return to Spedo AI.',
              style: TextStyle(color: Color(0xFF9AA8BE), fontSize: 10),
            ),
          ),
          const Text('2. Paste your API key',
              style: TextStyle(
                  color: Color(0xFFD8E0ED),
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: TextField(
                controller: controller,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(color: Colors.white, fontSize: 12),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle:
                      const TextStyle(color: Color(0xFF8492AA), fontSize: 11),
                  filled: true,
                  fillColor: const Color(0xFF080D1B),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: const BorderSide(color: Color(0x55475569)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: const BorderSide(color: Color(0x55475569)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Paste key',
              onPressed: onPaste,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.content_paste_rounded,
                  color: Color(0xFFCBD5E1), size: 19),
            ),
            const SizedBox(width: 3),
            FilledButton(
              onPressed: onSave,
              style: FilledButton.styleFrom(
                backgroundColor: accent.withValues(alpha: .22),
                foregroundColor: Colors.white,
                side: BorderSide(color: accent.withValues(alpha: .55)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
                minimumSize: Size.zero,
                textStyle:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
              child: const Text('Save'),
            ),
          ]),
        ]),
      );
}

class _SummaryCard extends StatelessWidget {
  final int activeCount;
  final int total;
  final String engine;
  final int remainingMinutes;
  final double remainingFraction;
  final Future<void> Function() onRefresh;
  const _SummaryCard({
    required this.activeCount,
    required this.total,
    required this.engine,
    required this.remainingMinutes,
    required this.remainingFraction,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF142344),
                Color(0xFF211333),
                Color(0xFF10172D)
              ]),
          border: Border.all(color: const Color(0x6638BDF8)),
          boxShadow: [
            BoxShadow(
                color: const Color(0xFF7C3AED).withValues(alpha: .16),
                blurRadius: 26,
                spreadRadius: 1)
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.graphic_eq_rounded, color: Color(0xFF67E8F9)),
            SizedBox(width: 8),
            Text('VOICE ENGINE',
                style: TextStyle(
                    color: Color(0xFFB8C6DF),
                    fontSize: 10,
                    letterSpacing: 1.25,
                    fontWeight: FontWeight.w800))
          ]),
          const SizedBox(height: 9),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
                child: Text(engine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800))),
            Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                    color: const Color(0x2234D399),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: const Color(0x6634D399))),
                child: Text('$activeCount active',
                    style: const TextStyle(
                        color: Color(0xFF6EE7B7),
                        fontSize: 11,
                        fontWeight: FontWeight.w800)))
          ]),
          const SizedBox(height: 5),
          Text('$total connected account${total == 1 ? '' : 's'}',
              style: const TextStyle(color: Color(0xFFA8B5CB), fontSize: 12)),
          const SizedBox(height: 15),
          Row(children: [
            Expanded(
              child: Text(
                  '~${remainingMinutes ~/ 60}h ${remainingMinutes % 60}m remaining today',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800)),
            ),
            TextButton.icon(
              onPressed: () => onRefresh(),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF67E8F9)),
            ),
          ]),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(colors: [
                Color(0xFFF472B6),
                Color(0xFFA78BFA),
                Color(0xFF22D3EE)
              ]).createShader(bounds),
              child: LinearProgressIndicator(
                value: remainingFraction,
                minHeight: 7,
                backgroundColor: const Color(0xFF1C2540),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ),
        ]),
      );
}

class _AccountCard extends StatelessWidget {
  final VoicePoolAccount account;
  final int index;
  final int count;
  final ValueChanged<bool> onEnabled;
  final ValueChanged<int> onMove;
  final VoidCallback onDelete;
  const _AccountCard(
      {required this.account,
      required this.index,
      required this.count,
      required this.onEnabled,
      required this.onMove,
      required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final accent = switch (account.provider) {
      VoicePoolProvider.gemini => const Color(0xFF38BDF8),
      VoicePoolProvider.groq => const Color(0xFFF472B6),
      VoicePoolProvider.nvidia => const Color(0xFF76B900),
      VoicePoolProvider.openRouter => const Color(0xFFA78BFA),
    };
    final statusColor = account.isCoolingDown
        ? const Color(0xFFFBBF24)
        : account.lastError.isNotEmpty
            ? const Color(0xFFF87171)
            : account.enabled
                ? const Color(0xFF34D399)
                : const Color(0xFF9CA3AF);
    final status = account.isCoolingDown
        ? 'Cooldown · ${_remaining(account.cooldownUntil!)}'
        : account.lastError.isNotEmpty
            ? 'Quota Full / Error'
            : account.enabled
                ? 'Active'
                : 'Disabled';
    final limit = account.dailyRequestLimit ??
        (account.provider == VoicePoolProvider.groq ? 300 : 50);
    final capacity =
        account.provider == VoicePoolProvider.gemini ? 25.0 : limit.toDouble();
    final progress = account.enabled && capacity > 0
        ? (account.provider == VoicePoolProvider.gemini
                ? 1 - (account.usedTodaySeconds / 60) / capacity
                : (account.remainingRequests ??
                        (limit - account.usedTodayTurns)) /
                    capacity)
            .clamp(0.0, 1.0)
        : 0.0;
    final meterColor = account.isCoolingDown
        ? const Color(0xFFFBBF24)
        : progress <= 0
            ? const Color(0xFFF87171)
            : progress < .2
                ? const Color(0xFFFBBF24)
                : const Color(0xFF34D399);
    final meterLabel = account.provider == VoicePoolProvider.gemini
        ? '~${account.estimatedRemainingMinutes}m left · ${account.resetCountdownLabel}'
        : '~${account.estimatedRemainingMinutes}m left · ${account.remainingRequests ?? (limit - account.usedTodayTurns)}/${account.dailyRequestLimit ?? limit} turns';
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
              colors: [Color(0xE6121B31), Color(0xE8101427)]),
          border: Border.all(color: accent.withValues(alpha: .42)),
          boxShadow: [
            BoxShadow(color: accent.withValues(alpha: .07), blurRadius: 18)
          ]),
      child: Column(children: [
        Row(children: [
          Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: accent.withValues(alpha: .15),
                  border: Border.all(color: accent.withValues(alpha: .55))),
              child: Icon(_icon, color: accent, size: 20)),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(account.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13)),
                Text(
                    '${account.provider == VoicePoolProvider.nvidia ? 'NVIDIA NIM' : account.provider.name} · key ••••${account.apiKey.length >= 4 ? account.apiKey.substring(account.apiKey.length - 4) : '••••'}',
                    style: const TextStyle(
                        color: Color(0xFF9BAAC1), fontSize: 10)),
                const SizedBox(height: 5),
                _CapabilityBadge(
                  label: account.provider == VoicePoolProvider.gemini
                      ? 'Chat + Live Voice'
                      : 'Chat + Voice Backup',
                  accent: accent,
                )
              ])),
          Switch.adaptive(
              value: account.enabled, activeColor: accent, onChanged: onEnabled)
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(99),
                  border:
                      Border.all(color: statusColor.withValues(alpha: .42))),
              child: Text(status,
                  style: TextStyle(
                      color: statusColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w800))),
          const Spacer(),
          IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Move up',
              onPressed: index == 0 ? null : () => onMove(-1),
              icon: const Icon(Icons.keyboard_arrow_up_rounded,
                  color: Color(0xFFCBD5E1))),
          IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Move down',
              onPressed: index == count - 1 ? null : () => onMove(1),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: Color(0xFFCBD5E1))),
          IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Delete account',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded,
                  color: Color(0xFFF87171)))
        ]),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
              account.isCoolingDown ? account.resetCountdownLabel : meterLabel,
              style: TextStyle(
                  color: meterColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 4,
            backgroundColor: const Color(0xFF202942),
            valueColor: AlwaysStoppedAnimation<Color>(meterColor),
          ),
        ),
      ]),
    );
  }

  IconData get _icon => switch (account.provider) {
        VoicePoolProvider.gemini => Icons.auto_awesome_rounded,
        VoicePoolProvider.groq => Icons.bolt_rounded,
        VoicePoolProvider.nvidia => Icons.memory_rounded,
        VoicePoolProvider.openRouter => Icons.hub_rounded,
      };

  String _remaining(DateTime until) {
    final seconds = until.difference(DateTime.now()).inSeconds;
    final minutes = (seconds / 60).ceil();
    return minutes >= 60 ? '${minutes ~/ 60}h ${minutes % 60}m' : '${minutes}m';
  }
}

class _CapabilityBadge extends StatelessWidget {
  final String label;
  final Color accent;

  const _CapabilityBadge({required this.label, required this.accent});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: accent.withValues(alpha: .35)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: accent,
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}

class _StatusBanner extends StatelessWidget {
  final String message;
  const _StatusBanner({required this.message});
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
          color: const Color(0xFF13223A),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0x5538BDF8))),
      child: Text(message,
          style: const TextStyle(color: Color(0xFFDCEBFF), fontSize: 12)));
}

class _EmptyAccounts extends StatelessWidget {
  const _EmptyAccounts();
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(vertical: 25, horizontal: 18),
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: const Color(0xFF0A1122),
          border: Border.all(color: const Color(0x3322D3EE))),
      child: const Column(children: [
        Icon(Icons.hub_outlined, color: Color(0xFF67E8F9), size: 30),
        SizedBox(height: 8),
        Text('No connected accounts yet',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        SizedBox(height: 4),
        Text('Connect a provider to enable account rotation and fallback.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11))
      ]));
}

class _GlowOrb extends StatelessWidget {
  final Color color;
  final double size;
  const _GlowOrb({required this.color, required this.size});
  @override
  Widget build(BuildContext context) => IgnorePointer(
      child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            BoxShadow(
                color: color.withValues(alpha: .12),
                blurRadius: 90,
                spreadRadius: 25)
          ])));
}
