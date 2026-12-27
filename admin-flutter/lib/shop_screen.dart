import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';

typedef ShopRow = Map<String, dynamic>;

class ShopScreen extends StatefulWidget {
  const ShopScreen({super.key, required this.api, required this.row});
  final ShopApi api;
  final ShopRow row;
  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  late ShopRow row = Map<String, dynamic>.from(widget.row);
  List<ShopRow> plans = const [];
  bool busy = false;
  bool changed = false;
  String? error;

  int get id => (row['id'] as num).toInt();

  @override
  void initState() {
    super.initState();
    loadPlans();
  }

  Future<void> loadPlans() async {
    try {
      final res = await widget.api.request('/api/platform/plans') as List;
      if (!mounted) return;
      setState(() => plans = res.cast<ShopRow>());
    } on Object {
      // The plan list only feeds the dropdowns; the screen still works without it.
    }
  }

  Future<void> reload() async {
    try {
      final rows = (await widget.api.request('/api/platform/shops') as List)
          .cast<ShopRow>();
      final fresh = rows.where((r) => r['id'] == id).toList();
      if (fresh.isEmpty || !mounted) return;
      setState(() => row = fresh.first);
    } on Object {
      // Keep the row we already show; the action itself already reported its result.
    }
  }

  Future<T?> _run<T>(Future<T> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await action();
      changed = true;
      if (mounted) setState(() => busy = false);
      await reload();
      return result;
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
      return null;
    } on Object {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'مش قادرين نوصل للسيرفر. جرب تاني.';
        });
      }
      return null;
    }
  }

  Future<void> renew() async {
    final request = await showDialog<ShopRow>(
      context: context,
      builder: (_) => RenewDialog(row: row, plans: plans),
    );
    if (request == null || !mounted) return;
    final res = await _run(
      () async => await widget.api.request(
        '/api/platform/shops/$id/extend',
        body: request,
      ),
    );
    if (res is Map && mounted) {
      setState(() {
        row = {
          ...row,
          'expiresAt': res['expiresAt'],
          'plan': res['plan'],
          'billing': res['billing'],
          'deviceLimit': res['deviceLimit'],
          'status': 'active',
          'expired': false,
        };
      });
      snack('الاشتراك اتجدد لحد ${shortDate(res['expiresAt'])}');
    }
  }

  Future<void> fixExpiry() async {
    final date = await showDialog<String>(
      context: context,
      builder: (_) => _DateDialog(initial: row['expiresAt']),
    );
    if (date == null || !mounted) return;
    final res = await _run(
      () async => await widget.api.request(
        '/api/platform/shops/$id/expiry',
        body: {'date': date},
      ),
    );
    if (res is Map && mounted) {
      setState(() => row = {...row, 'expiresAt': res['expiresAt']});
      snack('تاريخ الانتهاء اتظبط');
    }
  }

  Future<void> ownerPassword() async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(),
    );
    if (password == null || !mounted) return;
    final res = await _run(
      () async => await widget.api.request(
        '/api/platform/shops/$id/owner-password',
        body: {'password': password.isEmpty ? null : password},
      ),
    );
    if (res is Map && mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('كلمة سر صاحب المحل'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'الكلمة دي بتظهر هنا مرة واحدة. ابعتا لصاحب المحل، ومش هتظهر تاني.',
              ),
              const SizedBox(height: 12),
              SelectableText(
                'اسم الدخول: ${res['username']}',
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(height: 6),
              SelectableText(
                'كلمة السر: ${res['password']}',
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: '${res['password']}'),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('انسخ كلمة السر'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> edit() async {
    final body = await showDialog<ShopRow>(
      context: context,
      builder: (_) => _EditDialog(row: row, plans: plans),
    );
    if (body == null || !mounted) return;
    final res = await _run(
      () async => await widget.api.request(
        '/api/platform/shops/$id',
        method: 'PUT',
        body: body,
      ),
    );
    if (res != null && mounted) snack('بيانات المحل اتحدثت');
  }

  Future<void> status() async {
    final next = await showDialog<String>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('حالة المحل'),
        children: [
          for (final entry in const {
            'active': 'تفعيل المحل',
            'suspended': 'إيقاف مؤقت',
            'archived': 'أرشفة (يقفل المحل نهائي)',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(entry.value),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('رجوع'),
          ),
        ],
      ),
    );
    if (next == null || !mounted) return;
    final res = await _run(
      () async => await widget.api.request(
        '/api/platform/shops/$id/status',
        body: {'status': next},
      ),
    );
    if (res is Map && mounted) {
      setState(() => row = {...row, 'status': res['status']});
      snack('حالة المحل اتغيرت');
    }
  }

  void snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final (label, tone) = shopState(row, DateTime.now());
    final (ink, bg) = tints(Theme.of(context).colorScheme, tone);
    final planId = '${row['plan'] ?? ''}';
    final planName = plans
        .where((p) => '${p['id']}' == planId)
        .map((p) => '${p['name']}')
        .firstOrNull;
    final billing = switch ('${row['billing'] ?? ''}') {
      'monthly' => 'شهري',
      'quarterly' => 'ربع سنوي',
      'yearly' => 'سنوي',
      final other => other.isEmpty ? '—' : other,
    };
    final entries = <(String, String)>[
      (
        'الخطة',
        planName == null
            ? (planId.isEmpty ? '—' : planId)
            : '$planName ($planId)',
      ),
      ('الفاتورة', billing),
      ('ينتهي في', shortDate(row['expiresAt'])),
      ('بدأ في', shortDate(row['createdAt'])),
      ('حد الأجهزة', '${row['deviceLimit'] ?? 0}'),
      ('أجهزة مربوطة', '${row['devices'] ?? 0}'),
      ('موظفين', '${row['staff'] ?? 0}'),
      ('فواتير', '${row['invoices'] ?? 0}'),
      ('مبيعات المحل', money(row['revenue'])),
      ('إجمالي المدفوع', money(row['paidTotal'])),
      ('آخر دفعة', shortDate(row['lastPaymentAt'])),
      ('اسم دخول المالك', '${row['ownerUsername'] ?? '—'}'),
      ('تليفون', '${row['phone'] ?? '—'}'),
      ('كود الترخيص', '${row['licenseKey'] ?? '—'}'),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text('${row['name'] ?? ''}')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(label, style: TextStyle(color: ink)),
            ),
            const SizedBox(height: 10),
            if (error != null)
              Card(
                color: tints(Theme.of(context).colorScheme, 3).$2,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: tints(Theme.of(context).colorScheme, 3).$1,
                    ),
                  ),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final (k, v) in entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Expanded(child: Text(k)),
                            Flexible(
                              child: Text(
                                v,
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text(
                'الحركات',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: busy ? null : renew,
                  child: const Text('تجديد الاشتراك'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : fixExpiry,
                  child: const Text('تصحيح تاريخ الانتهاء'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : ownerPassword,
                  child: const Text('كلمة سر المالك'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : edit,
                  child: const Text('تعديل البيانات'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : status,
                  child: const Text('حالة المحل'),
                ),
              ],
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
            if ((row['notes']?.toString() ?? '').isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('ملاحظات: ${row['notes']}'),
            ],
          ],
        ),
      ),
    );
  }
}

