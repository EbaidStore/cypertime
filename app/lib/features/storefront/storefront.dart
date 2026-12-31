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

/// A small floating round button (bottom corner, WhatsApp-style) that opens the shop's
/// storefront — used instead of the large card so it stays out of the way on the board.
/// Hidden until the storefront URL loads, so it never shows a dead button.
class StorefrontFab extends StatefulWidget {
  const StorefrontFab({super.key, required this.api});
  final ShopApi api;
  @override
  State<StorefrontFab> createState() => _StorefrontFabState();
}

class _StorefrontFabState extends State<StorefrontFab> {
  Map? _data;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(StorefrontFab old) {
    super.didUpdateWidget(old);
    if (old.api.origin != widget.api.origin ||
        old.api.token != widget.api.token)
      _load();
  }

  Future<void> _load() async {
    try {
      final d = (await widget.api.request('/api/shop/storefront')) as Map;
      if (mounted) setState(() => _data = d);
    } catch (_) {
      // Storefront is optional; stay hidden if it can't load.
    }
  }

  Uri? _parse(Object? raw) {
    final uri = Uri.tryParse(raw?.toString() ?? '');
    return uri?.scheme == 'https' && uri!.host.isNotEmpty && uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Future<void> _open(Uri link, LaunchMode mode) async {
    try {
      if (await launchUrl(link, mode: mode)) return;
    } catch (_) {}
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مقدرناش نفتح الرابط. جرب تاني.')),
      );
  }

  void _tap(Uri url, Uri? wa) {
    if (wa?.host != 'wa.me') {
      _open(url, LaunchMode.inAppBrowserView);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('افتح المتجر'),
              subtitle: const Text('أجهزة بلايستيشن، درعات وقطع غيار'),
              onTap: () {
                Navigator.pop(ctx);
                _open(url, LaunchMode.inAppBrowserView);
              },
            ),
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: const Text('اطلب على واتساب'),
              onTap: () {
                Navigator.pop(ctx);
                _open(wa!, LaunchMode.externalApplication);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) return const SizedBox.shrink();
    final url = _parse(d['url']);
    if (url == null) return const SizedBox.shrink();
    final wa = _parse(d['whatsAppUrl']);
    final palette = Theme.of(context).colorScheme;
    return FloatingActionButton(
      heroTag: 'storefront-fab',
      tooltip: 'متجري',
      backgroundColor: palette.primaryContainer,
      foregroundColor: palette.onPrimaryContainer,
      onPressed: () => _tap(url, wa),
      child: const Icon(Icons.storefront),
    );
  }
}
