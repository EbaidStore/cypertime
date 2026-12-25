import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/api.dart';

typedef _Json = Map<String, dynamic>;
List<_Json> _rows(Object? r) => (r as List).cast<_Json>();
String _money(Object? n) => '${(n as num?)?.toStringAsFixed(2) ?? '0.00'} ج.م';
String _error(Object e) => e is ApiError
    ? e.message
    : 'مقدرناش نكمل العملية. راجع الاتصال وحاول تاني.';
num? _number(String s) => num.tryParse(
  s.trim().replaceAll('٫', '.').split('').map((c) {
    final i = '٠١٢٣٤٥٦٧٨٩'.indexOf(c);
    final j = '۰۱۲۳۴۵۶۷۸۹'.indexOf(c);
    return i >= 0
        ? '$i'
        : j >= 0
        ? '$j'
        : c;
  }).join(),
);
String _requestId() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Future<int?> chooseCustomer(BuildContext context, ShopApi api) =>
    Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomersScreen(api: api, owner: false, pick: true),
      ),
    );

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({
    super.key,
    required this.api,
    required this.owner,
    this.pick = false,
  });
  final ShopApi api;
  final bool owner, pick;
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final query = TextEditingController();
  late Future<List<_Json>> data = _fetch();
  Future<List<_Json>> _fetch() async => _rows(
    await widget.api.request(
      '/api/customers?q=${Uri.encodeQueryComponent(query.text.trim())}',
    ),
  );
  void reload() {
    final next = _fetch();
    setState(() {
      data = next;
    });
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> create() async {
    final result = await _editCustomer(
      context,
      widget.api,
      owner: widget.owner,
    );
    if (result != null && mounted) {
      if (widget.pick)
        Navigator.pop(context, result['id'] as int);
      else
        reload();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.pick ? 'اختار عميل' : 'العملاء والعضويات'),
      actions: [
        IconButton(
          onPressed: reload,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: query,
                  onSubmitted: (_) => reload(),
                  decoration: const InputDecoration(labelText: 'اسم أو تليفون'),
                ),
              ),
              IconButton(
                onPressed: reload,
                icon: const Icon(Icons.search),
                tooltip: 'ابحث',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: create,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('ضيف عميل'),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<_Json>>(
            future: data,
            builder: (context, state) {
              if (state.connectionState != ConnectionState.done)
                return const Center(child: CircularProgressIndicator());
              if (state.hasError)
                return Center(child: Text(_error(state.error!)));
              final rows = state.data!;
              if (rows.isEmpty)
                return const Center(child: Text('مفيش عملاء مطابقين.'));
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final x = rows[i];
                  return Card(
                    child: ListTile(
                      title: Text('${x['name']}'),
                      subtitle: Text(
                        'رصيد ${_money(x['balance'])} · آجل ${_money(x['debt'])}',
                      ),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () async {
                        if (widget.pick) {
                          Navigator.pop(context, x['id'] as int);
                          return;
                        }
                        await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => _CustomerDetail(
                              api: widget.api,
                              owner: widget.owner,
                              id: x['id'] as int,
                            ),
                          ),
                        );
                        if (mounted) reload();
                      },
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _CustomerDetail extends StatefulWidget {
  const _CustomerDetail({
    required this.api,
    required this.id,
    required this.owner,
  });
  final ShopApi api;
  final int id;
  final bool owner;
  @override
  State<_CustomerDetail> createState() => _CustomerDetailState();
}

class _CustomerDetailState extends State<_CustomerDetail> {
  String get path => '/api/customers/${widget.id}';
  late Future<_Json> data = _fetch();
  Future<_Json> _fetch() async => (await widget.api.request(path)) as _Json;
  void reload() {
    final next = _fetch();
    setState(() {
      data = next;
    });
  }

  Future<void> movement(String kind, {_Json? invoice}) async {
    final id = _requestId();
    final title = switch (kind) {
      'hours' => 'ضيف باقة وقت',
      'settle' => 'حصّل من الآجل',
      _ => 'اشحن الرصيد',
    };
    final result = await showDialog<_Json>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CustomerForm(
        title: title,
        labels: [
          'المبلغ المقبوض (ج.م)',
          if (kind == 'hours') 'الدقايق في الباقة',
        ],
        payment: true,
        fields: [
          if (invoice != null)
            '${invoice['number']} · باقي ${_money(invoice['remaining'])}',
        ],
        submit: (values, method) async {
          final amount = _number(values[0]);
          final minutes = kind == 'hours' ? _number(values[1]) : null;
          if (amount == null ||
              !amount.isFinite ||
              amount < 0 ||
              (kind != 'hours' && amount == 0) ||
              (kind == 'hours' && (minutes is! int || minutes < 1)))
            throw const ApiError(400, 'راجع المبلغ وعدد الدقايق.');
          return (await widget.api.request(
            '$path/moves',
            body: {
              'requestId': id,
              'kind': kind,
              'amount': amount,
              'minutes': minutes,
              'invoiceId': invoice?['id'],
              'method': method,
            },
          )) as _Json;
        },
      ),
    );
    if (result != null && mounted) reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('حساب العميل'),
      actions: [
        IconButton(
          onPressed: reload,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: FutureBuilder<_Json>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        final x = state.data!;
        final customer = x['customer'] as _Json;
        final debts = _rows(x['deferred']);
        final moves = _rows(x['moves']);
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '${customer['name']}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (customer['phone'] != null) Text('${customer['phone']}'),
            Card(
              child: Column(
                children: [
                  _entry('رصيد مدفوع', _money(customer['balance'])),
                  _entry(
                    'رصيد وقت',
                    '${(customer['prepaidMinutes'] as num).toStringAsFixed(1)} دقيقة',
                  ),
                  _entry('آجل عليه', _money(customer['debt'])),
                  _entry('حد الآجل', _money(customer['creditLimit'])),
                  _entry('نقط الولاء', '${customer['points']}'),
                ],
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton(
                  onPressed: () => movement('topup'),
                  child: const Text('اشحن الرصيد'),
                ),
                if (widget.owner)
                  OutlinedButton(
                    onPressed: () => movement('hours'),
                    child: const Text('ضيف باقة وقت'),
                  ),
                if (widget.owner)
                  OutlinedButton(
                    onPressed: () async {
                      final r = await _editCustomer(
                        context,
                        widget.api,
                        owner: true,
                        existing: customer,
                      );
                      if (r != null && mounted) reload();
                    },
                    child: const Text('تعديل العميل'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'الفواتير الآجلة',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (debts.isEmpty) const Text('مفيش فواتير لسه عليها فلوس.'),
            for (final invoice in debts)
              Card(
                child: ListTile(
                  title: Text('${invoice['number']}'),
                  subtitle: Text('باقي ${_money(invoice['remaining'])}'),
                  trailing: TextButton(
                    onPressed: () => movement('settle', invoice: invoice),
                    child: const Text('حصّل'),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Text('آخر الحركات', style: Theme.of(context).textTheme.titleMedium),
            for (final move in moves)
              Card(
                child: ListTile(
                  title: Text(switch (move['kind']) {
                    'topup' => 'شحن رصيد',
                    'hours' => 'باقة وقت',
                    'settle' => 'تحصيل آجل',
                    'deferred' => 'فاتورة آجلة',
                    _ => 'فاتورة',
                  }),
                  subtitle: Text('${move['by']}'),
                  trailing: Text(_money(move['amount'])),
                ),
              ),
          ],
        );
      },
    ),
  );
}

Widget _entry(String a, String b) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  child: Row(
    children: [
      Expanded(child: Text(a)),
      Text(b, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  ),
);

Future<_Json?> _editCustomer(
  BuildContext context,
  ShopApi api, {
  required bool owner,
  _Json? existing,
}) => showDialog<_Json>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CustomerForm(
    title: existing == null ? 'عميل جديد' : 'تعديل العميل',
    labels: ['اسم العميل', 'التليفون (اختياري)', if (owner) 'حد الآجل (ج.م)'],
    seed: [
      existing?['name']?.toString() ?? '',
      existing?['phone']?.toString() ?? '',
      if (owner) existing?['creditLimit']?.toString() ?? '0',
    ],
    submit: (values, _) async {
      final limit = owner ? _number(values[2]) : 0;
      if (values[0].isEmpty || limit == null || !limit.isFinite || limit < 0)
        throw const ApiError(400, 'راجع اسم العميل وحد الآجل.');
      return (await api.request(
        existing == null
            ? '/api/customers'
            : '/api/customers/${existing['id']}',
        method: existing == null ? 'POST' : 'PUT',
        body: {'name': values[0], 'phone': values[1], 'creditLimit': limit},
      )) as _Json;
    },
  ),
);

class _CustomerForm extends StatefulWidget {
  const _CustomerForm({
    required this.title,
    required this.labels,
    required this.submit,
    this.seed = const [],
    this.fields = const [],
    this.payment = false,
  });
  final String title;
  final List<String> labels, seed, fields;
  final bool payment;
  final Future<_Json> Function(List<String>, String) submit;
  @override
  State<_CustomerForm> createState() => _CustomerFormState();
}

class _CustomerFormState extends State<_CustomerForm> {
  late final inputs = List.generate(
    widget.labels.length,
    (i) => TextEditingController(
      text: i < widget.seed.length ? widget.seed[i] : '',
    ),
  );
  bool busy = false;
  String method = 'cash';
  String? error;
  @override
  void dispose() {
    for (final i in inputs) {
      i.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.submit(
        inputs.map((t) => t.text.trim()).toList(),
        method,
      );
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = _error(e);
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in widget.fields) Text(line),
          for (var i = 0; i < inputs.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.labels[i]),
                  TextField(
                    controller: inputs[i],
                    enabled: !busy,
                    keyboardType: widget.payment || i == 2
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : i == 1
                        ? TextInputType.phone
                        : TextInputType.text,
                    decoration: const InputDecoration(isDense: true),
                  ),
                ],
              ),
            ),
          if (widget.payment)
            DropdownButtonFormField<String>(
              initialValue: method,
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('نقدي')),
                DropdownMenuItem(value: 'wallet', child: Text('محفظة')),
              ],
              onChanged: busy ? null : (v) => setState(() => method = v!),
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
        FilledButton(onPressed: busy ? null : save, child: const Text('احفظ')),
      ],
    ),
  );
}
