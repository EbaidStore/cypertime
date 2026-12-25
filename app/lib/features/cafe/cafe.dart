import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/api.dart';

String _error(Object e) =>
    e is ApiError ? e.message : 'مقدرناش نوصل للسيرفر. جرب تاني.';

Future<void> showCafeCode(BuildContext context, ShopApi api, int sessionId) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CafeCode(api: api, id: sessionId),
    );

class _CafeCode extends StatefulWidget {
  const _CafeCode({required this.api, required this.id});
  final ShopApi api;
  final int id;
  @override
  State<_CafeCode> createState() => _CafeCodeState();
}

class _CafeCodeState extends State<_CafeCode> {
  late Future<String> link = make();
  Future<String> make() async {
    final result = await widget.api.request(
      '/api/cafe/passes/${widget.id}',
      body: {},
    ) as Map;
    return widget.api.origin
        .replace(path: '/cafe/', fragment: result['pass'] as String)
        .toString();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('QR منيو الجلسة'),
    content: FutureBuilder<String>(
      future: link,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (s.hasError)
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error(s.error!)),
              TextButton(
                onPressed: () {
                  final f = make();
                  setState(() {
                    link = f;
                  });
                },
                child: const Text('حاول تاني'),
              ),
            ],
          );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'اللاعب يمسح الكود من موبايله. صالح لنص ساعة أو لحد قفل الجلسة.',
            ),
            const SizedBox(height: 10),
            Center(
              child: SizedBox(
                width: 182,
                height: 182,
                child: QrImageView(
                  data: s.data!,
                  size: 182,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: s.data!));
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('الرابط اتنسخ.')),
                    );
                } catch (_) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('النسخ مش متاح. امسح الكود بالموبايل.'),
                      ),
                    );
                }
              },
              child: const Text('انسخ الرابط'),
            ),
          ],
        );
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('تمام'),
      ),
    ],
  );
}

class CafeOrdersScreen extends StatefulWidget {
  const CafeOrdersScreen({super.key, required this.api});
  final ShopApi api;
  @override
  State<CafeOrdersScreen> createState() => _CafeOrdersScreenState();
}

class _CafeOrdersScreenState extends State<CafeOrdersScreen> {
  late Future<List> orders = load();
  final busy = <int>{};
  Future<List> load() async =>
      await widget.api.request('/api/cafe/orders') as List;
  void refresh() {
    final result = load();
    setState(() {
      orders = result;
    });
  }

  Future<void> decide(int id, bool accept) async {
    setState(() => busy.add(id));
    try {
      await widget.api.request(
        '/api/cafe/orders/$id/decision',
        body: {'accept': accept},
      );
      if (mounted) refresh();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_error(e))));
    } finally {
      if (mounted) setState(() => busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('طلبات الكافيه'),
      actions: [
        IconButton(
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
        ),
      ],
    ),
    body: FutureBuilder<List>(
      future: orders,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (state.hasError) return Center(child: Text(_error(state.error!)));
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (state.data!.isEmpty)
              const Center(child: Text('مفيش طلبات معلقة.')),
            for (final row in state.data!)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${row['device']} · ${row['name']} × ${row['qty']}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${((row['price'] as num) * (row['qty'] as num)).toStringAsFixed(2)} ج.م',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: busy.contains(row['id'])
                                ? null
                                : () => decide(row['id'] as int, true),
                            child: const Text('ضيف للفاتورة'),
                          ),
                          OutlinedButton(
                            onPressed: busy.contains(row['id'])
                                ? null
                                : () => decide(row['id'] as int, false),
                            child: const Text('ارفض الطلب'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
