import 'dart:math';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/api.dart';

typedef _Row = Map<String, dynamic>;
String _money(Object? n) => '${(n as num?)?.toStringAsFixed(2) ?? '0.00'} ج.م';
String _error(Object e) => e is ApiError
    ? e.message
    : 'مقدرناش نحمّل البيانات. اتأكد من الاتصال وجرب تاني.';
String _id() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

String _month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

class OperationsScreen extends StatefulWidget {
  const OperationsScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<OperationsScreen> createState() => _OperationsState();
}

class _OperationsState extends State<OperationsScreen> {
  int days = 1;
  late Future<_Row> data = load();
  Future<_Row> load() async =>
      await widget.api.request('/api/reports/operations?days=$days') as _Row;
  void refresh() {
    final f = load();
    setState(() {
      data = f;
    });
  }

  bool exporting = false;
  Future<void> exportToday() async {
    if (exporting) return;
    setState(() => exporting = true);
    try {
      final r = await widget.api.request('/api/reports/day') as Map;
      final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Almarai-Regular.ttf'));
      final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Almarai-Bold.ttf'));
      final doc = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold));
      String amount(Object? value) => (value as num? ?? 0).toStringAsFixed(2);
      String duration(Object? value) {
        final seconds = (value as num? ?? 0).toInt();
        return '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2,'0')}';
      }
      pw.Widget metric(String label, Object? value) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(label)), pw.Text(amount(value), textDirection: pw.TextDirection.ltr),
        ]),
      );
      pw.Widget tableRow(List<String> cells, {bool header=false}) => pw.Container(
        color: header ? PdfColors.grey200 : null,
        padding: const pw.EdgeInsets.symmetric(vertical: 5),
        child: pw.Row(children: [for(final cell in cells) pw.Expanded(child: pw.Text(cell, style: pw.TextStyle(fontSize: 9, fontWeight: header?pw.FontWeight.bold:pw.FontWeight.normal)))]),
      );
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4, textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(32), maxPages: 200,
        header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Text('CyberTime | ${r['shop']}', style: pw.TextStyle(font: bold, fontSize:16)),
          pw.Text('تقرير شغل اليوم  ${r['day']} · جنيه مصري'),
          pw.Divider(),
        ]),
        build: (_) => [
          metric('إجمالي الفواتير',r['sales']),
          metric('وقت اللعب',r['time']),
          metric('طلبات الكافيه',r['items']),
          metric('فواتير نقدية',r['cash']),
          metric('فواتير آجلة',r['deferred']),
          metric('المصروفات المسجلة',r['expenses']),
          metric('حسابات الجلسات غير المحصلة (ليست إيرادًا محصلاً)',r['outstanding']),
          pw.SizedBox(height: 12),
          pw.Text('الفواتير (${r['invoiceCount']})',style: pw.TextStyle(font:bold,fontSize:13)),
          tableRow(['الرقم','الجهاز','الكاشير','الوقت','القيمة','الدفع'],header:true),
          for(final i in (r['invoices'] as List).whereType<Map>())
            tableRow(['${i['number']}','${i['deviceName']}','${i['cashierName']}','${i['at']}',amount(i['total']),'${i['paymentMethod']}']),
          pw.SizedBox(height:12),
          pw.Text('الورديات',style:pw.TextStyle(font:bold,fontSize:13)),
          tableRow(['الموظف','البداية','النهاية','ساعات:دقائق'],header:true),
          for(final s in (r['shifts'] as List).whereType<Map>())
            tableRow(['${s['cashier']}','${s['openedAt']}','${s['closedAt']??'مفتوحة'}',duration(s['durationSeconds'])]),
        ],
      ));
      final bytes = await doc.save();
      final name = 'CyberTime-day-${r['day']}.pdf';
      if (!kIsWeb && Platform.isWindows) {
        final saved=await FilePicker.saveFile(fileName:name,type:FileType.custom,allowedExtensions:['pdf'],bytes:bytes);
        if(saved!=null) {
          if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ تقرير اليوم PDF')));
        }
      } else {
        final ok=await Printing.sharePdf(bytes:bytes,filename:name);
        if(!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم يتم تصدير الملف')));
      }
    } on Object catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_error(e))));
    } finally { if (mounted) setState(() => exporting=false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('تقارير التشغيل'),
      actions: [
        IconButton(onPressed: exporting ? null : exportToday, icon: const Icon(Icons.picture_as_pdf), tooltip: 'تصدير شغل اليوم PDF'),
        IconButton(
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: FutureBuilder<_Row>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        final x = state.data!;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final d in [1, 7, 30, 60])
                  ChoiceChip(
                    label: Text(d == 1 ? 'النهارده' : '$d يوم'),
                    selected: d == days,
                    onSelected: (_) {
                      days = d;
                      refresh();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  if (x['play']!=null) ...[
                    _line('فواتير الفترة', '${x['invoiceCount']}'),
                    _line('إيراد اللعب', _money(x['play'])),
                    _line('إيراد الطلبات', _money(x['food'])),
                    const Divider(),
                    _line('فواتير نقدية', _money(x['cash'])),
                    _line('المحفظة', _money(x['wallet'])),
                    _line('من رصيد العملاء', _money(x['prepaid'])),
                    _line('فواتير آجلة', _money(x['deferred'])),
                    const Divider(),
                  ],
                  _line('إجمالي الفواتير', _money(x['sales'])),
                  _line('مصروفات الوردية المسجلة', _money(x['postedExpenses'])),
                  _line('المرتبات المسجلة', _money(x['accruedPay'])),
                  _line('تكلفة التوريدات', _money(x['stockPurchases'])),
                  _line('تقدير نتيجة التشغيل', _money(x['operatingEstimate'])),
                  _line('الآجل القائم حالياً', _money(x['openDebt'])),
                  if (x['drawer']!=null)
                    Container(margin:const EdgeInsets.all(10),
                      decoration:BoxDecoration(color:Colors.teal.withValues(alpha:.12), borderRadius:BorderRadius.circular(12)),
                      child:_line('المتوقع في الدرج الآن',_money(x['drawer']))),
                  _line('أصناف قربت تخلص', '${x['shortages']}'),
                ],
              ),
            ),
            const Text(
              'تقدير التشغيل = الفواتير ناقص المصروفات والمرتبات والتوريدات. مش صافي ربح محاسبي، ومش كشف تحصيل.',
            ),
            const SizedBox(height: 14),
            Text(
              'الإيراد ووقت اللعب لكل جهاز',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if ((x['devices'] as List).isEmpty)
              const Text('مفيش فواتير في الفترة دي.'),
            for (final d in x['devices'] as List)
              Card(
                child: ListTile(
                  title: Text('${d['name']}'),
                  subtitle: Text(
                    '${((d['seconds'] as num) / 3600).toStringAsFixed(1)} ساعة لعب',
                  ),
                  trailing: Text(_money(d['total'])),
                ),
              ),
            const SizedBox(height: 14),
            Text(
              'أكتر ساعات إصدار الفواتير',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final h in (x['hour'] as List).take(5))
              Card(
                child: ListTile(
                  title: Text(
                    '${h['hour'].toString().padLeft(2, '0')}:00',
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                  ),
                  trailing: Text('${h['invoices']} فاتورة'),
                ),
              ),
          ],
        );
      },
    ),
  );
}

