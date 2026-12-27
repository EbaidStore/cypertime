import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

class OverviewScreen extends StatefulWidget {
  const OverviewScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  late Future<Map<String, dynamic>> data = load();
  Future<Map<String, dynamic>> load() async =>
      await widget.api.request('/api/platform/summary') as Map<String, dynamic>;
  void refresh() {
    final next = load();
    setState(() {
      data = next;
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async => refresh(),
    child: FutureBuilder<Map<String, dynamic>>(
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
                  title: const Text('مقدرناش نحمّل نظرة عامة'),
                  subtitle: Text(
                    e is ApiError
                        ? e.message
                        : 'راجع الاتصال بالسيرفر وجرب تاني.',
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
        final s = state.data!;
        int n(String key) => (s[key] as num?)?.toInt() ?? 0;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
          children: [
            _group('الاشتراكات', [
              _tile('محلات', '${n('shops')}', 'إجمالي المحلات النشطة', 1),
              _tile('شغال', '${n('active')}', 'اشتراك سليم', 0),
              _tile('قرب ينتهي', '${n('expiringSoon')}', 'خلال 14 يوم', 2),
              _tile('منتهي', '${n('expired')}', 'محتاج تجديد', 3),
              _tile('موقوف', '${n('suspended')}', 'موقوف يدويًا', 4),
              _tile('تجريبي', '${n('trial')}', 'على خطة التجربة', 1),
            ]),
            _group('إيراد المنصة', [
              _tile(
                'الشهر الحالي',
                money(s['subscriptionMonth']),
                '${n('salesMonth')} عملية بيع',
                0,
              ),
              _tile(
                'النهارده',
                money(s['subscriptionToday']),
                'مبيعات اليوم',
                1,
              ),
              _tile(
                'الإجمالي',
                money(s['subscriptionTotal']),
                'كل المدفوعات',
                1,
              ),
            ]),
            _group('استخدام المحلات', [
              _tile('أجهزة', '${n('devices')}', 'أجهزة مربوطة', 1),
              _tile('مستخدمين', '${n('users')}', 'حسابات المحلات', 1),
              _tile('فواتير', '${n('invoices')}', 'فواتير كل المحلات', 1),
              _tile(
                'مبيعات المحلات',
                money(s['tenantRevenue']),
                'إجمالي فواتير العملاء',
                0,
              ),
            ]),
            _group('أكواد التفعيل', [
              _tile('غير مستخدمة', '${n('codesUnused')}', 'جاهزة للبيع', 0),
              _tile('مستخدمة', '${n('codesUsed')}', 'اتفعلت بالفعل', 4),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Text(
                'الشهر المحاسبي: ${s['month'] ?? '—'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _group(String title, List<Widget> tiles) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 720 ? 3 : 2;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final tile in tiles)
                SizedBox(
                  width: (box.maxWidth - (columns - 1) * 10) / columns,
                  child: tile,
                ),
            ],
          );
        },
      ),
    ],
  );

  Widget _tile(String label, String value, String note, int tone) {
    final colors = Theme.of(context).colorScheme;
    final (ink, bg) = tints(colors, tone);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 20,
                color: ink,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
