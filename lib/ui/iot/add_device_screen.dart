import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';

class AddDeviceScreen extends StatefulWidget {
  const AddDeviceScreen({super.key});

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen> {
  final TextEditingController _deviceId = TextEditingController();
  final TextEditingController _pairingCode = TextEditingController();
  bool _pairing = false;

  @override
  void dispose() {
    _deviceId.dispose();
    _pairingCode.dispose();
    super.dispose();
  }

  Future<void> _pairDevice() async {
    if (_pairing) return;
    setState(() => _pairing = true);
    final provider = context.read<SpedoProvider>();
    final ok = await provider.addCloudDevice(
      _deviceId.text,
      _pairingCode.text,
    );
    if (!mounted) return;
    setState(() => _pairing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: ok ? const Color(0xFF065F46) : const Color(0xFF7F1D1D),
        content: Text(
          ok ? '4-channel Spedo switch paired to your account.' : provider.iotService.lastError,
        ),
      ),
    );
    if (ok) {
      _deviceId.clear();
      _pairingCode.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SpedoProvider>();
    final lang = provider.languageCode;

    return Scaffold(
      backgroundColor: const Color(0xFF04060F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF070C1A),
        title: Text(
          AppStrings.t(lang, 'iot_devices'),
          style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0C1830), Color(0xFF070D1D)],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PAIR SPEDO 4-CHANNEL SWITCH',
                  style: TextStyle(
                    color: Color(0xFF38BDF8),
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'NodeMCUના Serial Monitorમાં દેખાતો Device ID અને one-time pairing code અહીં નાખો. Pair થયા પછી code અમાન્ય થઈ જશે.',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 13),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _deviceId,
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Device ID',
                    hintText: 'SPEDO-XXXXXXXXXXXX',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pairingCode,
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'One-time pairing code',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _pairing ? null : _pairDevice,
                    icon: _pairing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.lock_open_rounded),
                    label: Text(_pairing ? 'Pairing...' : 'Pair to Spedo account'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'YOUR SPEDO SWITCHES (${provider.devices.length})',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.76),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 10),
          if (provider.devices.isEmpty)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF0B1326),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                'હજુ કોઈ device pair નથી. પહેલા NodeMCU firmware ચલાવો, પછી ઉપરનો Device ID અને code નાખો.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.66), fontSize: 13),
              ),
            )
          else
            ...provider.devices.map(
              (device) => Card(
                margin: const EdgeInsets.only(bottom: 9),
                child: SwitchListTile(
                  activeColor: const Color(0xFF38BDF8),
                  secondary: Icon(
                    device.isOnline ? Icons.power_rounded : Icons.cloud_off_rounded,
                    color: device.isOn ? const Color(0xFF38BDF8) : Colors.white38,
                  ),
                  title: Text(device.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    '${device.deviceId} • CH ${device.pin} • ${device.isOnline ? "Online" : "Waiting for device"}',
                  ),
                  value: device.isOn,
                  onChanged: (value) => provider.toggleDevicePower(device, value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
