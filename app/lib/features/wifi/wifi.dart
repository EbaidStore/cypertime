import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/api.dart';

class WifiPoolScreen extends StatefulWidget {
  const WifiPoolScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<WifiPoolScreen> createState() => _WifiPoolState();
}

class _WifiPoolState extends State<WifiPoolScreen> {
  final codes = TextEditingController();
  bool busy = false;
  String? message;
  late Future<Map> counts = load();
  Future<Map> load() async =>
      await widget.api.request('/api/wifi-vouchers') as Map;
  void refresh() {
    final next = load();
    setState(() {
      counts = next;
    });
  }

  @override
  void dispose() {
    codes.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final lines = codes.text
        .split('\n')
        .map((x) => x.trim())
        .where((x) => x.isNotEmpty)
        .toList();
    if (lines.isEmpty) {
      setState(() => message = 'اكتب كود واحد على الأقل.');
      return;
    }
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final r = await widget.api.request(
        '/api/wifi-vouchers/import',
        body: {'codes': lines},
      ) as Map;
      if (!mounted) return;
      codes.clear();
      refresh();
      setState(
        () => message = 'اتضاف ${r['added']}، واتخطّى ${r['skipped']} مكرر.',
      );
    } catch (e) {
      if (mounted)
        setState(
          () => message = e is ApiError
              ? e.message
              : 'مقدرناش نحفظ الأكواد. راجع الاتصال.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('أكواد الواي فاي'),
      actions: [
        IconButton(
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        FutureBuilder<Map>(
          future: counts,
          builder: (context, state) {
            if (state.hasError)
              return const Text('مقدرناش نحمّل رصيد الأكواد.');
            if (!state.hasData) return const LinearProgressIndicator();
            return Card(
              child: ListTile(
                leading: const Icon(Icons.wifi),
                title: Text('متاح ${state.data!['available']} كود'),
                subtitle: Text(
                  'اتسلّم مع الفواتير ${state.data!['issued']} كود',
                ),
              ),
            );
          },
        ),
        const Text(
          'استورد أكواد جاهزة من الراوتر أو مزود الخدمة. التطبيق بيوزّعها مع الفاتورة، لكنه مش بيولّدها.',
        ),
        const SizedBox(height: 10),
        TextField(
          controller: codes,
          minLines: 4,
          maxLines: 8,
          enabled: !busy,
          autocorrect: false,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'كود واحد في كل سطر'),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: busy ? null : save,
          child: const Text('احفظ الأكواد'),
        ),
        if (message != null) Text(message!),
      ],
    ),
  );
}

Future<void> printWifiReceipt(
  BuildContext context,
  ShopApi api,
  Map<String, dynamic> invoice,
) async {
  final width = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('عرض ورق الفاتورة'),
      children: [
        for (final width in [58, 80])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, width),
            child: Text('$width مم'),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('رجوع'),
        ),
      ],
    ),
  );
  if (width == null || !context.mounted) return;
  try {
    final receipt = await api.request(
      '/api/wifi-vouchers/invoices/${invoice['id']}',
      body: {},
    ) as Map;
    final code = receipt['code'] as String;
    final bytes = await buildWifiReceipt(invoice, code, width);
    if (!context.mounted) return;
    final printed = await Printing.layoutPdf(
      name: 'CyberCafe-${invoice['number']}',
      format: PdfPageFormat(width * PdfPageFormat.mm, double.infinity),
      dynamicLayout: false,
      onLayout: (_) async => bytes,
    );
    if (!printed && context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الطباعة اتلغت. تقدر تطبع نفس الكود من نفس الفاتورة.'),
        ),
      );
  } catch (e) {
    if (context.mounted)
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('الطباعة ماكملتش'),
          content: Text(
            e is ApiError ? e.message : 'الطباعة مش متاحة على الجهاز. تقدر تعيد المحاولة من نفس الفاتورة.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
  }
}

Future<Uint8List> buildWifiReceipt(
  Map<String, dynamic> invoice,
  String code,
  int width,
) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Almarai-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Almarai-Bold.ttf'),
  );
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      fontFallback: [pw.Font.helvetica()],
    ),
  );
  String amount(Object? x) => (x as num?)?.toStringAsFixed(2) ?? '0.00';
  final lines = (invoice['lines'] as List? ?? []).whereType<Map>();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(
        width * PdfPageFormat.mm,
        (70 + lines.length * 14) * PdfPageFormat.mm,
        marginAll: 4 * PdfPageFormat.mm,
      ),
      textDirection: pw.TextDirection.rtl,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text(
            'سيبر تايم',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: bold, fontSize: 16),
          ),
          pw.Text(
            '${invoice['number'] ?? ''}',
            textDirection: pw.TextDirection.ltr,
            textAlign: pw.TextAlign.center,
          ),
          pw.Divider(),
          for (final x in lines)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Row(
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      '${x['description']} · ${x['qty']}',
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                  ),
                  pw.Text(
                    amount(x['total']),
                    textDirection: pw.TextDirection.ltr,
                  ),
                ],
              ),
            ),
          pw.Divider(),
          pw.Text(
            'الإجمالي: ${amount(invoice['total'])} ج.م',
            style: pw.TextStyle(font: bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text('كود الواي فاي', style: pw.TextStyle(font: bold)),
          pw.Text(
            code,
            textDirection: pw.TextDirection.ltr,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: pw.Font.helvetica(), fontSize: 9),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
