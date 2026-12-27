import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';

typedef JRow = Map<String, dynamic>;

class CodesScreen extends StatefulWidget {
  const CodesScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<CodesScreen> createState() => _CodesScreenState();
}

class _CodesScreenState extends State<CodesScreen> {
  final search = TextEditingController();
  String state = 'all';
  late Future<JRow> data = load();
  List<JRow> shops = const [];
  List<JRow> plans = const [];

  Future<JRow> load() async {
    final query = <String>['state=$state'];
    final term = search.text.trim();
    if (term.isNotEmpty) query.add('q=${Uri.encodeQueryComponent(term)}');
    return await widget.api.request('/api/platform/codes?${query.join('&')}')
        as JRow;
  }

  Future<void> loadOptions() async {
    try {
      final s = await widget.api.request('/api/platform/shops') as List;
      final p = await widget.api.request('/api/platform/plans') as List;
      if (!mounted) return;
      setState(() {
        shops = s.cast<JRow>();
        plans = p.cast<JRow>();
      });
    } on Object {
      // The issue dialog stays disabled until the shop list is available.
    }
  }

  @override
  void initState() {
    super.initState();
    loadOptions();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void refresh() {
    final next = load();
    setState(() {
      data = next;
    });
  }

  Future<void> issue() async {
    if (shops.isEmpty) return;
    final body = await showDialog<JRow>(
      context: context,
      builder: (_) => _IssueCodeDialog(shops: shops, plans: plans),
    );
    if (body == null || !mounted) return;
    try {
      final res = await widget.api.request('/api/platform/codes', body: body);
      refresh();
      if (!mounted || res is! Map) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('الكود جاهز'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                '${res['code']}',
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'المحل: ${res['shop']} · ${res['tier']} · ${res['days']} يوم',
              ),
              Text('السعر: ${money(res['price'])}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: '${res['code']}'));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('انسخ الكود'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> revoke(JRow row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('إلغاء الكود'),
        content: Text('هيتلغي الكود ${row['code']} ومش هيقدر يتفعل. متأكد؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('الغي الكود'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.request(
        '/api/platform/codes/${row['id']}/revoke',
        body: const {},
      );
      refresh();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('الكود اتلغى')));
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
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: search,
                onSubmitted: (_) => refresh(),
                decoration: const InputDecoration(
                  labelText: 'ابحث بالكود أو الملاحظة',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: shops.isEmpty ? null : issue,
              child: const Text('كود جديد'),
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
              'unused': 'متاح',
              'used': 'مستخدم',
              'revoked': 'ملغي',
              'expired': 'منتهي',
            }.entries)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(
                  label: Text(entry.value),
                  selected: state == entry.key,
                  onSelected: (_) {
                    setState(() => state = entry.key);
                    refresh();
                  },
                ),
              ),
          ],
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () async => refresh(),
          child: FutureBuilder<JRow>(
            future: data,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                final e = snap.error;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('مقدرناش نحمّل الأكواد'),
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
              final items = (snap.data!['items'] as List? ?? []).cast<JRow>();
              final counts = (snap.data!['counts'] as Map?) ?? const {};
              return ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'الإجمالي ${counts['all'] ?? 0} · متاح ${counts['unused'] ?? 0} · مستخدم ${counts['used'] ?? 0} · ملغي ${counts['revoked'] ?? 0}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (items.isEmpty)
                    const Center(child: Text('مفيش أكواد في الفلتر ده.')),
                  for (final row in items)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    '${row['code']}',
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                _stateChip('${row['state']}'),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${row['shop']} · ${row['tier']} · ${row['days']} يوم · ${money(row['price'])}',
                            ),
                            Text(
                              'اتعمل ${shortDate(row['createdAt'])} · صالح لحد ${shortDate(row['validUntil'])}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (row['state'] == 'unused')
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  onPressed: () => revoke(row),
                                  child: const Text('إلغاء الكود'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    ],
  );

  Widget _stateChip(String value) {
    final (label, tone) = switch (value) {
      'unused' => ('متاح', 0),
      'used' => ('مستخدم', 1),
      'revoked' => ('ملغي', 3),
      _ => ('منتهي', 4),
    };
    final (ink, bg) = tints(Theme.of(context).colorScheme, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label, style: TextStyle(color: ink, fontSize: 12)),
    );
  }
}

class _IssueCodeDialog extends StatefulWidget {
  const _IssueCodeDialog({required this.shops, required this.plans});
  final List<JRow> shops;
  final List<JRow> plans;
  @override
  State<_IssueCodeDialog> createState() => _IssueCodeDialogState();
}

