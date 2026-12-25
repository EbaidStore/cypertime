// Alarms.
part of '../../main.dart';

class AlarmsScreen extends StatefulWidget {
  const AlarmsScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<AlarmsScreen> createState() => _AlarmsScreenState();
}

class _AlarmsScreenState extends State<AlarmsScreen> {
  List<Map<String, dynamic>>? alarms;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/alarms?open=true') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          alarms = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الإنذارات',
        );
      }
    }
  }

  Future<void> act(int id, String action) async {
    try {
      await widget.api.request('/api/alarms/$id/$action', body: {});
      await load();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is ApiError ? e.message : 'مقدرناش ننفذ الطلب'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = alarms ?? <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(title: const Text('الإنذارات')),
      body: SafeArea(
        child: error != null
            ? Center(child: Text(error!))
            : alarms == null
            ? const Center(child: CircularProgressIndicator())
            : rows.isEmpty
            ? const Center(child: Text('مفيش إنذارات مفتوحة'))
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  for (final alarm in rows)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        children: [
                          ListTile(
                            leading: iconChip(
                              colors,
                              Icons.warning_amber_outlined,
                              tone: 2,
                            ),
                            title: Text(
                              alarm['message']?.toString() ?? 'إنذار',
                            ),
                            subtitle: Text(
                              '${alarm['deviceName'] ?? ''} · ${alarm['type'] ?? ''}',
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () =>
                                        act(alarm['id'] as int, 'ack'),
                                    child: const Text('تم الاطلاع'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: FilledButton(
                                    onPressed: () =>
                                        act(alarm['id'] as int, 'resolve'),
                                    child: const Text('تم الحل'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
