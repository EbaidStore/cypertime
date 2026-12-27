import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/lan_link.dart';

/// Local linking + server-less control, the way the competitor works: pick the console type, let the app
/// find it on the Wi-Fi (or type the IP), install the plugin, then drive sessions directly over the LAN —
/// no PC, no internet, no reboot. Same code runs on the phone and on Windows.
Future<void> showLocalLinkSheet(
  BuildContext context, {
  String? ip,
  dynamic api,
  List<Map<String, dynamic>>? devices,
  VoidCallback? onBound,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).cardTheme.color,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => LocalLinkSheet(
      initialIp: ip,
      api: api,
      devices: devices,
      onBound: onBound,
    ),
  );
}

enum _StepState { active, done, error }

class _LogStep {
  String text;
  _StepState state;
  _LogStep(this.text, this.state);
}

class LocalLinkSheet extends StatefulWidget {
  final String? initialIp;
  final dynamic api; // shop server client (null on web / when no server)
  final List<Map<String, dynamic>>? devices; // fleet, to bind the linked IP to a device
  final VoidCallback? onBound; // called after the IP is saved on a device
  const LocalLinkSheet({
    super.key,
    this.initialIp,
    this.api,
    this.devices,
    this.onBound,
  });
  @override
  State<LocalLinkSheet> createState() => _LocalLinkSheetState();
}

class _LocalLinkSheetState extends State<LocalLinkSheet> {
  late final TextEditingController _ip =
      TextEditingController(text: widget.initialIp ?? '');
  final TextEditingController _minutes = TextEditingController(text: '60');
  final ScrollController _logScroll = ScrollController();

  String _type = 'ps4';
  bool _busy = false; // a link/scan/control action is running
  bool _linking = false; // the install log is showing
  bool _scanning = false;
  bool _manual = false; // manual IP box revealed
  String? _scanProgress;
  String? _error;

  final List<PayloadInfo> _found = [];
  final List<_LogStep> _log = [];