Widget _line(String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  child: Row(
    children: [
      Expanded(child: Text(label)),
      Flexible(
        child: Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
    ],
  ),
);

class PayrollScreen extends StatefulWidget {
  const PayrollScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<PayrollScreen> createState() => _PayrollState();
}

class _PayrollState extends State<PayrollScreen> {
  late Future<List> data = load();
  DateTime? selectedMonth;
  Future<List> load() async => await widget.api.request(selectedMonth==null
    ? '/api/payroll' : '/api/payroll?month=${_month(selectedMonth!)}') as List;
  void refresh() => setState(() => data=load());

  Future<void> attendance(Map person) async {
    const labels = {'shift':'حاضر بالوردية', 'present':'حاضر يدوي', 'absent':'غائب', 'leave':'إجازة','unset':'غير مسجل'};
    final days = (person['days'] as List).whereType<Map>().toList().reversed;
    final chosen = await showDialog<(String,String)>(context:context,builder:(ctx)=>AlertDialog(
      title:Text("حضور ${person['fullName']} • ${person['period']}"),
      content: SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('الوردية تسجّل الحضور تلقائيًا. اختار يوم من غير وردية لتحديد حالته. التسجيل اليدوي مش بيخصم من الراتب.'),
        for(final day in days) ListTile(
          contentPadding:EdgeInsets.zero,
          title:Text("${day['date']}  •  ${labels[day['status']] ?? '—'}"),
          subtitle: day['status']=='shift' ? Text("${day['firstIn']} – ${day['lastOut']}  •  ${hours(day['seconds'])}") : null,
          trailing:day['status']=='shift' ? const Icon(Icons.verified_outlined,color:Colors.teal) :
            PopupMenuButton<String>(tooltip:'تسجيل الحضور أو الغياب',
              onSelected:(v)=>Navigator.pop(ctx,(day['date'].toString(),v)),
              itemBuilder:(_)=>[for(final k in ['present','absent','leave','unset'])
                PopupMenuItem(value:k,child:Text(labels[k]!))]),
        ),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))],
    ));
    if (chosen==null || !mounted) return;
    try {
      await widget.api.request("/api/payroll/${person['id']}/attendance",body:{'date':chosen.$1,'status':chosen.$2});
      if (mounted) refresh();
    } on Object catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(_error(e))));
    }
  }

  String hours(dynamic seconds) {
    final minutes=((seconds as num?)?.toInt() ?? 0) ~/ 60;
    return '${minutes~/60} س ${minutes%60} د';
  }

  void monthStep(int n) {
    final m=selectedMonth ?? DateTime.now();
    selectedMonth=DateTime(m.year,m.month+n);
    refresh();
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('الحضور والمرتبات'),
      actions: [
        IconButton(
          tooltip: 'تحديث',
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        if (state.data!.isEmpty)
          return const Center(child: Text('ضيف موظف من شاشة الموظفين الأول.'));
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Row(children:[
              IconButton(tooltip:'الشهر السابق',onPressed:()=>monthStep(-1),icon:const Icon(Icons.chevron_right)),
              Expanded(child:Text(state.data!.first['period']?.toString() ?? _month(selectedMonth??DateTime.now()),
                textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleMedium)),
              IconButton(tooltip:'الشهر التالي',onPressed:selectedMonth!=null && _month(selectedMonth!).compareTo(_month(DateTime.now()))<0
                ? ()=>monthStep(1) : null,icon:const Icon(Icons.chevron_left)),
            ]),
            for (final x in state.data!)
              Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  Text(x['fullName'].toString(),style:Theme.of(context).textTheme.titleMedium),
                  if(x['days'] is List) ...[
                    const SizedBox(height:10),
                    Wrap(spacing:8,runSpacing:6,children:[
                      for(final pair in [('حضور',x['present']),('غياب',x['absent']),('إجازة',x['leave']),('الورديات',hours(x['seconds']))])
                        Container(padding:const EdgeInsets.symmetric(vertical:7,horizontal:10),
                          decoration:BoxDecoration(color:Theme.of(context).colorScheme.surfaceContainerHighest,
                            borderRadius:BorderRadius.circular(10)),child:Text('${pair.$1}  ${pair.$2}')),
                    ]),
                    const SizedBox(height:8),
                    Text("مرتب الشهر ${_money(x['salary'])}  •  سلف ${_money(x['advance'])}  •  صرف ${_money(x['paid'])}"),
                  ],
                  const Divider(),
                  Text("الرصيد الكلي المستحق  ${_money(x['balance'])}",style:const TextStyle(fontWeight:FontWeight.bold)),
                  const SizedBox(height:8),
                  Wrap(spacing:8,runSpacing:4,children:[
                    if(x['days'] is List) OutlinedButton(onPressed:()=>attendance(x as Map),child:const Text('سجل الحضور والغياب')),
                    FilledButton(onPressed:() async {
                      await Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>_PayrollDetail(api:widget.api,id:x['id'] as int)));
                      if(mounted) refresh();
                    },child:const Text('المرتب والصرف')),
                  ]),
                ]))),

          ],
        );
      },
    ),
  );
}

