// Invoices and records.
part of '../../main.dart';

class RecordsScreen extends StatefulWidget {
  const RecordsScreen({required this.api, required this.invoices, super.key});
  final ShopApi api;
  final bool invoices;
  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  late final Future<List<Map<String, dynamic>>> rows;

  @override
  void initState() {
    super.initState();
    rows = widget.api
        .request(widget.invoices ? '/api/invoices?limit=20' : '/api/menu')
        .then((r) => (r as List).cast<Map<String, dynamic>>());
  }

  String egp(Object? value) =>
      '${(value as num?)?.toStringAsFixed(2) ?? "—"} ج.م';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.invoices ? 'آخر الفواتير' : 'المشروبات والمخزون'),
    ),
    body: SafeArea(
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: rows,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError)
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  snapshot.error is ApiError
                      ? (snapshot.error as ApiError).message
                      : 'مقدرناش نحمّل القائمة من السيرفر.',
                ),
              ),
            );
          final data = snapshot.data ?? [];
          if (data.isEmpty)
            return Center(
              child: Text(
                widget.invoices ? 'مفيش فواتير لسه' : 'مفيش أصناف لسه',
              ),
            );
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('نسخة للعرض، اتجابت وقت فتح الشاشة.'),
              ),
              for (final row in data)
                Card(
                  child: widget.invoices
                      ? ExpansionTile(
                          leading: iconChip(
                            Theme.of(context).colorScheme,
                            Icons.receipt_long_outlined,
                          ),
                          title: Text(row['number']?.toString() ?? 'فاتورة'),
                          subtitle: Text(egp(row['total'])),
                          children: [
                            for (final line in (row['lines'] as List? ?? []))
                              if (line is Map)
                                ListTile(
                                  dense: true,
                                  title: Text(
                                    line['description']?.toString() ?? '',
                                  ),
                                  trailing: Text(egp(line['total'])),
                                ),
                          ],
                        )
                      : ListTile(
                          leading: iconChip(
                            Theme.of(context).colorScheme,
                            Icons.local_cafe_outlined,
                          ),
                          title: Text(row['name']?.toString() ?? 'صنف'),
                          subtitle: Text('المخزون: ${row['stock'] ?? "—"}'),
                          trailing: Text(egp(row['price'])),
                        ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