class RenewDialog extends StatefulWidget {
  const RenewDialog({super.key, required this.row, required this.plans});
  final ShopRow row;
  final List<ShopRow> plans;
  @override
  State<RenewDialog> createState() => _RenewDialogState();
}

class _RenewDialogState extends State<RenewDialog> {
  final months = TextEditingController(text: '1');
  final price = TextEditingController();
  final note = TextEditingController();
  late String plan = widget.row['plan']?.toString() ?? 'basic';
  late String billing = widget.row['billing']?.toString() ?? 'monthly';
  String? error;

  @override
  void dispose() {
    months.dispose();
    price.dispose();
    note.dispose();
    super.dispose();
  }

  void submit() {
    final m = int.tryParse(asciiDigits(months.text).trim());
    if (m == null || m < 1 || m > 120) {
      setState(() => error = 'عدد الشهور من 1 لـ 120.');
      return;
    }
    final p = price.text.trim();
    final amount = p.isEmpty
        ? null
        : double.tryParse(asciiDigits(p).replaceAll(',', '.'));
    if (p.isNotEmpty && (amount == null || amount < 0)) {
      setState(() => error = 'المبلغ لازم يكون رقم صحيح أو سيبه فاضي.');
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'months': m,
      'plan': plan,
      'billing': billing,
      if (amount != null) 'price': amount,
      if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('تجديد الاشتراك'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('ينتهي حاليًا: ${shortDate(widget.row['expiresAt'])}'),
        const SizedBox(height: 10),
        TextField(
          controller: months,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'عدد الشهور'),
        ),
        const SizedBox(height: 10),
        _planField(),
        const SizedBox(height: 10),
        _billingField(),
        const SizedBox(height: 10),
        TextField(
          controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'المبلغ المدفوع (ج.م، اختياري)',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: note,
          decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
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
      FilledButton(onPressed: submit, child: const Text('جدّد')),
    ],
  );

  Widget _planField() => widget.plans.isEmpty
      ? const SizedBox.shrink()
      : DropdownButtonFormField<String>(
          initialValue: widget.plans.any((p) => p['id'] == plan) ? plan : null,
          decoration: const InputDecoration(labelText: 'الخطة'),
          items: [
            for (final p in widget.plans)
              DropdownMenuItem(
                value: '${p['id']}',
                child: Text('${p['name']} · حد ${p['deviceLimit']} جهاز'),
              ),
          ],
          onChanged: (v) => setState(() => plan = v ?? plan),
        );

  Widget _billingField() => DropdownButtonFormField<String>(
    initialValue: billing,
    decoration: const InputDecoration(labelText: 'طريقة الفاتورة'),
    items: const [
      DropdownMenuItem(value: 'monthly', child: Text('شهري')),
      DropdownMenuItem(value: 'quarterly', child: Text('ربع سنوي')),
      DropdownMenuItem(value: 'yearly', child: Text('سنوي')),
    ],
    onChanged: (v) => setState(() => billing = v ?? billing),
  );
}

class _DateDialog extends StatefulWidget {
  const _DateDialog({required this.initial});
  final Object? initial;
  @override
  State<_DateDialog> createState() => _DateDialogState();
}

class _DateDialogState extends State<_DateDialog> {
  late final text = TextEditingController(
    text: () {
      final d = DateTime.tryParse('${widget.initial ?? ''}')?.toLocal();
      if (d == null) return '';
      return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }(),
  );
  String? error;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void submit() {
    final value = text.text.trim();
    final parsed = DateTime.tryParse(value);
    if (parsed == null || value.length != 10) {
      setState(() => error = 'اكتب التاريخ بالشكل 2026-12-31.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('تصحيح تاريخ الانتهاء'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'التاريخ ده بيحدد آخر يوم للاشتراك. استخدمه لو التاريخ الحالي غلط.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: text,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'سنة-شهر-يوم'),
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
      FilledButton(onPressed: submit, child: const Text('احفظ')),
    ],
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final text = TextEditingController();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('كلمة سر المالك'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'سيب الخانة فاضية والنظام هيولد كلمة سر قوية. أو اكتب واحدة من 6 حروف على الأقل.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: text,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'كلمة سر جديدة (اختياري)',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('رجوع'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, text.text.trim()),
        child: const Text('غيّر كلمة السر'),
      ),
    ],
  );
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({required this.row, required this.plans});
  final ShopRow row;
  final List<ShopRow> plans;
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final name = TextEditingController(text: '${widget.row['name'] ?? ''}');
  late final owner = TextEditingController(
    text: '${widget.row['ownerName'] ?? ''}',
  );
  late final phone = TextEditingController(
    text: '${widget.row['phone'] ?? ''}',
  );
  late final limit = TextEditingController(
    text: '${widget.row['deviceLimit'] ?? ''}',
  );
  late final notes = TextEditingController(
    text: '${widget.row['notes'] ?? ''}',
  );
  late String plan = widget.row['plan']?.toString() ?? 'basic';
  late String billing = widget.row['billing']?.toString() ?? 'monthly';
  String? error;