class _PayrollDetail extends StatefulWidget {
  const _PayrollDetail({required this.api, required this.id});
  final ShopApi api;
  final int id;
  @override
  State<_PayrollDetail> createState() => _PayrollDetailState();
}

class _PayrollDetailState extends State<_PayrollDetail> {
  String get path => '/api/payroll/${widget.id}';
  late Future<_Row> data = load();
  Future<_Row> load() async => await widget.api.request(path) as _Row;
  void refresh() {
    final f = load();
    setState(() {
      data = f;
    });
  }

  Future<void> entry(String kind) async {
    final did = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PayrollEntry(api: widget.api, path: path, kind: kind),
    );
    if (did == true && mounted) refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('محفظة الموظف'),
      actions: [
        IconButton(
          tooltip: 'تحديث',
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<_Row>(
      future: data,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        final x = state.data!;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '${x['fullName']}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Card(child: _line('رصيد المستحقات', _money(x['balance']))),
            const Text(
              'تسجيل المرتب يضيف مستحقات. الصرف والسُلف يخصموا منها، والصرف النقدي يظهر في الخزنة.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => entry('salary'),
                  child: const Text('سجّل مرتب'),
                ),
                OutlinedButton(
                  onPressed: () => entry('advance'),
                  child: const Text('سجّل سلفة'),
                ),
                OutlinedButton(
                  onPressed: () => entry('payout'),
                  child: const Text('سجّل صرف'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'حركات المحفظة',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final r in x['rows'] as List)
              Card(
                child: ListTile(
                  title: Text(switch (r['kind']) {
                    'salary' => 'مرتب ${r['month']}',
                    'advance' => 'سلفة',
                    _ => 'صرف مرتب',
                  }),
                  subtitle: Text(
                    '${r['by']}${r['note']?.toString().isNotEmpty == true ? ' · ${r['note']}' : ''}',
                  ),
                  trailing: Text(_money(r['amount'])),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _PayrollEntry extends StatefulWidget {
  const _PayrollEntry({
    required this.api,
    required this.path,
    required this.kind,
  });
  final ShopApi api;
  final String path, kind;
  @override
  State<_PayrollEntry> createState() => _PayrollEntryState();
}

class _PayrollEntryState extends State<_PayrollEntry> {
  final amount = TextEditingController(), note = TextEditingController();
  final month = TextEditingController(text: _month(DateTime.now()));
  final request = _id();
  String method = 'cash';
  bool busy = false;
  String? error;
  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    month.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final ascii = amount.text.trim().replaceAll('٫', '.').split('').map((c) {
      final n = '٠١٢٣٤٥٦٧٨٩'.indexOf(c);
      return n < 0 ? c : '$n';
    }).join();
    final n = num.tryParse(ascii);
    if (n == null || !n.isFinite || n <= 0) {
      setState(() => error = 'اكتب مبلغ صحيح.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        widget.path,
        body: {
          'requestId': request,
          'kind': widget.kind,
          'amount': n,
          'note': note.text.trim(),
          if (widget.kind == 'salary')
            'month': month.text.trim()
          else
            'method': method,
        },
      );
      if (mounted) Navigator.pop(context, true);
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
      title: Text(switch (widget.kind) {
        'salary' => 'تسجيل مرتب',
        'advance' => 'تسجيل سلفة',
        _ => 'تسجيل صرف',
      }),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: amount,
            enabled: !busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'المبلغ (ج.م)'),
          ),
          const SizedBox(height: 8),
          if (widget.kind == 'salary')
            TextField(
              controller: month,
              enabled: !busy,
              decoration: const InputDecoration(labelText: 'الشهر (سنة-شهر)'),
            )
          else
            DropdownButtonFormField<String>(
              initialValue: method,
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('نقدي')),
                DropdownMenuItem(value: 'wallet', child: Text('محفظة')),
              ],
              onChanged: busy ? null : (v) => setState(() => method = v!),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: note,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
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