class _IssueCodeDialogState extends State<_IssueCodeDialog> {
  late int? shopId = widget.shops.isEmpty
      ? null
      : widget.shops.first['id'] as int;
  late String tier = 'basic';
  String billing = 'monthly';
  final price = TextEditingController();
  final days = TextEditingController(text: '90');
  final note = TextEditingController();
  String? error;

  @override
  void dispose() {
    price.dispose();
    days.dispose();
    note.dispose();
    super.dispose();
  }

  void submit() {
    if (shopId == null) {
      setState(() => error = 'اختار المحل.');
      return;
    }
    final amount = price.text.trim().isEmpty
        ? null
        : double.tryParse(asciiDigits(price.text).replaceAll(',', '.'));
    if (amount != null && amount < 0) {
      setState(() => error = 'السعر لازم يكون رقم صحيح أو سيبه فاضي.');
      return;
    }
    final valid = int.tryParse(asciiDigits(days.text).trim());
    if (valid == null || valid < 1 || valid > 730) {
      setState(() => error = 'صلاحية الكود من 1 لـ 730 يوم.');
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'shopId': shopId,
      'tier': tier,
      'plan': billing,
      if (amount != null) 'price': amount,
      'validDays': valid,
      if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('كود تفعيل جديد'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int>(
          initialValue: shopId,
          decoration: const InputDecoration(labelText: 'المحل'),
          items: [
            for (final s in widget.shops)
              DropdownMenuItem(
                value: s['id'] as int,
                child: Text('${s['name']}'),
              ),
          ],
          onChanged: (v) => setState(() => shopId = v),
        ),
        const SizedBox(height: 8),
        if (widget.plans.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: widget.plans.any((p) => p['id'] == tier)
                ? tier
                : null,
            decoration: const InputDecoration(labelText: 'الخطة'),
            items: [
              for (final p in widget.plans)
                DropdownMenuItem(
                  value: '${p['id']}',
                  child: Text('${p['name']}'),
                ),
            ],
            onChanged: (v) => setState(() => tier = v ?? tier),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: billing,
          decoration: const InputDecoration(labelText: 'المدة'),
          items: const [
            DropdownMenuItem(value: 'monthly', child: Text('شهر')),
            DropdownMenuItem(value: 'quarterly', child: Text('3 شهور')),
            DropdownMenuItem(value: 'yearly', child: Text('سنة')),
          ],
          onChanged: (v) => setState(() => billing = v ?? billing),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'السعر (ج.م، فاضي = سعر الخطة)',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: days,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'صلاحية الكود بالأيام'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: note,
          decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('رجوع'),
      ),
      FilledButton(onPressed: submit, child: const Text('أصدر الكود')),
    ],
  );
}

class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  String? month;
  late Future<JRow> data = load();
  Future<JRow> load() async => await widget.api.request(
    '/api/platform/payments${month == null ? '' : '?month=$month'}',
  ) as JRow;
  void refresh() {
    final next = load();
    setState(() {
      data = next;
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async => refresh(),
    child: FutureBuilder<JRow>(
      future: data,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          final e = snap.error;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: const Text('مقدرناش نحمّل المدفوعات'),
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
        final row = snap.data!;
        final items = (row['items'] as List? ?? []).cast<JRow>();
        final months = (row['months'] as List? ?? []).map((m) => '$m').toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            DropdownButtonFormField<String>(
              initialValue: months.contains(month) ? month : '${row['month']}',
              decoration: const InputDecoration(labelText: 'الشهر'),
              items: [
                for (final m in months)
                  DropdownMenuItem(value: m, child: Text(m)),
              ],
              onChanged: (v) {
                month = v;
                refresh();
              },
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'مدفوعات الشهر: ${money(row['monthTotal'])} · ${row['monthCount'] ?? 0} عملية',
                    ),
                    Text('مسترد: ${money(row['refundedMonth'])}'),
                    Text('إجمالي كل المدفوعات: ${money(row['allTotal'])}'),
                  ],
                ),
              ),
            ),
            if (items.isEmpty)
              const Center(child: Text('مفيش مدفوعات في الشهر ده.')),
            for (final p in items)
              Card(
                child: ListTile(
                  title: Text('${p['shop']} · ${money(p['amount'])}'),
                  subtitle: Text(
                    '${_kind('${p['kind']}')} · ${p['tier']} · ${p['days']} يوم · ${shortDate(p['at'])}${p['refunded'] == true ? ' · مسترد' : ''}',
                  ),
                  trailing: Text(
                    '${p['by'] ?? ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  String _kind(String value) => switch (value) {
    'new' => 'اشتراك جديد',
    'renewal' => 'تجديد',
    'code' => 'كود تفعيل',
    _ => value,
  };
}
