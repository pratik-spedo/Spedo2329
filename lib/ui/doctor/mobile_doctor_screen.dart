import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:spedo_ai/core/localization/app_strings.dart';
import 'package:spedo_ai/providers/spedo_provider.dart';

class MobileDoctorScreen extends StatefulWidget {
  const MobileDoctorScreen({super.key});

  @override
  State<MobileDoctorScreen> createState() => _MobileDoctorScreenState();
}

class _MobileDoctorScreenState extends State<MobileDoctorScreen> {
  Map<String, dynamic> _stats = {};
  bool _loading = true;
  String _cleanMsg = '';

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() => _loading = true);
    final data =
        await context.read<SpedoProvider>().nativeBridge.getMobileDoctorStats();
    if (mounted) {
      setState(() {
        _stats = data;
        _loading = false;
      });
    }
  }

  Future<void> _cleanCache() async {
    final kb = await context.read<SpedoProvider>().nativeBridge.cleanAppCache();
    await _loadStats();
    if (mounted) {
      setState(() => _cleanMsg = 'Cleaned $kb KB junk/cache safely.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<SpedoProvider>().languageCode;

    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.t(lang, 'mobile_doctor')),
        actions: [
          IconButton(
            onPressed: _loadStats,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _StatTile(
                  icon: Icons.memory_rounded,
                  title: 'RAM Usage',
                  value:
                      '${_stats['usedRamMb'] ?? 0} MB / ${_stats['totalRamMb'] ?? 0} MB',
                ),
                _StatTile(
                  icon: Icons.sd_storage_rounded,
                  title: 'Storage Free',
                  value:
                      '${_stats['freeStorageGb'] ?? '0'} GB / ${_stats['totalStorageGb'] ?? '0'} GB',
                ),
                _StatTile(
                  icon: Icons.battery_charging_full_rounded,
                  title: 'Battery & Temperature',
                  value:
                      '${_stats['batteryPct'] ?? 0}% • ${_stats['batteryTempC'] ?? 0}°C',
                ),
                _StatTile(
                  icon: Icons.developer_board_rounded,
                  title: 'Processor & Device',
                  value:
                      '${_stats['deviceModel'] ?? 'Android'} (${_stats['cpuCores'] ?? 0} Cores)',
                ),
                _StatTile(
                  icon: Icons.cleaning_services_rounded,
                  title: 'App Cache',
                  value: '${_stats['cacheKb'] ?? 0} KB',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _cleanCache,
                  icon: const Icon(Icons.delete_sweep_rounded),
                  label: Text(AppStrings.t(lang, 'clean_junk')),
                ),
                if (_cleanMsg.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    _cleanMsg,
                    style: const TextStyle(color: Color(0xFF4ADE80)),
                  ),
                ],
              ],
            ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _StatTile({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFF38BDF8)),
        title: Text(title),
        subtitle: Text(value),
      ),
    );
  }
}
