import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryManagerScreen extends StatefulWidget {
  const MemoryManagerScreen({super.key});

  @override
  State<MemoryManagerScreen> createState() => _MemoryManagerScreenState();
}

class _MemoryManagerScreenState extends State<MemoryManagerScreen> {
  static const String _memoryPrefsKey = 'spedo_personal_memories_v1';

  List<String> _memories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadMemories();
  }

  Future<void> _loadMemories() async {
    setState(() => _loading = true);
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_memoryPrefsKey) ?? <String>[];
    if (!mounted) return;
    setState(() {
      _memories = List<String>.from(list.reversed);
      _loading = false;
    });
  }

  Future<void> _saveList(List<String> reversedList) async {
    final prefs = await SharedPreferences.getInstance();
    final chronological = List<String>.from(reversedList.reversed);
    final capped = chronological.length > 100
        ? chronological.sublist(chronological.length - 100)
        : chronological;
    await prefs.setStringList(_memoryPrefsKey, capped);
    await _loadMemories();
  }

  Future<void> _addMemoryDialog() async {
    final controller = TextEditingController();
    final added = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Personal Memory'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. મારી બાઇકની ચાવી ટેબલના ખાનામાં છે',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (added != null && added.isNotEmpty) {
      final next = List<String>.from(_memories);
      if (!next.contains(added)) {
        next.insert(0, added);
        await _saveList(next);
      }
    }
  }

  Future<void> _deleteAt(int index) async {
    final next = List<String>.from(_memories)..removeAt(index);
    await _saveList(next);
  }

  Future<void> _confirmClearAll() async {
    if (_memories.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear All Memories?'),
        content: const Text(
          'This will permanently remove all saved personal memories from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _saveList(<String>[]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Spedo Personal Memory'),
        actions: [
          if (_memories.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear All',
              onPressed: _confirmClearAll,
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addMemoryDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Memory'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _memories.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.psychology_alt_outlined,
                          size: 56,
                          color: const Color(0xFF38BDF8).withValues(alpha: 0.7),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'No personal memories saved yet',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Say "યાદ રાખ ..." or "Remember ..." in chat, or tap Add Memory below.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.offline_bolt_outlined,
                            size: 16,
                            color: Color(0xFF38BDF8),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${_memories.length} / 100 Saved Offline on Device',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 84),
                        itemCount: _memories.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = _memories[index];
                          return Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: const Color(0xFF38BDF8)
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            child: ListTile(
                              leading: const Icon(
                                Icons.bookmark_outline_rounded,
                                color: Color(0xFF38BDF8),
                              ),
                              title: Text(item),
                              trailing: IconButton(
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () => _deleteAt(index),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}
