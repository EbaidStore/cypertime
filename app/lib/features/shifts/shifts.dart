import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/offline_queue.dart';
import '../../core/shift_handover.dart';

typedef RowData = Map<String, dynamic>;
List<RowData> _rows(Object? v) => ((v as List?) ?? []).cast<RowData>();
String _money(Object? v) => '${(v as num?)?.toStringAsFixed(2) ?? '—'} ج.م';
String _error(Object e) =>
    e is ApiError ? e.message : 'السيرفر مش بيرد. اتأكد من الاتصال وجرب تاني.';
String _when(Object? v) {
  final d = DateTime.tryParse('$v')?.toLocal();
  if (d == null) return '—';
  return '${d.day}/${d.month}/${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _duration(Object? opened, Object? closed) {
  final start = DateTime.tryParse('$opened');
  if (start == null) return '—';
  final end = DateTime.tryParse('$closed') ?? DateTime.now();
  final minutes = end.difference(start).inMinutes.clamp(0, 999999).toInt();
  return '${minutes ~/ 60} س ${minutes % 60} د';
}

num? _number(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  const fa = '۰۱۲۳۴۵۶۷۸۹';
  return num.tryParse(
    s.trim().replaceAll('٫', '.').split('').map((c) {
      final a = ar.indexOf(c), f = fa.indexOf(c);
      return a >= 0
          ? '$a'
          : f >= 0
          ? '$f'
          : c;
    }).join(),
  );
}

class ShiftsScreen extends StatefulWidget {
  const ShiftsScreen({
    super.key,
    required this.api,
    required this.owner,
    this.handover,
  });
  final ShiftHandover? handover;
  final ShopApi api;
  final bool owner;
  @override
  State<ShiftsScreen> createState() => _ShiftsScreenState();
}