  LocalConsole? _console; // present once linked + controllable
  int? _boundDeviceId; // the device this linked IP was saved to (shows "connected" on the board)
  bool _bindBusy = false;
  String? _bindMsg;
  Map<String, dynamic>? _status;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    _console?.dispose();
    _ip.dispose();
    _minutes.dispose();
    _logScroll.dispose();
    super.dispose();
  }

  bool _validIp(String ip) => RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip);

  // ---------- linking log ----------
  void _logStep(String text) {
    setState(() {
      for (final s in _log) {
        if (s.state == _StepState.active) s.state = _StepState.done;
      }
      _log.add(_LogStep(text, _StepState.active));
    });
    _scrollLogToEnd();
  }

  void _logFinish({String? error}) {
    setState(() {
      for (final s in _log) {
        if (s.state == _StepState.active) {
          s.state = error == null ? _StepState.done : _StepState.error;
        }
      }
      if (error != null) _log.add(_LogStep(error, _StepState.error));
    });
    _scrollLogToEnd();
  }

  void _scrollLogToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) {
        _logScroll.animateTo(_logScroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  // ---------- discovery ----------
  Future<void> _scan() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _scanning = true;
      _error = null;
      _found.clear();
      _scanProgress = 'ببدأ البحث…';
    });
    final byIp = <String, PayloadInfo>{};
    try {
      final scanned = await LocalConsole.scanSubnet(onProgress: (d, t) {
        if (mounted) setState(() => _scanProgress = 'بفحص الشبكة…  $d / $t');
      });
      for (final p in scanned) {
        byIp[p.ip] = p;
      }
      await for (final p
          in LocalConsole.discover(window: const Duration(seconds: 3))) {
        byIp[p.ip] = p;
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _scanning = false;
          _scanProgress = null;
          _error =
              'مقدرناش نفحص الشبكة. اتأكد إنك على نفس واي فاي المحل وإن إذن الشبكة المحلية مسموح.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _scanning = false;
      _scanProgress = null;
      _found
        ..clear()
        ..addAll(byIp.values);
      if (_found.isEmpty) {
        _manual = true;
        _error =
            'مالقيناش أجهزة. اتأكد إن البلايستيشن شغّال ومعدّل (GoldHEN) و FTP مفعّل وعلى نفس الشبكة — أو اكتب الـ IP يدوي.';
      }
    });
  }

  // ---------- linking ----------
  Future<void> _link(String ip, String type) async {
    if (_busy) return;
    if (!_validIp(ip)) {
      setState(() => _error = 'اكتب IP صحيح للجهاز، زي 192.168.1.20');
      return;
    }
    setState(() {
      _busy = true;
      _linking = true;
      _error = null;
      _type = type;
      _ip.text = ip;
      _log.clear();
    });
    final link = LanLink(onStep: (s) {
      if (mounted) _logStep(s);
    });
    final res = await link.linkDevice(ip: ip, type: type);
    if (!mounted) return;
    if (!res.ok) {
      _logFinish(error: res.error ?? 'فشل الربط');
      setState(() {
        _busy = false;
      });
      return;
    }
    _logStep('بجهّز التحكم المحلي…');
    try {
      final console = LocalConsole(ip: ip, type: type, fileMode: true);
      _console = console;
      // Lock the device the moment it's linked: it stays locked (bill panel on screen, controller frozen)
      // until the cashier opens time. This is the core anti-theft rule — no play without paid time.
      _logStep('بقفل الجهاز لحد ما الكاشير يفتح وقت…');
      await console.stop();
      await _refresh();
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
      _logFinish();
      setState(() {
        _busy = false;
        _linking = false;
      });
    } catch (e) {
      _logFinish(error: 'اتربط بس في مشكلة في التحكم: $e');
      setState(() => _busy = false);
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

  // After a successful link, save this IP onto one of the shop's devices so the dashboard's
  // status loop (reportLocalStatus) probes it and shows it "connected", and so sessions drive it.
  // Without this step a LAN-linked console has no IP on its record and stays "not connected".
  List<Map<String, dynamic>> get _bindableDevices => (widget.devices ?? [])
      .where((d) =>
          d['isVirtual'] != true &&
          (d['type'] == 'ps4' || d['type'] == 'ps5'))
      .toList();

  Future<void> _bindTo(Map<String, dynamic> device) async {
    if (widget.api == null || _bindBusy) return;
    setState(() {
      _bindBusy = true;
      _bindMsg = null;
    });
    try {
      await widget.api.request(
        '/api/devices/${device['id']}',
        body: {'ip': _ip.text.trim(), 'type': _type},
        method: 'PUT',
      );
      if (!mounted) return;
      setState(() {
        _boundDeviceId = (device['id'] as num?)?.toInt();
        _bindMsg = 'اتربط بـ${device['name'] ?? 'الجهاز'} ✓';
      });
      widget.onBound?.call();
    } catch (e) {
      if (mounted) setState(() => _bindMsg = 'مقدرناش نحفظ على الجهاز: $e');
    } finally {
      if (mounted) setState(() => _bindBusy = false);
    }
  }

  List<Widget> _assignDeviceView(ColorScheme colors) {
    if (widget.api == null || _bindableDevices.isEmpty) return const [];
    final bound = _boundDeviceId != null;
    return [
      const SizedBox(height: 18),
      const Divider(height: 1),
      const SizedBox(height: 14),
      Text(
        bound ? 'الجهاز اترط بالقايمة' : 'اربط الـIP ده بجهاز في القايمة',
        style: TextStyle(
            fontWeight: FontWeight.bold, color: colors.onSurface, fontSize: 13),
      ),
      const SizedBox(height: 6),
      Text(
        'عشان الجهاز يظهر "متصل" في الشاشة ويشتغل عليه الوقت، اختاره من القايمة واحفظ.',
        style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<int>(
        initialValue: _boundDeviceId,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'الجهاز',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          for (final d in _bindableDevices)
            DropdownMenuItem(
              value: (d['id'] as num?)?.toInt(),
              child: Text(
                '${d['name'] ?? 'جهاز'}${(d['ip']?.toString().isNotEmpty ?? false) ? '  (${d['ip']})' : ''}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _bindBusy
            ? null
            : (id) {
                final d = _bindableDevices.firstWhere(
                  (e) => (e['id'] as num?)?.toInt() == id,
                  orElse: () => const {},
                );
                if (d.isNotEmpty) _bindTo(Map<String, dynamic>.from(d));
              },
      ),
      if (_bindBusy) ...[
        const SizedBox(height: 10),
        const Center(
            child: SizedBox(
                height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      ],
      if (_bindMsg != null) ...[
        const SizedBox(height: 8),
        Text(_bindMsg!,
            style: TextStyle(
                fontSize: 12,
                color: bound ? Colors.green : colors.error,
                fontWeight: FontWeight.w600)),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 2,
          bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(colors),
              const SizedBox(height: 14),
              if (_console != null) ...[
                ..._controlPanel(colors),
                ..._assignDeviceView(colors),
              ] else if (_linking)
                ..._linkingView(colors)
              else
                ..._discoverView(colors),
              if (_error != null) ...[
                const SizedBox(height: 14),
                _errorBox(_error!),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(ColorScheme colors) {
    final linked = _console != null;
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(linked ? Icons.sports_esports : Icons.wifi_tethering,
              color: colors.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(linked ? 'التحكم في الجهاز' : 'ربط جهاز جديد',
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800)),
              Text(
                linked
                    ? '${_ip.text}  ·  ${_type.toUpperCase()}'
                    : 'التطبيق هيلاقي البلايستيشن على الواي فاي ويركّب نفسه — من غير كمبيوتر ولا نت',
                style: TextStyle(
                    color: colors.onSurfaceVariant, fontSize: 12, height: 1.4),
                textDirection: linked ? TextDirection.ltr : null,
                textAlign: linked ? TextAlign.start : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===== discover / pick =====
  List<Widget> _discoverView(ColorScheme colors) {
    return [
      // Device type as two clear cards (like the competitor, cleaner).
      Row(
        children: [
          Expanded(
              child: _typeCard(colors,
                  value: 'ps4',
                  title: 'بلايستيشن 4',
                  subtitle: 'معدّل · GoldHEN')),
          const SizedBox(width: 10),
          Expanded(
              child: _typeCard(colors,
                  value: 'ps5',
                  title: 'بلايستيشن 5',
                  subtitle: 'معدّل · jailbreak')),
        ],
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: _busy ? null : _scan,
        style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14)),
        icon: _scanning
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.wifi_find),
        label: Text(_scanning ? 'بدوّر على الجهاز…' : 'ابحث عن الجهاز في الشبكة',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      ),
      if (_scanProgress != null) ...[
        const SizedBox(height: 8),
        Text(_scanProgress!,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5)),
      ],
      if (_found.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('لقينا ${_found.length} جهاز — اختار اللي عايز تربطه:',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(height: 8),
        for (final p in _found) _foundTile(colors, p),
      ],
      const SizedBox(height: 14),
      // Manual IP (collapsed by default).
      if (!_manual)
        Align(
          alignment: Alignment.center,
          child: TextButton.icon(
            onPressed: _busy ? null : () => setState(() => _manual = true),
            icon: const Icon(Icons.keyboard_outlined, size: 18),
            label: const Text('مش لاقيه؟ اكتب الـ IP يدوي'),
          ),
        )
      else ...[
        TextField(
          controller: _ip,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'IP الجهاز على الشبكة',
            hintText: '192.168.1.20',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.lan_outlined),
          ),
          onSubmitted: (v) => _link(v.trim(), _type),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _busy ? null : () => _link(_ip.text.trim(), _type),
          style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.link),
          label: const Text('اربط الجهاز ده',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ],
    ];
  }

  Widget _typeCard(ColorScheme colors,
      {required String value,
      required String title,
      required String subtitle}) {
    final selected = _type == value;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _busy ? null : () => setState(() => _type = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: .14)
              : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colors.primary : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Column(
          children: [
            Icon(Icons.videogame_asset,
                color: selected ? colors.primary : colors.onSurfaceVariant),
            const SizedBox(height: 6),
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 14)),
            const SizedBox(height: 2),
            Text(subtitle,
                style: TextStyle(
                    color: colors.onSurfaceVariant, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _foundTile(ColorScheme colors, PayloadInfo p) {
    final isPs5 = p.platform == 'ps5';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: CircleAvatar(
          backgroundColor: const Color(0xff2fd27a).withValues(alpha: .18),
          child: const Icon(Icons.sports_esports, color: Color(0xff2fd27a)),
        ),
        title: Text(
          '${isPs5 ? 'PS5' : 'PS4'}${p.name.isNotEmpty ? ' · ${p.name}' : ''} معدّل',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(p.ip, textDirection: TextDirection.ltr),
        trailing: FilledButton(
          onPressed:
              _busy ? null : () => _link(p.ip, isPs5 ? 'ps5' : 'ps4'),
          child: const Text('اربط'),
        ),
      ),
    );
  }

  // ===== linking log =====
  List<Widget> _linkingView(ColorScheme colors) {
    final failed = _log.any((s) => s.state == _StepState.error);
    return [
      Container(
        constraints: const BoxConstraints(maxHeight: 220),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Scrollbar(
          controller: _logScroll,
          child: ListView.separated(
            controller: _logScroll,
            shrinkWrap: true,
            itemCount: _log.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => _logRow(colors, _log[i]),
          ),
        ),
      ),
      const SizedBox(height: 14),
      if (failed)
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _linking = false;
                          _log.clear();
                        }),
                icon: const Icon(Icons.arrow_back),
                label: const Text('رجوع'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed:
                    _busy ? null : () => _link(_ip.text.trim(), _type),
                icon: const Icon(Icons.refresh),
                label: const Text('جرّب تاني'),
              ),
            ),
          ],
        ),
    ];
  }

  Widget _logRow(ColorScheme colors, _LogStep s) {
    final Widget icon = switch (s.state) {
      _StepState.active => const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2)),
      _StepState.done =>
        const Icon(Icons.check_circle, color: Color(0xff2fd27a), size: 20),
      _StepState.error =>
        const Icon(Icons.error, color: Color(0xffff4d5e), size: 20),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        icon,
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            s.text,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              fontWeight:
                  s.state == _StepState.active ? FontWeight.w700 : FontWeight.w500,
              color: s.state == _StepState.error
                  ? const Color(0xffff8a94)
                  : colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  // ===== control panel (after link) =====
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
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              colors.primary.withValues(alpha: .16),
              colors.surfaceContainerHighest,
            ],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [_statusChip(colors, state)],
            ),
            const SizedBox(height: 10),
            Text(remText(),
                style: TextStyle(
                    fontSize: 46,
                    fontWeight: FontWeight.w900,
                    color: colors.primary,
                    height: 1.0)),
            const SizedBox(height: 4),
            Text(running ? 'الوقت المتبقي' : 'مفيش جلسة شغّالة',
                style:
                    TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      if (!running) ...[
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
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
                label: Text('$m د'),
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
          label: const Text('افتح وقت',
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
          color: color.withValues(alpha: .18),
          borderRadius: BorderRadius.circular(999)),
      child: Text(label,
          style: TextStyle(
              color: color, fontWeight: FontWeight.w800, fontSize: 12.5)),
    );
  }

  Widget _errorBox(String msg) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x22ff4d5e),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x55ff4d5e)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, color: Color(0xffff8a94), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(msg,
                  style: const TextStyle(
                      color: Color(0xffff8a94),
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      height: 1.4)),
            ),
          ],
        ),
      );
}
