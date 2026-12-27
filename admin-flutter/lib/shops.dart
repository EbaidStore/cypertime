import 'package:flutter/material.dart';

import 'api.dart';
import 'settings.dart';
import 'shop_screen.dart';
import 'theme.dart';

class ShopsScreen extends StatefulWidget {
  const ShopsScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<ShopsScreen> createState() => _ShopsScreenState();
}

class _ShopsScreenState extends State<ShopsScreen> {
  final query = TextEditingController();
  String filter = 'all';
  late Future<List<Map<String, dynamic>>> data = load();

  Future<List<Map<String, dynamic>>> load() async {
    final rows = await widget.api.request('/api/platform/shops') as List;
    return rows.cast<Map<String, dynamic>>();
  }

  void refresh() {
    final next = load();
    setState(() {
      data = next;
    });
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _visible(List<Map<String, dynamic>> rows) {
    final term = query.text.trim();
    return rows.where((row) {
      final (_, tone) = shopState(row, DateTime.now());
      final state = switch (filter) {
        'active' => row['status'] == 'active' && row['expired'] != true,
        'expiring' => tone == 2,
        'expired' => row['expired'] == true,
        'suspended' => row['status'] == 'suspended',
        'archived' => row['status'] == 'archived',
        _ => true,
      };
      if (!state) return false;
      if (term.isEmpty) return true;
      final hay = [
        row['name'],
        row['ownerName'],
        row['phone'],
        row['ownerUsername'],
        row['licenseKey'],
      ].join(' ').toLowerCase();
      return hay.contains(term.toLowerCase());
    }).toList();
  }

  Future<void> newShop() async {
    try {
      final plans = (await widget.api.request('/api/platform/plans') as List)
          .cast<Map<String, dynamic>>();
      if (!mounted) return;
      final created = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute<Map<String, dynamic>>(
          builder: (_) => NewShopScreen(api: widget.api, plans: plans),
        ),
      );
      if (created != null && mounted) {
        refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('المحل اتفتح لحد ${shortDate(created['expiresAt'])}'),
          ),
        );
      }
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          controller: query,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'ابحث باسم المحل أو صاحبه أو التليفون',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: query.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'مسح البحث',
                    onPressed: () {
                      query.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            FilledButton.icon(
              onPressed: newShop,
              icon: const Icon(Icons.add),
              label: const Text('محل جديد'),
            ),
          ],
        ),
      ),
      SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          children: [
            for (final entry in const {
              'all': 'الكل',
              'active': 'شغال',
              'expiring': 'قرب ينتهي',
              'expired': 'منتهي',
              'suspended': 'موقوف',
              'archived': 'مؤرشف',
            }.entries)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(
                  label: Text(entry.value),
                  selected: filter == entry.key,
                  onSelected: (_) => setState(() => filter = entry.key),
                ),
              ),
          ],
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () async => refresh(),
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: data,
            builder: (context, state) {
              if (state.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (state.hasError) {
                final e = state.error;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('مقدرناش نحمّل المحلات'),
                        subtitle: Text(
                          e is ApiError ? e.message : 'راجع الاتصال بالسيرفر.',
                        ),
                        trailing: IconButton(
                          tooltip: 'تحديث',
                          onPressed: refresh,
                          icon: const Icon(Icons.refresh),
                        ),
                      ),
                    ),
                  ],
                );
              }
              final rows = _visible(state.data!);
              if (rows.isEmpty) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: const [Center(child: Text('مفيش محلات مطابقة.'))],
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: rows.length,
                itemBuilder: (context, i) => _ShopCard(
                  row: rows[i],
                  onOpen: () async {
                    final changed = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute<bool>(
                        builder: (_) =>
                            ShopScreen(api: widget.api, row: rows[i]),
                      ),
                    );
                    if (changed == true && mounted) refresh();
                  },
                ),
              );
            },
          ),
        ),
      ),
    ],
  );
}

class _ShopCard extends StatelessWidget {
  const _ShopCard({required this.row, required this.onOpen});
  final Map<String, dynamic> row;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (label, tone) = shopState(row, DateTime.now());
    final (ink, bg) = tints(colors, tone);
    final daysLeft = (row['daysLeft'] as num?)?.toInt();
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${row['name'] ?? ''}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          '${row['ownerName'] ?? ''} · ${row['plan'] ?? ''} · ${row['billing'] ?? ''}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(color: ink, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _fact(context, 'ينتهي', shortDate(row['expiresAt'])),
                  if (daysLeft != null)
                    _fact(
                      context,
                      daysLeft < 0 ? 'منتهي من' : 'فاضل',
                      '${daysLeft.abs()} يوم',
                    ),
                  _fact(context, 'أجهزة', '${row['devices'] ?? 0}'),
                  _fact(context, 'فواتير', '${row['invoices'] ?? 0}'),
                  _fact(context, 'مدفوع', money(row['paidTotal'])),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fact(BuildContext context, String label, String value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('$label: ', style: Theme.of(context).textTheme.bodySmall),
      Text(
        value,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    ],
  );
}