class _ShiftsScreenState extends State<ShiftsScreen> {
  late Future<List<RowData>> rows = load();
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<List<RowData>> load() async =>
      _rows(await widget.api.request('/api/shifts'));
  void reload() => setState(() {
    rows = load();
  });
  Future<void> openForm() async {
    final ok = await _form(
      context,
      'افتح وردية',
      ['نقدية بداية الوردية (ج.م)'],
      [0],
      (entries) async {
        final n = _number(entries[0]);
        if (n == null || !n.isFinite || n < 0)
          throw const ApiError(400, 'اكتب مبلغ بداية صحيح، حتى لو صفر.');
        final gate = widget.handover;
        if (gate == null)
          throw const ApiError(409, 'ارجع للأجهزة وافتح الورديات تاني.');
        await gate.open(n);
      },
    );
    if (mounted) reload();
    if (ok && mounted) {
      final active = widget.handover?.activeSessions ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            active > 0
                ? 'اتفتحت الوردية. فيه $active جلسات مستمرة من قبل التسليم.'
                : 'اتفتحت الوردية بعد المزامنة.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('الورديات والخزنة'),
      actions: [
        if (widget.owner)
          IconButton(
            tooltip: 'إعدادات جرد الإقفال',
            icon: const Icon(Icons.checklist),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => _Checklist(api: widget.api),
                ),
              );
              if (mounted) reload();
            },
          ),
        IconButton(
          tooltip: 'تحديث',
          icon: const Icon(Icons.refresh),
          onPressed: reload,
        ),
      ],
    ),
    body: FutureBuilder<List<RowData>>(
      future: rows,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        final data = state.data!;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            ListTile(
              leading: Icon(
                widget.api.local ? Icons.lan_outlined : Icons.cloud_outlined,
              ),
              title: Text(
                widget.api.local ? 'سيرفر محلي فقط' : 'سيرفر الورديات المشترك',
              ),
              subtitle: Text(
                widget.api.local
                    ? '${widget.api.origin.origin}\nالتسليم محلي. التشغيل من غير كمبيوتر يحتاج حسابات على نفس السيرفر السحابي.'
                    : '${widget.api.origin.origin}\nكل جهاز يستلم آخر بيانات المحل قبل فتح ورديته.',
              ),
            ),
            if (!data.any((s) => s['closedAt'] == null)) ...[
              FilledButton.icon(
                onPressed: openForm,
                icon: const Icon(Icons.add),
                label: const Text('افتح وردية'),
              ),
              const SizedBox(height: 12),
            ],
            if (data.isEmpty) const Text('لسه مفيش ورديات متسجلة.'),
            for (final row in data)
              Card(
                child: ListTile(
                  leading: Icon(
                    row['closedAt'] == null
                        ? Icons.lock_open_outlined
                        : Icons.receipt_long_outlined,
                  ),
                  title: Text('وردية ${row['cashier']}'),
                  subtitle: Text(
                    '${row['closedAt'] == null ? 'مفتوحة' : 'مقفولة'} · ${_when(row['openedAt'])} · ${_duration(row['openedAt'], row['closedAt'])}',
                  ),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => _Details(
                          api: widget.api,
                          id: row['id'] as int,
                          handover: widget.handover,
                        ),
                      ),
                    );
                    if (mounted) reload();
                  },
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _Details extends StatefulWidget {
  const _Details({required this.api, required this.id, required this.handover});
  final ShiftHandover? handover;
  final ShopApi api;
  final int id;
  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  String get path => '/api/shifts/${widget.id}';
  late Future<RowData> data = load();
  Future<RowData> load() async => await widget.api.request(path) as RowData;
  void reload() => setState(() {
    data = load();
  });
  bool syncing = false;
  String? syncError;
  Future<void> _synchronize(ShiftHandover gate) async {
    if (syncing) return;
    setState(() {
      syncing = true;
      syncError = null;
    });
    try {
      await gate.synchronize(widget.id);
      if (mounted) reload();
    } catch (e) {
      if (mounted) setState(() => syncError = _error(e));
    } finally {
      if (mounted) setState(() => syncing = false);
    }
  }

  Future<void> _review(ShiftHandover gate) async {
    if (syncing || !gate.isCurrent()) return;
    try {
      final rejected = await gate.sync.queue.deadLetters();
      if (!mounted || rejected.isEmpty || !gate.isCurrent()) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('طلبات لم تُضف للفواتير'),
          content: Text(
            [
              for (final op in rejected)
                '${op.label ?? op.path} • جلسة ${op.path.split('/').elementAtOrNull(3) ?? '—'} • صنف ${op.body?['menuItemId'] ?? '—'} × ${op.body?['qty'] ?? 1}',
              'راجع كل فاتورة وأضف الناقص يدويًا قبل التأكيد. التأكيد يزيل التنبيه فقط ولا يضيف أي مبلغ.',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('راجعت وسوّيت الطلبات'),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true || !gate.isCurrent()) return;
      await gate.sync.queue.acknowledgeFailures(
        rejected.map((op) => op.requestId).toSet(),
      );
      await gate.sync.refreshCounts();
      if (mounted) setState(() => syncError = null);
    } catch (_) {
      if (mounted)
        setState(() => syncError = 'تعذر تأكيد المراجعة. حاول تاني.');
    }
  }

  Widget _status(ShiftHandover gate) {
    final c = gate.sync;
    return AnimatedBuilder(
      animation: Listenable.merge([
        c.pending,
        c.failed,
        c.online,
        c.storageError,
      ]),
      builder: (context, _) {
        final last = gate.lastShift == widget.id ? gate.lastSync : null;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.api.local
                      ? 'مزامنة محلية فقط'
                      : 'مزامنة الوردية مع السيرفر',
                ),
                Text(
                  last == null
                      ? 'المزامنة النهائية مطلوبة عند التسليم'
                      : 'آخر مزامنة يدوية أو استلام ${_when(last.toIso8601String())}',
                ),
                Text(
                  'على الجهاز ده ${c.pending.value} معلّق · ${c.failed.value} مرفوض',
                ),
                if (!c.online.value) const Text('الاتصال بالسيرفر مقطوع'),
                if (c.storageError.value) const Text('تعذرت قراءة الطلبات'),
                if (syncError != null)
                  Text(
                    syncError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (syncing) const LinearProgressIndicator(),
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: syncing ? null : () => _synchronize(gate),
                      icon: const Icon(Icons.sync),
                      label: const Text('مزامنة الآن'),
                    ),
                    if (c.failed.value > 0)
                      TextButton(
                        onPressed: syncing ? null : () => _review(gate),
                        child: const Text('راجع المرفوض'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> expense() async {
    final requestId = OfflineQueue().newRequestId();
    final ok = await _form(
      context,
      'سجّل مصروف',
      ['المبلغ (ج.م)', 'السبب'],
      [0],
      (entries) async {
        final n = _number(entries[0]);
        if (n == null || !n.isFinite || n <= 0 || entries[1].isEmpty)
          throw const ApiError(400, 'اكتب المبلغ والسبب.');
        await widget.api.request(
          '$path/expenses',
          body: {
            'amount': n,
            'description': entries[1],
            'requestId': requestId,
          },
        );
      },
    );
    if (ok && mounted) reload();
  }

  Future<void> close(RowData current, List<RowData> counts) async {
    final ok = await _form(
      context,
      'إقفال وتسليم الوردية',
      [
        'النقدية اللي عدّيتها (ج.م)',
        for (final row in counts) '${row['name']} · المتوقع ${row['expected']}',
        'ملاحظة التسليم (اختياري)',
      ],
      List.generate(counts.length + 1, (i) => i),
      (entries) async {
        final cash = _number(entries.first);
        final values = entries
            .skip(1)
            .take(counts.length)
            .map(_number)
            .toList();
        if (cash == null ||
            !cash.isFinite ||
            cash < 0 ||
            values.any((v) => v is! int || v < 0)) {
          throw const ApiError(
            400,
            'عدّ واكتب النقدية وعدد كل بند، حتى لو صفر.',
          );
        }
        final gate = widget.handover;
        if (gate == null)
          throw const ApiError(409, 'ارجع للأجهزة وافتح الورديات تاني.');
        await gate.close(widget.id, {
          'actualCash': cash,
          'note': entries.last,
          'expectedCashPiastres': current['expectedCashPiastres'],
          'counts': [
            for (var i = 0; i < counts.length; i++)
              {
                'id': counts[i]['id'],
                'expected': counts[i]['expected'],
                'actual': values[i],
              },
          ],
        });
      },
      action: 'مزامنة وإقفال',
      intro: 'راجع النقدية والجرد. هنزامن آخر الطلبات قبل التسليم. لو الجرد اتغيّر ارجع وحدّث الأعداد.',
    );
    if (mounted) reload();
    if (ok && mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الوردية اتقفلت والتسليم اتسجّل.')),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('تفاصيل الوردية'),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
          onPressed: reload,
        ),
      ],
    ),
    body: FutureBuilder<RowData>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        final s = state.data!;
        final closed = s['closedAt'] != null;
        final counts = _rows(s['counts']);
        final configured = counts.isNotEmpty;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              'وردية ${s['cashier']}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text('اتفتحت ${_when(s['openedAt'])}'),
            Text('مدة الوردية: ${_duration(s['openedAt'], s['closedAt'])}'),
            if (closed)
              Text('قفلها ${s['closedBy']} · ${_when(s['closedAt'])}'),
            Card(
              child: Column(
                children: [
                  _entry('نقدية البداية', _money(s['openingCash'])),
                  _entry('مبيعات نقدي', _money(s['cashSales'])),
                  _entry('مبيعات غير نقدي', _money(s['otherSales'])),
                  _entry('المصروفات النقدية', _money(s['expenseTotal'])),
                  _entry('النقدية المتوقعة', _money(s['expectedCash'])),
                  if (closed) ...[
                    _entry('النقدية الفعلية', _money(s['actualCash'])),
                    _entry('فرق الخزنة', _money(s['cashVariance'])),
                  ],
                ],
              ),
            ),
            if (!closed && widget.handover != null) _status(widget.handover!),
            if (!closed)
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: syncing ? null : expense,
                    child: const Text('سجّل مصروف'),
                  ),
                  FilledButton(
                    onPressed: syncing ? null : () => close(s, counts),
                    child: const Text('إقفال وتسليم'),
                  ),
                ],
              ),
            if (!closed && !configured)
              const Text(
                'لا توجد بنود جرد معدّة؛ سيتم إقفال الوردية وتسوية النقدية فقط.',
              ),
            const SizedBox(height: 12),
            Text('جرد الإقفال', style: Theme.of(context).textTheme.titleMedium),
            for (final x in counts)
              Card(
                child: _entry(
                  '${x['name']}',
                  closed
                      ? 'فعلي ${x['actual']} · فرق ${x['variance']}'
                      : 'المتوقع ${x['expected']}',
                ),
              ),
            const SizedBox(height: 12),
            Text('المصروفات', style: Theme.of(context).textTheme.titleMedium),
            for (final x in _rows(s['expenses']))
              Card(
                child: ListTile(
                  title: Text('${x['description']}'),
                  subtitle: Text('${x['by']} · ${_when(x['at'])}'),
                  trailing: Text(_money(x['amount'])),
                ),
              ),
            if ((s['closeNote']?.toString() ?? '').isNotEmpty)
              Text('ملاحظة التسليم: ${s['closeNote']}'),
          ],
        );
      },
    ),
  );
}

