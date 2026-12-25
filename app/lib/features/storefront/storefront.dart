import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';

class StorefrontCard extends StatefulWidget {
  const StorefrontCard({super.key, required this.api});
  final ShopApi api;
  @override
  State<StorefrontCard> createState() => _StorefrontCardState();
}

class _StorefrontCardState extends State<StorefrontCard> {
  late Future<Map> data = load();
  Future<Map> load() async =>
      (await widget.api.request('/api/shop/storefront')) as Map;
  @override
  void didUpdateWidget(StorefrontCard old) {
    super.didUpdateWidget(old);
    if (old.api.origin != widget.api.origin ||
        old.api.token != widget.api.token)
      data = load();
  }

  Uri? parse(Object? raw) {
    final uri = Uri.tryParse(raw?.toString() ?? '');
    return uri?.scheme == 'https' &&
            uri!.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Future<void> open(Uri link, LaunchMode mode) async {
    try {
      if (await launchUrl(link, mode: mode)) return;
    } catch (_) {}
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مقدرناش نفتح الرابط. جرب تاني.')),
      );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map>(
    future: data,
    builder: (context, result) {
      if (!result.hasData) return const SizedBox.shrink();
      final url = parse(result.data!['url']);
      final wa = parse(result.data!['whatsAppUrl']);
      if (url == null) return const SizedBox.shrink();
      final palette = Theme.of(context).colorScheme;
      return Card(
        color: palette.primaryContainer,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.storefront_outlined,
                    color: palette.onPrimaryContainer,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'متجري',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: palette.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                'أجهزة بلايستيشن، درعات وقطع غيار',
                style: TextStyle(color: palette.onPrimaryContainer),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    onPressed: () => open(url, LaunchMode.inAppBrowserView),
                    child: const Text('افتح المتجر'),
                  ),
                  if (wa?.host == 'wa.me')
                    OutlinedButton(
                      onPressed: () =>
                          open(wa!, LaunchMode.externalApplication),
                      child: const Text('اطلب على واتساب'),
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
