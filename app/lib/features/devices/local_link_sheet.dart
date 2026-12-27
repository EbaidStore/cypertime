import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/lan_link.dart';

/// Phone-side local linking + server-less control: the phone uploads the payload to the console
/// over the LAN, launches it, then drives sessions directly on the console — no PC, no internet.
Future<void> showLocalLinkSheet(BuildContext context, {String? ip}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => LocalLinkSheet(initialIp: ip),
  );
}

class LocalLinkSheet extends StatefulWidget {
  final String? initialIp;
  const LocalLinkSheet({super.key, this.initialIp});
  @override
  State<LocalLinkSheet> createState() => _LocalLinkSheetState();
}

class _LocalLinkSheetState extends State<LocalLinkSheet> {
  late final TextEditingController _ip =
      TextEditingController(text: widget.initialIp ?? '192.168.1.');
  final TextEditingController _minutes = TextEditingController(text: '60');
  String _type = 'ps4';
  bool _busy = false;
  String? _step;
  String? _error;

  LocalConsole? _console; // present once linked + controllable
  Map<String, dynamic>? _status;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    _console?.dispose();
    _ip.dispose();
    _minutes.dispose();
    super.dispose();
  }

  bool _validIp(String ip) =>
      LanLink.privateIp(ip);

  Future<void> _link() async {
    final ip = _ip.text.trim();
    if (!_validIp(ip)) {
      setState(() => _error = 'اكتب IP صحيح للجهاز، زي 192.168.1.20');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _step = 'ببدأ…';
    });
    final link = LanLink(onStep: (s) {
      if (mounted) setState(() => _step = s);
    });
    final res = await link.linkDevice(ip: ip, type: _type);
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _busy = false;
        _error = res.error ?? 'فشل الربط';
        _step = null;
      });
      return;
    }
    // Linked — now take direct control (read token, become the agent, keep the lease alive).
    setState(() => _step = 'بجهّز التحكم المحلي…');
    try {
      final token = res.token ?? await LocalConsole.readToken(ip, type: _type);
      if (token == null) throw Exception('مش قادر أقرا توكن الجهاز');
      final console = LocalConsole(ip: ip, token: token);
      final agentUrl = await console.startAgentServer();
      if (agentUrl == null) { await console.dispose(); throw Exception('تعذر تشغيل نقطة الاتصال المحلية'); }
      try { await console.pairAgent(agentUrl); _status = await console.status(); } catch (_) { await console.dispose(); rethrow; }
      if (!mounted) { await console.dispose(); return; }
      _console = console;
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
      setState(() {
        _busy = false;
        _step = 'اتربط والتحكم جاهز ✅';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = 'اتربط بس التحكم مش جاهز: $e';
      });
    }
  }

  /// Client-side LAN discovery: listen for the payload's own broadcast (UDP 34290) directly,
  /// so it works with a cloud server too (the server never touches the shop LAN).
  Future<void> _search() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _step = 'بدوّر على البلايستيشن في الشبكة…';
    });
    final byIp = <String, PayloadInfo>{};
    try {
      // 1) Active subnet scan: finds a modded console by its GoldHEN/etaHEN FTP port,
      //    even BEFORE the payload is uploaded.
      final scanned = await LocalConsole.scanSubnet(onProgress: (d, t) {
        if (mounted) setState(() => _step = 'بفحص الشبكة… $d/$t');
      });
      for (final p in scanned) {
        byIp[p.ip] = p;
      }
      // 2) Also catch any console already running our payload (announces on UDP 34290).
      await for (final p
          in LocalConsole.discover(window: const Duration(seconds: 3))) {
        byIp[p.ip] = p;
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _step = null;
          _error =
              'مقدرناش نسمع الشبكة. اتأكد إنك على واي فاي المحل وإن إذن الشبكة المحلية مسموح. ($e)';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _step = null;
    });
    final found = byIp.values.toList();
    if (found.isEmpty) {
      setState(() => _error =
          'مالقيناش أجهزة. اتأكد إن البلايستيشن شغّال ومعدّل (GoldHEN/etaHEN) و FTP مفعّل، وعلى نفس الواي فاي.');
      return;
    }
    final picked = await showModalBottomSheet<PayloadInfo>(
      context: context,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('لقينا ${found.length} جهاز',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final p in found)
              ListTile(
                leading: const Icon(Icons.sports_esports,
                    color: Color(0xff2fd27a)),
                title: Text(
                  '${p.platform == 'ps5' ? 'PS5' : 'PS4'}${p.name.isNotEmpty ? ' · ${p.name}' : ''} معدّل',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(p.ip, textDirection: TextDirection.ltr),
                trailing: const Icon(Icons.link),
                onTap: () => Navigator.pop(sheet, p),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _ip.text = picked.ip;
        _type = picked.platform == 'ps5' ? 'ps5' : 'ps4';
      });
      await _link();
    }
  }

  Future<void> _refresh() async {
    final c = _console;
    if (c == null) return;
    try {
      final s = await c.status();
      if (mounted) setState(() => _status = s);
    } catch (_) {}
  }

  Future<void> _do(Future<void> Function() action, String ok) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(ok)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int get _mins => int.tryParse(_minutes.text.trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 4,
          bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.wifi_tethering, color: colors.primary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('تحكم محلي في الجهاز',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'الفون بيرفع البايلود للبلاي على الواي فاي ويتحكم فيه مباشرة — من غير كمبيوتر ولا نت. لازم الفون والجهاز على نفس الشبكة، و FTP + BinLoader مفعّلين في GoldHEN.',
              style: TextStyle(
                  color: colors.onSurfaceVariant, fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 16),
            if (_console == null) ..._linkControls(colors) else ..._controlPanel(colors),
            if (_step != null) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  if (_busy)
                    const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(_step!,
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0x22ff4d5e),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x55ff4d5e)),
                ),
                child: Text(_error!,
                    style: const TextStyle(
                        color: Color(0xffff8a94),
                        fontWeight: FontWeight.w600,
                        fontSize: 13)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _linkControls(ColorScheme colors) => [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'ps4', label: Text('PS4')),
            ButtonSegment(value: 'ps5', label: Text('PS5')),
          ],
          selected: {_type},
          onSelectionChanged:
              _busy ? null : (s) => setState(() => _type = s.first),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _search,
          style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.wifi_find),
          label: const Text('بحث عن البلايستيشن في الشبكة',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
        const SizedBox(height: 10),
        Text('أو اكتب الـ IP يدوي:',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5)),
        const SizedBox(height: 6),
        TextField(
          controller: _ip,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'IP الجهاز على الشبكة',
            hintText: '192.168.1.20',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.lan_outlined),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _link,
          style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.wifi_tethering),
          label: const Text('ارفع وشغّل واتحكم',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ];

  List<Widget> _controlPanel(ColorScheme colors) {
    final st = _status ?? const {};
    final state = '${st['state'] ?? ''}';
    final remaining = (st['remainingSeconds'] as num?)?.toInt();
    final running = state == 'running' || state == 'paused';
    String remText() {
      if (remaining == null) return '—';
      final m = remaining ~/ 60, s = remaining % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    return [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Icon(Icons.sports_esports, color: colors.primary),
                const SizedBox(width: 8),
                Text('${_ip.text}  ·  ${_type.toUpperCase()}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                _statusChip(colors, state),
              ],
            ),
            const SizedBox(height: 12),
            Text(remText(),
                style: TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                    color: colors.primary,
                    fontFeatures: const [])),
            Text(running ? 'الوقت المتبقي' : 'مفيش جلسة شغّالة',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      if (!running) ...[
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'مدة الجلسة (دقيقة)',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.timer_outlined),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final m in const [30, 60, 90, 120])
              ActionChip(
                label: Text('$m'),
                onPressed: () => setState(() => _minutes.text = '$m'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy || _mins < 1
              ? null
              : () => _do(() => _console!.startSession(_mins), 'بدأت الجلسة'),
          style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.play_arrow),
          label: const Text('ابدأ الجلسة',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ] else ...[
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _do(() => _console!.extend(15), 'اتمدّدت ١٥ دقيقة'),
                icon: const Icon(Icons.add),
                label: const Text('+١٥ د'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: state == 'paused'
                  ? OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _do(() => _console!.resume(), 'اتكمّلت'),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('كمّل'),
                    )
                  : OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _do(() => _console!.pause(), 'اتوقفت مؤقتًا'),
                      icon: const Icon(Icons.pause),
                      label: const Text('وقفة'),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _do(() => _console!.stop(), 'اتقفلت الجلسة'),
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffff4d5e),
              padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.stop),
          label: const Text('إنهاء وقفل الجهاز',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ],
    ];
  }

  Widget _statusChip(ColorScheme colors, String state) {
    final (label, color) = switch (state) {
      'running' => ('شغّال', const Color(0xff2fd27a)),
      'paused' => ('وقفة', const Color(0xffffb020)),
      _ => ('متاح', colors.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
          color: color.withOpacity(.18),
          borderRadius: BorderRadius.circular(999)),
      child: Text(label,
          style: TextStyle(
              color: color, fontWeight: FontWeight.w800, fontSize: 12)),
    );
  }
}