Widget _entry(String label, String val) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
  child: Row(
    children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 8),
      Flexible(
        child: Text(val, style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
    ],
  ),
);

class _Checklist extends StatefulWidget {
  const _Checklist({required this.api});
  final ShopApi api;
  @override
  State<_Checklist> createState() => _ChecklistState();
}

class _ChecklistState extends State<_Checklist> {
  late Future<List<RowData>> data = load();
  Future<List<RowData>> load() async =>
      _rows(await widget.api.request('/api/shifts/count-items'));
  void reload() => setState(() {
    data = load();
  });
  Future<void> edit([RowData? item]) async {
    try {
      final menu = _rows(await widget.api.request('/api/menu'));
      if (!mounted) return;
      final result = await showDialog<RowData>(
        context: context,
        builder: (_) => _CountEditor(api: widget.api, item: item, menu: menu),
      );
      if (result != null && mounted) reload();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('إعدادات جرد الإقفال'),
      actions: [
        IconButton(
          tooltip: 'تحديث',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<RowData>>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const Text(
              'حدد على الأقل بند للدرعات ومشروب من التلاجة. المشروب بيتقارن بالمخزون، والدرعات بالعدد اللي بتحدده هنا.',
            ),
            FilledButton.icon(
              onPressed: () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('ضيف بند جرد'),
            ),
            for (final item in state.data!)
              Card(
                child: ListTile(
                  title: Text('${item['name']}'),
                  subtitle: Text(
                    item['active'] == false
                        ? 'موقوف'
                        : item['kind'] == 'fridge'
                        ? 'من مخزون المشروبات'
                        : 'المتوقع ${item['expected']}',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => edit(item),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _CountEditor extends StatefulWidget {
  const _CountEditor({
    required this.api,
    required this.item,
    required this.menu,
  });
  final ShopApi api;
  final RowData? item;
  final List<RowData> menu;
  @override
  State<_CountEditor> createState() => _CountEditorState();
}

class _CountEditorState extends State<_CountEditor> {
  late String kind = widget.item?['kind'] as String? ?? 'controller';
  late int? linked = widget.item?['menuItemId'] as int?;
  late final name = TextEditingController(
    text: widget.item?['name'] as String? ?? '',
  );
  late final expected = TextEditingController(
    text: '${widget.item?['expected'] ?? ''}',
  );
  String? error;
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    expected.dispose();
    super.dispose();
  }

  Future<void> save(bool active) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        '/api/shifts/count-items${widget.item == null ? '' : '/${widget.item!['id']}'}',
        method: widget.item == null ? 'POST' : 'PUT',
        body: {
          'active': active,
          'name': name.text.trim(),
          'kind': kind,
          'menuItemId': linked,
          'expected': _number(expected.text) is int
              ? _number(expected.text)
              : null,
        },
      );
      if (mounted) Navigator.pop(context, <String, dynamic>{'ok': true});
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = _error(e);
        });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('بند جرد'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: kind,
          items: const [
            DropdownMenuItem(value: 'controller', child: Text('درعات')),
            DropdownMenuItem(value: 'fridge', child: Text('مشروب')),
            DropdownMenuItem(value: 'other', child: Text('بند تاني')),
          ],
          onChanged: busy ? null : (v) => setState(() => kind = v!),
        ),
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'اسم البند'),
        ),
        if (kind == 'fridge')
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: widget.menu.any((x) => x['id'] == linked)
                ? linked
                : null,
            decoration: const InputDecoration(labelText: 'المشروب'),
            items: [
              for (final x in widget.menu)
                DropdownMenuItem(
                  value: x['id'] as int,
                  child: Text('${x['name']}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: busy
                ? null
                : (id) => setState(() {
                    linked = id;
                    if (name.text.isEmpty)
                      name.text =
                          '${widget.menu.firstWhere((x) => x['id'] == id)['name']}';
                  }),
          )
        else
          TextField(
            controller: expected,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'العدد المتوقع'),
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      if (widget.item != null && widget.item!['active'] != false)
        TextButton(
          onPressed: busy ? null : () => save(false),
          child: const Text('وقف البند'),
        ),
      FilledButton(
        onPressed: busy ? null : () => save(true),
        child: const Text('احفظ'),
      ),
    ],
  );
}

Future<bool> _form(
  BuildContext context,
  String title,
  List<String> labels,
  List<int> numeric,
  Future<void> Function(List<String>) save, {
  String action = 'احفظ',
  String? intro,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ShiftForm(
        title: title,
        labels: labels,
        numeric: numeric,
        save: save,
        action: action,
        intro: intro,
      ),
    ) ??
    false;

class _ShiftForm extends StatefulWidget {
  const _ShiftForm({
    required this.title,
    required this.labels,
    required this.numeric,
    required this.save,
    required this.action,
    this.intro,
  });
  final String title, action;
  final String? intro;
  final List<String> labels;
  final List<int> numeric;
  final Future<void> Function(List<String>) save;
  @override
  State<_ShiftForm> createState() => _ShiftFormState();
}

class _ShiftFormState extends State<_ShiftForm> {
  late final inputs = List.generate(
    widget.labels.length,
    (_) => TextEditingController(),
  );
  bool busy = false;
  String? error;
  @override
  void dispose() {
    for (final input in inputs) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(inputs.map((c) => c.text.trim()).toList());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          error = _error(e);
          busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.intro != null) Text(widget.intro!),
          for (var i = 0; i < inputs.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.labels[i],
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: inputs[i],
                    keyboardType: widget.numeric.contains(i)
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.text,
                    enabled: !busy,
                    decoration: const InputDecoration(isDense: true),
                  ),
                ],
              ),
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('رجوع'),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(widget.action),
        ),
      ],
    ),
  );
}
