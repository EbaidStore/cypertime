// Stock: items, low stock, purchases, moves, suppliers.
part of '../../main.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({
    required this.api,
    required this.canEdit,
    this.canManage = false,
    super.key,
  });
  final ShopApi api;
  final bool canEdit;
  final bool canManage;
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: widget.canManage ? 4 : 1,
    vsync: this,
  );
  List<Map<String, dynamic>>? items;
  String? error;
  int purchasesKey = 0;
  int movesKey = 0;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/menu') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          items = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل المخزون.',
        );
      }
    }
  }

  Future<void> openSheet({Map<String, dynamic>? item}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => StockItemSheet(api: widget.api, item: item),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> openSuppliers() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SuppliersScreen(api: widget.api)),
    );
    if (mounted) await load();
  }

  Future<void> openTake() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => StockTakeScreen(api: widget.api)),
    );
    if (done == true && mounted) await load();
  }

  Future<void> openPurchase() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => PurchaseSheet(api: widget.api, items: items ?? const []),
    );
    if (saved == true && mounted) {
      await load();
      setState(() {
        purchasesKey++;
        movesKey++;
      });
    }
  }

  Future<void> openReturn(Map<String, dynamic> item) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => ReturnSheet(api: widget.api, item: item),
    );
    if (saved == true && mounted) {
      await load();
      setState(() => movesKey++);
    }
  }

  String egp(Object? value) =>
      '${(value as num?)?.toStringAsFixed(2) ?? "—"} ج.م';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = items ?? <Map<String, dynamic>>[];
    final low = rows.where((row) => row['low'] == true).length;
    final tab = _tabs.index;
    return Scaffold(
      appBar: AppBar(
        title: const Text('المخزون'),
        actions: [
          if (widget.canManage)
            IconButton(
              onPressed: openSuppliers,
              icon: const Icon(Icons.local_shipping_outlined),
              tooltip: 'الموردين',
            ),
          if (widget.canManage)
            IconButton(
              onPressed: openTake,
              icon: const Icon(Icons.fact_check_outlined),
              tooltip: 'جرد',
            ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            const Tab(text: 'الأصناف'),
            if (widget.canManage) ...const [
              Tab(text: 'النواقص'),
              Tab(text: 'التوريدات'),
              Tab(text: 'الحركة'),
            ],
          ],
        ),
      ),
      floatingActionButton: tab == 0 && widget.canEdit
          ? FloatingActionButton.extended(
              onPressed: () => openSheet(),
              icon: const Icon(Icons.add),
              label: const Text('إضافة صنف'),
            )
          : tab == 2 && widget.canManage
          ? FloatingActionButton.extended(
              onPressed: openPurchase,
              icon: const Icon(Icons.download_outlined),
              label: const Text('استلام توريد'),
            )
          : null,
      body: SafeArea(
        child: error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(error!),
                ),
              )
            : items == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabs,
                children: [
                  _itemsTab(rows, colors, low),
                  if (widget.canManage) ...[
                    LowStockTab(
                      api: widget.api,
                      canEdit: widget.canEdit,
                      onPurchase: openPurchase,
                    ),
                    PurchasesTab(api: widget.api, refreshKey: purchasesKey),
                    MovesTab(api: widget.api, refreshKey: movesKey),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _itemsTab(
    List<Map<String, dynamic>> rows,
    ColorScheme colors,
    int low,
  ) {
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
        children: [
          Row(
            children: [
              Expanded(
                child: stat(
                  colors,
                  Icons.inventory_2_outlined,
                  '${rows.length}',
                  'صنف في المخزون',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: stat(
                  colors,
                  Icons.warning_amber_outlined,
                  '$low',
                  'صنف مخزونه قرب يخلص',
                  tone: 2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            widget.canEdit
                ? 'أي تعديل هنا بيتحفظ على السيرفر وبيظهر على كل الموبايلات. استلام توريد أو جرد بيتسجل في سجل الحركة.'
                : 'حساب الاستاف بيشوف المخزون بس، التعديل لصاحب المحل.',
            style: const TextStyle(fontSize: 11),
          ),
          const SizedBox(height: 10),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  onTap: widget.canEdit ? () => openSheet(item: row) : null,
                  leading: itemThumb(colors, row['image'], row['emoji']),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          row['name']?.toString() ?? 'صنف',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (row['low'] == true)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 6),
                          child: pill(colors, 'قرب يخلص', 2, dense: true),
                        ),
                    ],
                  ),
                  subtitle: Text('المخزون: ${row['stock'] ?? "—"}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        egp(row['price']),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (widget.canManage || widget.canEdit)
                        PopupMenuButton<String>(
                          tooltip: 'خيارات',
                          onSelected: (value) {
                            if (value == 'edit') openSheet(item: row);
                            if (value == 'return') openReturn(row);
                          },
                          itemBuilder: (_) => [
                            if (widget.canEdit)
                              const PopupMenuItem(
                                value: 'edit',
                                child: Text('تعديل السعر والكمية'),
                              ),
                            if (widget.canManage)
                              const PopupMenuItem(
                                value: 'return',
                                child: Text('مرتجع للمورد'),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LowStockTab extends StatefulWidget {
  const LowStockTab({
    required this.api,
    required this.canEdit,
    required this.onPurchase,
    super.key,
  });
  final ShopApi api;
  final bool canEdit;
  final Future<void> Function() onPurchase;
  @override
  State<LowStockTab> createState() => _LowStockTabState();
}

class _LowStockTabState extends State<LowStockTab> {
  Map<String, dynamic>? data;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final res = await widget.api.request('/api/stock/low');
      if (mounted) {
        setState(() {
          data = res is Map<String, dynamic> ? res : null;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل النواقص.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (error != null) {
      return Center(
        child: Padding(padding: const EdgeInsets.all(20), child: Text(error!)),
      );
    }
    if (data == null) return const Center(child: CircularProgressIndicator());
    final items = (data!['items'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final out = (data!['outOfStock'] as num?)?.toInt() ?? 0;
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
        children: [
          Row(
            children: [
              Expanded(
                child: stat(
                  colors,
                  Icons.warning_amber_outlined,
                  '${data!['count'] ?? items.length}',
                  'صنف محتاج توريد',
                  tone: 2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: stat(
                  colors,
                  Icons.remove_shopping_cart_outlined,
                  '$out',
                  'خلص خالص',
                  tone: 3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (items.isEmpty)
            const Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('كل الأصناف مخزونها كويس'),
                subtitle: Text('مفيش صنف وصل لحد التنبيه'),
              ),
            ),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: iconChip(
                    colors,
                    (item['stock'] as num?)?.toInt() == 0
                        ? Icons.error_outline
                        : Icons.inventory_outlined,
                    tone: (item['stock'] as num?)?.toInt() == 0 ? 3 : 2,
                  ),
                  title: Text(item['name']?.toString() ?? 'صنف'),
                  subtitle: Text(
                    'باقي ${item['stock'] ?? 0} · التنبيه عند ${item['lowStockAt'] ?? 0}',
                  ),
                  trailing: widget.canEdit
                      ? TextButton(
                          onPressed: widget.onPurchase,
                          child: const Text('توريد'),
                        )
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class PurchasesTab extends StatefulWidget {
  const PurchasesTab({required this.api, required this.refreshKey, super.key});
  final ShopApi api;
  final int refreshKey;
  @override
  State<PurchasesTab> createState() => _PurchasesTabState();
}

class _PurchasesTabState extends State<PurchasesTab> {
  List<Map<String, dynamic>>? rows;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(PurchasesTab old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey) load();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/stock/purchases') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          rows = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل التوريدات.',
        );
      }
    }
  }

  String egp(Object? value) =>
      '${(value as num?)?.toStringAsFixed(2) ?? "—"} ج.م';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (error != null) {
      return Center(
        child: Padding(padding: const EdgeInsets.all(20), child: Text(error!)),
      );
    }
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows!.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'مفيش توريدات متسجلة. اضغط "استلام توريد" لما البضاعة توصل.',
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
        itemCount: rows!.length,
        itemBuilder: (context, index) {
          final row = rows![index];
          final lines = (row['lines'] as List? ?? const [])
              .cast<Map<String, dynamic>>();
          final due = (row['due'] as num?)?.toDouble() ?? 0;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              margin: EdgeInsets.zero,
              child: ExpansionTile(
                shape: const Border(),
                leading: iconChip(colors, Icons.local_shipping_outlined),
                title: Text(row['supplier']?.toString() ?? 'مورد'),
                subtitle: Text(
                  '${lines.length} صنف · ${egp(row['total'])}'
                  '${due > 0 ? ' · باقي ${egp(due)}' : ' · مدفوع'}',
                ),
                trailing: pill(
                  colors,
                  due > 0 ? 'عليه فلوس' : 'مسدد',
                  due > 0 ? 2 : 0,
                  dense: true,
                ),
                children: [
                  for (final line in lines)
                    ListTile(
                      dense: true,
                      title: Text(line['name']?.toString() ?? 'صنف'),
                      subtitle: Text(
                        '${line['qty']} × ${egp(line['unitCost'])}',
                      ),
                      trailing: Text(
                        egp(line['total']),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ListTile(
                    dense: true,
                    title: Text(
                      '${row['at'] ?? ''} · سجلها ${row['by'] ?? ''}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class MovesTab extends StatefulWidget {
  const MovesTab({required this.api, required this.refreshKey, super.key});
  final ShopApi api;
  final int refreshKey;
  @override
  State<MovesTab> createState() => _MovesTabState();
}

class _MovesTabState extends State<MovesTab> {
  List<Map<String, dynamic>>? rows;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(MovesTab old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey) load();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/stock/moves') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          rows = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الحركة.',
        );
      }
    }
  }

  static const kindLabel = {
    'purchase': 'توريد',
    'sale': 'بيع',
    'return': 'مرتجع',
    'stocktake': 'جرد',
    'adjust': 'تعديل',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (error != null) {
      return Center(
        child: Padding(padding: const EdgeInsets.all(20), child: Text(error!)),
      );
    }
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows!.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('مفيش حركة على المخزون لسه.'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
        itemCount: rows!.length,
        itemBuilder: (context, index) {
          final row = rows![index];
          final qty = (row['qty'] as num?)?.toInt() ?? 0;
          final kind = row['kind']?.toString() ?? 'adjust';
          final note = row['note']?.toString() ?? '';
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                leading: iconChip(
                  colors,
                  qty >= 0
                      ? Icons.add_circle_outline
                      : Icons.remove_circle_outline,
                  tone: qty >= 0 ? 0 : 3,
                  size: 26,
                ),
                title: Text(row['name']?.toString() ?? 'صنف'),
                subtitle: Text(
                  '${kindLabel[kind] ?? kind} · ${row['at'] ?? ''}'
                  '${note.isEmpty ? '' : ' · $note'}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Text(
                  '${qty >= 0 ? '+' : ''}$qty',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: qty >= 0 ? colors.primary : colors.error,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  List<Map<String, dynamic>>? rows;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/stock/suppliers') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          rows = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الموردين.',
        );
      }
    }
  }

  Future<void> openSheet({Map<String, dynamic>? supplier}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => SupplierSheet(api: widget.api, supplier: supplier),
    );
    if (saved == true && mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الموردين')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openSheet(),
        icon: const Icon(Icons.add),
        label: const Text('مورد جديد'),
      ),
      body: SafeArea(
        child: error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(error!),
                ),
              )
            : rows == null
            ? const Center(child: CircularProgressIndicator())
            : rows!.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'ضيف الموردين اللي بتشتري منهم عشان التوريد يبقى أسهل.',
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: load,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
                  itemCount: rows!.length,
                  itemBuilder: (context, index) {
                    final row = rows![index];
                    final bits = [
                      if ((row['phone']?.toString() ?? '').isNotEmpty)
                        row['phone'].toString(),
                      if ((row['notes']?.toString() ?? '').isNotEmpty)
                        row['notes'].toString(),
                    ];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: ListTile(
                          onTap: () => openSheet(supplier: row),
                          leading: iconChip(
                            colors,
                            Icons.local_shipping_outlined,
                          ),
                          title: Text(row['name']?.toString() ?? 'مورد'),
                          subtitle: Text(bits.join(' · ')),
                          trailing: row['active'] == false
                              ? pill(colors, 'موقوف', 3, dense: true)
                              : const Icon(Icons.edit_outlined, size: 18),
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}

class SupplierSheet extends StatefulWidget {
  const SupplierSheet({required this.api, this.supplier, super.key});
  final ShopApi api;
  final Map<String, dynamic>? supplier;
  @override
  State<SupplierSheet> createState() => _SupplierSheetState();
}

class _SupplierSheetState extends State<SupplierSheet> {
  late final name = TextEditingController(
    text: widget.supplier?['name']?.toString() ?? '',
  );
  late final phone = TextEditingController(
    text: widget.supplier?['phone']?.toString() ?? '',
  );
  late final notes = TextEditingController(
    text: widget.supplier?['notes']?.toString() ?? '',
  );
  bool busy = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    notes.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'اكتب اسم المورد');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final body = {
        'name': name.text.trim(),
        'phone': phone.text.trim(),
        'notes': notes.text.trim(),
      };
      if (widget.supplier == null) {
        await widget.api.request('/api/stock/suppliers', body: body);
      } else {
        await widget.api.request(
          '/api/stock/suppliers/${widget.supplier!['id']}',
          method: 'PUT',
          body: body,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نحفظ المورد.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                widget.supplier == null ? 'مورد جديد' : 'تعديل المورد',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'اسم المورد'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'تليفون'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notes,
                decoration: const InputDecoration(labelText: 'ملاحظات'),
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(
                  error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'بيتحفظ…' : 'حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StockItemSheet extends StatefulWidget {
  const StockItemSheet({required this.api, this.item, super.key});
  final ShopApi api;
  final Map<String, dynamic>? item;
  @override
  State<StockItemSheet> createState() => _StockItemSheetState();
}

class _StockItemSheetState extends State<StockItemSheet> {
  late final TextEditingController name;
  late final TextEditingController price;
  late final TextEditingController stock;
  String? error;
  bool busy = false;
  String? image; // base64 of the product photo
  bool imageChanged = false;
  bool get editing => widget.item != null;

  @override
  void initState() {
    super.initState();
    final row = widget.item;
    name = TextEditingController(text: row?['name']?.toString() ?? '');
    price = TextEditingController(text: egpNumber(row?['price']));
    stock = TextEditingController(text: row?['stock']?.toString() ?? '');
    image = row?['image']?.toString();
  }

  Future<void> pickImage() async {
    try {
      final res = await FilePicker.pickFiles(type: FileType.image);
      if (res.isEmpty) return;
      final bytes = await res.single.readAsBytes();
      final b64 = base64Encode(bytes);
      if (mounted) {
        setState(() {
          image = b64;
          imageChanged = true;
        });
      }
    } on Object {
      if (mounted) setState(() => error = 'مقدرناش نفتح الصورة');
    }
  }

  @override
  void dispose() {
    name.dispose();
    price.dispose();
    stock.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final itemName = name.text.trim();
    final priceValue = parseMoneyInput(price.text,max:10000);
    final stockValue = int.tryParse(asciiDigits(stock.text).trim());
    String? problem;
    if (itemName.isEmpty) {
      problem = 'اكتب اسم الصنف';
    } else if (priceValue == null || priceValue <= 0) {
      problem = 'السعر لازم يكون رقم أكبر من صفر';
    } else if (stockValue == null || stockValue < 0 || stockValue > 1000000) {
      problem = 'الكمية لازم تكون رقم صحيح صفر أو أكتر';
    }
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (editing) {
        await widget.api.request(
          '/api/menu/${widget.item!['id']}',
          body: {
            'name': itemName,
            'price': priceValue,
            if (stockValue != widget.item!['stock']) ...{
              'stock': stockValue,
              'expectedStock': widget.item!['stock'],
            },
            if (imageChanged) 'image': image ?? '',
          },
          method: 'PUT',
        );
      } else {
        await widget.api.request(
          '/api/menu',
          body: {
            'name': itemName,
            'price': priceValue,
            'stock': stockValue,
            if (image != null) 'image': image,
          },
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نحفظ الصنف';
        });
      }
    }
  }

  Future<void> remove() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الصنف'),
        content: Text('تشيل ${widget.item?['name']} من القائمة؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('احذف'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await widget.api.request(
        '/api/menu/${widget.item!['id']}',
        method: 'DELETE',
      );
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحذف الصنف',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (errorInk, errorBg) = tints(colors, 3);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  iconChip(
                    colors,
                    editing ? Icons.edit_outlined : Icons.add,
                    size: 34,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      editing ? 'تعديل الصنف' : 'إضافة صنف',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (editing)
                    IconButton(
                      onPressed: busy ? null : remove,
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'حذف الصنف',
                    ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close),
                    tooltip: 'إغلاق',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(
                child: Column(
                  children: [
                    InkWell(
                      onTap: busy ? null : pickImage,
                      borderRadius: BorderRadius.circular(18),
                      child: Stack(
                        children: [
                          itemThumb(
                            colors,
                            image,
                            widget.item?['emoji'],
                            size: 96,
                          ),
                          Positioned.directional(
                            textDirection: Directionality.of(context),
                            bottom: 0,
                            end: 0,
                            child: Container(
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color:
                                      Theme.of(context).cardTheme.color ??
                                      colors.surface,
                                  width: 2,
                                ),
                              ),
                              child: Icon(
                                Icons.photo_camera,
                                size: 15,
                                color: colors.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: busy ? null : pickImage,
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: Text(
                        (image != null && image!.isNotEmpty)
                            ? 'غيّر الصورة'
                            : 'أضف صورة',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: name,
                enabled: !busy,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'اسم الصنف',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'السعر (ج.م)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: stock,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'الكمية',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: errorBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: errorInk,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('إلغاء'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy ? null : save,
                      child: Text(busy ? 'بنحفظ…' : 'حفظ'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
