// Purchase invoices, returns and stock take.
part of '../../main.dart';

class PurchaseSheet extends StatefulWidget {
  const PurchaseSheet({required this.api, required this.items, super.key});
  final ShopApi api;
  final List<Map<String, dynamic>> items;
  @override
  State<PurchaseSheet> createState() => _PurchaseSheetState();
}

class _PurchaseSheetState extends State<PurchaseSheet> {
  final requestId = OfflineQueue().newRequestId();
  List<Map<String, dynamic>> suppliers = const [];
  int? supplierId;
  final invoiceNo = TextEditingController();
  final paid = TextEditingController();
  final note = TextEditingController();
  final lines = <Map<String, dynamic>>[];
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    loadSuppliers();
  }

  @override
  void dispose() {
    for (final line in lines) {
      (line['qtyText'] as TextEditingController).dispose();
      (line['costText'] as TextEditingController).dispose();
    }
    invoiceNo.dispose();
    paid.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> loadSuppliers() async {
    try {
      final res = (await widget.api.request('/api/stock/suppliers') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) setState(() => suppliers = res);
    } on Object {
      // suppliers are optional; a cash purchase still works
    }
  }

  String egp(Object? value) =>
      '${(value as num?)?.toStringAsFixed(2) ?? "0.00"} ج.م';

  double get total => lines.fold<double>(
    0,
    (sum, line) => sum + (line['qty'] as int) * (line['unitCost'] as double),
  );

  Future<void> addLine() async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 10),
            child: Text(
              'اختار الصنف اللي وصل',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ),
          for (final item in widget.items)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                title: Text(item['name']?.toString() ?? 'صنف'),
                subtitle: Text('المخزون الحالي: ${item['stock'] ?? 0}'),
                onTap: () => Navigator.of(context).pop(item),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      lines.add({
        'menuItemId': picked['id'],
        'name': picked['name']?.toString() ?? 'صنف',
        'qty': 1,
        'unitCost': 0.0,
        'costText': TextEditingController(text: '0'),
        'qtyText': TextEditingController(text: '1'),
      });
    });
  }

  Future<void> save() async {
    if (busy) return;
    if (lines.isEmpty) {
      setState(() => error = 'ضيف صنف واحد على الأقل');
      return;
    }
    for(final line in lines) {
      final count = int.tryParse(asciiDigits((line['qtyText'] as TextEditingController).text.trim()));
      final cost = parseMoneyInput((line['costText'] as TextEditingController).text,max:10000);
      if (count==null || count<1 || count>100000 || cost==null) {
        setState(()=>error='راجع الكمية وسعر الوحدة في ${line['name']}');
        return;
      }
      line['qty']=count;
      line['unitCost']=cost;
    }
    final payment = parseMoneyInput(paid.text);
    if (paid.text.trim().isNotEmpty && (payment==null || (payment*100).round() > (total*100).round())) {
      setState(()=>error='المدفوع لازم يكون مبلغ صحيح بين صفر وإجمالي الشراء');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        '/api/stock/purchases',
        body: {
          'supplierId': supplierId,
          'requestId': requestId,
          'invoiceNo': invoiceNo.text.trim(),
          'note': note.text.trim(),
          'paid': payment,
          'lines': [
            for (final line in lines)
              {
                'menuItemId': line['menuItemId'],
                'qty': line['qty'],
                'unitCost': line['unitCost'],
              },
          ],
        },
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نسجل التوريد.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'استلام توريد',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              const Text(
                'الكميات اللي هتسجلها هنا بتزيد المخزون وبتتحفظ في سجل الحركة.',
                style: TextStyle(fontSize: 11),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                initialValue: supplierId,
                decoration: const InputDecoration(labelText: 'المورد'),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('مورد نقدي'),
                  ),
                  for (final supplier in suppliers)
                    DropdownMenuItem<int?>(
                      value: (supplier['id'] as num).toInt(),
                      child: Text(supplier['name']?.toString() ?? 'مورد'),
                    ),
                ],
                onChanged: (value) => setState(() => supplierId = value),
              ),
              const SizedBox(height: 10),
              for (final line in lines)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                line['name']?.toString() ?? 'صنف',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () =>
                                  setState(() => lines.remove(line)),
                              icon: const Icon(Icons.close, size: 18),
                              tooltip: 'شيل الصنف',
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller:
                                    line['qtyText'] as TextEditingController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'الكمية',
                                ),
                                onChanged: (value) => setState(() {
                                  line['qty'] = int.tryParse(asciiDigits(value.trim())) ?? 0;
                                }),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller:
                                    line['costText'] as TextEditingController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'سعر الوحدة',
                                ),
                                onChanged: (value) => setState(() {
                                  line['unitCost'] =
                                      parseMoneyInput(value,max:10000) ?? 0.0;
                                }),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: addLine,
                icon: const Icon(Icons.add),
                label: const Text('أضف صنف'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: invoiceNo,
                      decoration: const InputDecoration(
                        labelText: 'رقم الفاتورة (اختياري)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: paid,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'دفعت كام'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: note,
                decoration: const InputDecoration(labelText: 'ملاحظات'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'الإجمالي ${egp(total)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  if (paid.text.trim().isEmpty && lines.isNotEmpty)
                    Text(
                      'لو سبت المدفوع فاضي، بنعتبره مسدد',
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(color: colors.error, fontSize: 12),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'بيتحفظ…' : 'سجّل التوريد'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReturnSheet extends StatefulWidget {
  const ReturnSheet({required this.api, required this.item, super.key});
  final ShopApi api;
  final Map<String, dynamic> item;
  @override
  State<ReturnSheet> createState() => _ReturnSheetState();
}

class _ReturnSheetState extends State<ReturnSheet> {
  final requestId = OfflineQueue().newRequestId();
  final qty = TextEditingController(text: '1');
  final amount = TextEditingController();
  final reason = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    qty.dispose();
    amount.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final count = int.tryParse(asciiDigits(qty.text.trim())) ?? 0;
    final refund = amount.text.trim().isEmpty ? 0.0 : parseMoneyInput(amount.text);
    if(refund == null) {
      setState(()=>error='اكتب مبلغ المرتجع بشكل صحيح');
      return;
    }
    if (count <= 0 || count>100000) {
      setState(() => error = 'اكتب كمية صحيحة');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        '/api/stock/returns',
        body: {
          'menuItemId': widget.item['id'],
          'qty': count,
          'amount': refund,
          'requestId': requestId,
          'reason': reason.text.trim(),
        },
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نسجل المرتجع.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'مرتجع · ${widget.item['name'] ?? 'صنف'}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'المخزون الحالي ${widget.item['stock'] ?? 0}. المرتجع بيقلل المخزون وبيتسجل باسمك.',
                style: const TextStyle(fontSize: 11),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qty,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الكمية'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'المبلغ المرتجع',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: reason,
                decoration: const InputDecoration(
                  labelText: 'السبب (تالف، تاريخ قديم…)',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(color: colors.error, fontSize: 12),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'بيتحفظ…' : 'سجّل المرتجع'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StockTakeScreen extends StatefulWidget {
  const StockTakeScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<StockTakeScreen> createState() => _StockTakeScreenState();
}

class _StockTakeScreenState extends State<StockTakeScreen> {
  List<Map<String, dynamic>>? items;
  final counted = <int, TextEditingController>{};
  final note = TextEditingController();
  final search = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in counted.values) {
      c.dispose();
    }
    note.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/menu') as List)
          .cast<Map<String, dynamic>>();
      for (final row in res) {
        final id = (row['id'] as num).toInt();
        counted[id] = TextEditingController(
          text: '${(row['stock'] as num?)?.toInt() ?? 0}',
        );
      }
      if (mounted) setState(() => items = res);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الأصناف.',
        );
      }
    }
  }

  int changedCount() {
    var count = 0;
    for (final row in items ?? const <Map<String, dynamic>>[]) {
      final id = (row['id'] as num).toInt();
      final system = (row['stock'] as num?)?.toInt() ?? 0;
      final value = int.tryParse(asciiDigits(counted[id]?.text.trim() ?? ''));
      if (value != null && value != system) count++;
    }
    return count;
  }

  Future<void> save() async {
    final lines = <Map<String, dynamic>>[];
    for (final row in items ?? const <Map<String, dynamic>>[]) {
      final id = (row['id'] as num).toInt();
      final system = (row['stock'] as num?)?.toInt() ?? 0;
      final value = int.tryParse(asciiDigits(counted[id]?.text.trim() ?? ''));
      if(value==null || value<0 || value>1000000) {
        setState(()=>error='راجع الكمية المعدودة لصنف ${row['name']}');
        return;
      }
      if(value == system) continue;
      lines.add({'menuItemId': id, 'countedQty': value, 'expectedQty': system});
    }
    if (lines.isEmpty) {
      setState(() => error = 'مفيش فرق في أي صنف، مش محتاج تسجل جرد');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        '/api/stock/takes',
        body: {'note': note.text.trim(), 'lines': lines},
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نحفظ الجرد.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = items ?? const <Map<String, dynamic>>[];
    final term = search.text.trim();
    final shown = term.isEmpty
        ? rows
        : rows
              .where((row) => (row['name']?.toString() ?? '').contains(term))
              .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('جرد المخزون'),
        actions: [
          TextButton(
            onPressed: busy || items == null ? null : save,
            child: Text(changedCount() > 0 ? 'حفظ (${changedCount()})' : 'حفظ'),
          ),
        ],
      ),
      body: SafeArea(
        child: error != null && items == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(error!),
                ),
              )
            : items == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                children: [
                  const Text(
                    'اكتب العدد اللي عدّيته على الرف. الفرق بيتسجل في سجل الحركة باسمك.',
                    style: TextStyle(fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'دور على صنف',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final row in shown)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row['name']?.toString() ?? 'صنف',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    'في السيستم ${row['stock'] ?? 0}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 78,
                              child: TextField(
                                controller: counted[(row['id'] as num).toInt()],
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'العدد',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: note,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظة على الجرد (اختياري)',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(color: colors.error, fontSize: 12),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