  @override
  void dispose() {
    name.dispose();
    owner.dispose();
    phone.dispose();
    limit.dispose();
    notes.dispose();
    super.dispose();
  }

  void submit() {
    final devices = int.tryParse(asciiDigits(limit.text).trim());
    if (name.text.trim().isEmpty) {
      setState(() => error = 'اسم المحل مش يكون فاضي.');
      return;
    }
    if (devices == null || devices < 1 || devices > 500) {
      setState(() => error = 'حد الأجهزة من 1 لـ 500.');
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'name': name.text.trim(),
      'ownerName': owner.text.trim(),
      'phone': phone.text.trim(),
      'plan': plan,
      'billing': billing,
      'deviceLimit': devices,
      'notes': notes.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('تعديل بيانات المحل'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'اسم المحل'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: owner,
          decoration: const InputDecoration(labelText: 'اسم صاحب المحل'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: phone,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'التليفون'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: limit,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'حد الأجهزة'),
        ),
        const SizedBox(height: 8),
        if (widget.plans.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: widget.plans.any((p) => p['id'] == plan)
                ? plan
                : null,
            decoration: const InputDecoration(labelText: 'الخطة'),
            items: [
              for (final p in widget.plans)
                DropdownMenuItem(
                  value: '${p['id']}',
                  child: Text('${p['name']}'),
                ),
            ],
            onChanged: (v) => setState(() => plan = v ?? plan),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: billing,
          decoration: const InputDecoration(labelText: 'طريقة الفاتورة'),
          items: const [
            DropdownMenuItem(value: 'monthly', child: Text('شهري')),
            DropdownMenuItem(value: 'quarterly', child: Text('ربع سنوي')),
            DropdownMenuItem(value: 'yearly', child: Text('سنوي')),
          ],
          onChanged: (v) => setState(() => billing = v ?? billing),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: notes,
          minLines: 1,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'ملاحظات'),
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
      FilledButton(onPressed: submit, child: const Text('احفظ')),
    ],
  );
}
