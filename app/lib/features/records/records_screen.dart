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
  late Future<List<Map<String, dynamic>>> rows;
  final List<int> history=[];
  int? beforeId;
  String search = '';
  Future<void> findInvoices() async {
    final value = await showDialog<String>(context:context,builder:(ctx) {
      var term = search;
      return AlertDialog(
        title: const Text('بحث في كل الفواتير'),
        content: TextFormField(initialValue:search,autofocus:true,maxLength:80,
          decoration:const InputDecoration(hintText:'صنف، جهاز أو رقم فاتورة'),
          onChanged:(v)=>term=v, onFieldSubmitted:(v)=>Navigator.pop(ctx,v)),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,''),child:const Text('مسح الفلتر')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,term),child:const Text('بحث')),
        ]);
    });
    if (value==null || !mounted) return;
    search=value.trim(); history.clear(); beforeId=null; refresh();
  }
  bool get pageMode=>widget.invoices;

  @override
  void initState() {
    super.initState();
    rows = load();
  }

  Future<List<Map<String,dynamic>>> load()=>widget.api.request(
    widget.invoices ? '/api/invoices?limit=20${search.isEmpty ? "" : "&search=${Uri.encodeQueryComponent(search)}"}${beforeId==null?"":"&beforeId=$beforeId"}' : '/api/menu'
  ).then((r)=>(r as List).cast<Map<String,dynamic>>());
  void next(int id) => setState(() {history.add(beforeId??0);beforeId=id;rows=load();});
  void back()=>setState(() {final id=history.removeLast();beforeId=id==0?null:id;rows=load();});
  void refresh()=>setState(()=>rows=load());

  String egp(Object? value) =>
      '${(value as num?)?.toStringAsFixed(2) ?? "—"} ج.م';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.invoices ? (search.isEmpty ? 'سجل الفواتير' : 'بحث • $search') : 'المشروبات والمخزون'),
      actions:[if (pageMode) IconButton(onPressed:findInvoices,icon:const Icon(Icons.search),tooltip:'بحث باسم الصنف'), IconButton(onPressed:refresh,icon:const Icon(Icons.refresh),tooltip:'تحديث')],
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
            return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
              Text(widget.invoices?'مفيش فواتير تانية':'مفيش أصناف لسه'),
              if(search.isNotEmpty) TextButton(onPressed:findInvoices,child:const Text('تعديل البحث')),
              if(history.isNotEmpty) TextButton(onPressed:back,child:const Text('الصفحة السابقة'))
            ]));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if(pageMode) Row(children:[
                OutlinedButton(onPressed:history.isEmpty?null:back,child:const Text('الأحدث')),
                const Spacer(),
                Text('صفحة ${history.length+1}'),
                const Spacer(),
                OutlinedButton(onPressed:data.length==20 && data.last['id'] is num?()=>next((data.last['id'] as num).toInt()):null,child:const Text('الأقدم')),
              ]),
              for (final row in data)
                Card(
                  child: widget.invoices
                      ? ExpansionTile(
                          leading: iconChip(
                            Theme.of(context).colorScheme,
                            Icons.receipt_long_outlined,
                          ),
                          title: Text(row['number']?.toString() ?? 'فاتورة'),
                          subtitle: Text('${egp(row['total'])} · ${row['deviceName']??'—'}\n${row['issuedAt']??''}'),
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
