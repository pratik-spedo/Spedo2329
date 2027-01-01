import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';
import 'package:spedo_ai/services/tv_remote_service.dart';
import 'package:spedo_ai/theme/pro_studio_theme.dart';
import 'package:spedo_ai/ui/onboarding/personal_bond_ambient_background.dart';

class TvRemoteScreen extends StatefulWidget {
  const TvRemoteScreen({super.key});

  @override
  State<TvRemoteScreen> createState() => _TvRemoteScreenState();
}

class _TvRemoteScreenState extends State<TvRemoteScreen> {
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _aiController = TextEditingController();
  bool _sending = false;

  TvRemoteService get _remote => context.read<SpedoProvider>().tvRemoteService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_remote.prepareRemote());
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _aiController.dispose();
    super.dispose();
  }

  Future<void> _send(String action, {int repeat = 1}) async {
    final success = await _remote.sendKey(action, repeat: repeat);
    if (!mounted || success) return;
    _showFeedback(_remote.lastActionFeedback);
  }

  Future<void> _sendText() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final success = await _remote.typeText(text, submitEnter: true);
    if (!mounted) return;
    setState(() => _sending = false);
    if (success) _textController.clear();
    _showFeedback(_remote.lastActionFeedback);
  }

  Future<void> _runAiCommand([String? voiceText]) async {
    final prompt = voiceText ?? _aiController.text.trim();
    if (prompt.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final result =
          await _remote.executeNaturalTvCommand(prompt, explicit: true);
      if (!mounted) return;
      if (result != null) {
        _aiController.clear();
        _showFeedback(result.reply);
      }
    } catch (error) {
      if (mounted) _showFeedback('TV command failed: $error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showFeedback(String message) {
    if (message.isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final remote = provider.tvRemoteService;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: ProStudioTheme.text,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/icon/app_icon.png', width: 28, height: 28),
            const SizedBox(width: 9),
            const Text('TV Remote'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh paired devices',
            onPressed: remote.refreshBondedDevices,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          const PersonalBondAmbientBackground(),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
              children: [
                _panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        _statusPill(remote),
                        const Spacer(),
                        if (remote.isConnected)
                          TextButton.icon(
                            onPressed: remote.disconnect,
                            icon: const Icon(Icons.link_off_rounded, size: 17),
                            label: const Text('Disconnect'),
                          ),
                      ]),
                      if (remote.connectedDeviceName.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(remote.connectedDeviceName,
                            style: const TextStyle(
                                color: ProStudioTheme.text,
                                fontWeight: FontWeight.w700)),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: remote.isSupported
                              ? remote.makeDiscoverable
                              : null,
                          icon: const Icon(Icons.bluetooth_searching_rounded),
                          label: const Text('Pair New TV / Jio Box'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'TV Settings → Remote & Bluetooth → Add Bluetooth Accessories → Select your phone',
                        style: ProStudioTheme.mono,
                      ),
                      if (!remote.isSupported) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Bluetooth HID remote needs Android 9 or newer and Bluetooth hardware.',
                          style: TextStyle(
                              color: ProStudioTheme.pink, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Expanded(
                          child: Text('PAIRED TVS & SET-TOP BOXES',
                              style: ProStudioTheme.mono),
                        ),
                        TextButton(
                          onPressed: remote.refreshBondedDevices,
                          child: const Text('Refresh'),
                        ),
                      ]),
                      if (remote.bondedDevices.isEmpty)
                        const Text(
                            'Pair a TV or box from its Bluetooth settings.',
                            style: TextStyle(
                                color: ProStudioTheme.muted, fontSize: 12))
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: remote.bondedDevices
                              .map((device) => ActionChip(
                                    avatar:
                                        const Icon(Icons.tv_rounded, size: 16),
                                    label: Text(device.name),
                                    onPressed: remote.isConnecting
                                        ? null
                                        : () => remote
                                            .connectDevice(device.address),
                                  ))
                              .toList(),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _panel(
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _remoteButton(
                              'Power',
                              Icons.power_settings_new_rounded,
                              () => _send('power'),
                              color: ProStudioTheme.pink),
                          _remoteButton('Search', Icons.search_rounded,
                              () => _send('search')),
                          _remoteButton(
                              'Menu', Icons.menu_rounded, () => _send('menu')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _remoteButton('↑', Icons.keyboard_arrow_up_rounded,
                          () => _send('up'),
                          wide: true),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _remoteButton('←', Icons.keyboard_arrow_left_rounded,
                              () => _send('left')),
                          const SizedBox(width: 10),
                          _remoteButton(
                              'OK', Icons.circle_outlined, () => _send('ok'),
                              wide: true, color: ProStudioTheme.cyan),
                          const SizedBox(width: 10),
                          _remoteButton('→', Icons.keyboard_arrow_right_rounded,
                              () => _send('right')),
                        ],
                      ),
                      _remoteButton('↓', Icons.keyboard_arrow_down_rounded,
                          () => _send('down'),
                          wide: true),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _remoteButton('Back', Icons.arrow_back_rounded,
                              () => _send('back')),
                          _remoteButton(
                              'Home', Icons.home_rounded, () => _send('home')),
                        ],
                      ),
                      const Divider(height: 24, color: ProStudioTheme.border),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _remoteButton('Vol −', Icons.volume_down_rounded,
                              () => _send('volume_down')),
                          _remoteButton('Mute', Icons.volume_mute_rounded,
                              () => _send('mute')),
                          _remoteButton('Vol +', Icons.volume_up_rounded,
                              () => _send('volume_up')),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _remoteButton(
                              'CH −',
                              Icons.keyboard_double_arrow_down_rounded,
                              () => _send('channel_down')),
                          _remoteButton('Rewind', Icons.fast_rewind_rounded,
                              () => _send('rewind')),
                          _remoteButton(
                              'Play / Pause',
                              Icons.play_arrow_rounded,
                              () => _send('play_pause'),
                              wide: true),
                          _remoteButton('Forward', Icons.fast_forward_rounded,
                              () => _send('fast_forward')),
                          _remoteButton(
                              'CH +',
                              Icons.keyboard_double_arrow_up_rounded,
                              () => _send('channel_up')),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('TYPE ON TV', style: ProStudioTheme.mono),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                          child: TextField(
                            controller: _textController,
                            enabled: remote.isConnected && !_sending,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendText(),
                            style: const TextStyle(color: ProStudioTheme.text),
                            decoration: const InputDecoration(
                              hintText: 'Search or enter text',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Send text and press Enter',
                          onPressed: remote.isConnected && !_sending
                              ? _sendText
                              : null,
                          icon: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.send_rounded),
                        ),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Voice TV Control',
                            style: TextStyle(
                                color: ProStudioTheme.text,
                                fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          remote.voiceControlEnabled
                              ? 'Spedo Chat and tapped voice commands can control this TV.'
                              : 'TV control from Spedo Chat is off.',
                          style: const TextStyle(color: ProStudioTheme.muted),
                        ),
                        value: remote.voiceControlEnabled,
                        activeColor: ProStudioTheme.cyan,
                        onChanged: remote.setVoiceControlEnabled,
                      ),
                      const SizedBox(height: 4),
                      Row(children: [
                        Expanded(
                          child: TextField(
                            controller: _aiController,
                            enabled: remote.isConnected && !_sending,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _runAiCommand(),
                            style: const TextStyle(color: ProStudioTheme.text),
                            decoration: const InputDecoration(
                              hintText: 'Ask Spedo to control the TV',
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Speak one command',
                          onPressed: remote.isConnected
                              ? () => provider.triggerSingleVoiceCommand()
                              : null,
                          icon: const Icon(Icons.mic_none_rounded,
                              color: ProStudioTheme.cyan),
                        ),
                        IconButton.filled(
                          tooltip: 'Send AI TV command',
                          onPressed: remote.isConnected && !_sending
                              ? _runAiCommand
                              : null,
                          icon: const Icon(Icons.auto_awesome_rounded),
                        ),
                      ]),
                      const SizedBox(height: 5),
                      const Text(
                        'The microphone starts only when you tap the mic button. Examples: “volume 5 vadhar”, “YouTube ma Arijit Singh search kar”.',
                        style: TextStyle(
                            color: ProStudioTheme.muted, fontSize: 11),
                      ),
                      if (remote.lastActionFeedback.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(remote.lastActionFeedback,
                            style: const TextStyle(
                                color: ProStudioTheme.cyan, fontSize: 12)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusPill(TvRemoteService remote) {
    final connected = remote.isConnected;
    final color = connected ? ProStudioTheme.green : ProStudioTheme.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: .45)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
            size: 15, color: color),
        const SizedBox(width: 6),
        Text(
          connected
              ? 'Connected: ${remote.connectedDeviceName}'
              : remote.isConnecting
                  ? 'Connecting…'
                  : 'Disconnected',
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ]),
    );
  }

  Widget _panel({required Widget child}) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xED17152A), Color(0xED0D1524)],
          ),
          borderRadius: BorderRadius.circular(16),
          border:
              Border.all(color: ProStudioTheme.violet.withValues(alpha: .42)),
          boxShadow: [
            BoxShadow(
              color: ProStudioTheme.violet.withValues(alpha: .08),
              blurRadius: 20,
            ),
          ],
        ),
        child: child,
      );

  Widget _remoteButton(
    String label,
    IconData icon,
    VoidCallback onPressed, {
    bool wide = false,
    Color color = ProStudioTheme.text,
  }) {
    final accent = color == ProStudioTheme.text ? _accentFor(label) : color;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          splashColor: accent.withValues(alpha: .24),
          child: Container(
            constraints:
                BoxConstraints(minWidth: wide ? 70 : 52, minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  accent.withValues(alpha: .32),
                  accent.withValues(alpha: .12),
                  ProStudioTheme.raised,
                ],
              ),
              border: Border.all(
                color: accent.withValues(alpha: .7),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: .19),
                  blurRadius: 12,
                  spreadRadius: .3,
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (label == 'OK')
                  Image.asset(
                    'assets/icon/app_icon.png',
                    width: 20,
                    height: 20,
                  )
                else
                  Icon(icon, size: 20, color: accent),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: accent,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _accentFor(String label) {
    if (label == 'Power' || label == 'Back' || label == 'Vol −') {
      return ProStudioTheme.pink;
    }
    if (label == 'Home' || label == 'CH +' || label == 'CH −') {
      return ProStudioTheme.green;
    }
    if (label == 'Search' || label == 'OK' || label == 'Vol +') {
      return ProStudioTheme.cyan;
    }
    if (label == 'Menu' || label == 'Mute' || label == 'Rewind') {
      return ProStudioTheme.violet;
    }
    return ProStudioTheme.cyan;
  }
}
