// Devices: LAN discovery, add/edit, pairing.
part of '../../main.dart';

class DiscoverySheet extends StatefulWidget {
  const DiscoverySheet({required this.api, super.key});
  final ShopApi api;
  @override
  State<DiscoverySheet> createState() => _DiscoverySheetState();
}

class _DiscoverySheetState extends State<DiscoverySheet> {
  RawDatagramSocket? socket;
  StreamSubscription<RawSocketEvent>? events;
  Timer? timer;
  final Map<String, Map<String, dynamic>> found = {};
  String note = 'بندوّر على أجهزة على نفس الواي فاي…';
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(scan());
  }

  Future<void> scan() async {
    // Browsers cannot listen for UDP; the native apps (Android/iOS/Windows) do the LAN scan.
    if (kIsWeb) return;
    try {
      final next = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        34290,
        reuseAddress: true,
      );
      if (!mounted) {
        next.close();
        return;
      }
      socket = next;
      events = next.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          Datagram? packet;
          while ((packet = next.receive()) != null) {
            try {
              final current = packet!;
              if (current.data.length > 2048) continue;
              final data = jsonDecode(utf8.decode(current.data));
              if (data is! Map || data['service'] != 'playtime-guard') continue;
              final port = data['port'];
              if (port is! int || port < 1 || port > 65535) continue;
              final address = '${current.address.address}:$port';
              final name = data['name']?.toString() ?? 'PlayStation';
              if (mounted && (found.containsKey(address) || found.length < 64))
                setState(
                  () => found[address] = {
                    'name': name.length > 60 ? name.substring(0, 60) : name,
                    'ip': current.address.address,
                    'port': port,
                  },
                );
            } catch (_) {
              /* Ignore irrelevant LAN traffic. */
            }
          }
        },
        onError: (Object _) {
          if (mounted)
            setState(
              () => note = 'مقدرناش نسمع الشبكة. اتأكد من إذن الشبكة المحلية.',
            );
        },
      );
      timer = Timer(const Duration(seconds: 12), () {
        socket?.close();
        if (mounted)
          setState(
            () => note = found.isEmpty
                ? 'مفيش أجهزة ظهرت. اتأكد إنك على نفس الواي فاي، أو ضيف الجهاز بإيدك.'
                : 'البحث خلص. اضغط "أضف واربط" على الجهاز اللي عايزه.',
          );
      });
    } catch (_) {
      if (mounted)
        setState(
          () => note = 'مقدرناش نفتح البحث. اتأكد من إذن الشبكة المحلية.',
        );
    }
  }

  Future<void> addManual({bool search = false}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => DeviceFormSheet(api: widget.api, autoScan: search),
    );
    if (saved == true && mounted) Navigator.pop(context, true);
  }

  Future<void> pair(Map<String, dynamic> device) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        timeout: const Duration(seconds: 90),
        '/api/devices/pair-found',
        body: {
          'name': device['name'],
          'ip': device['ip'],
          'port': device['port'],
        },
      );
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نربط الجهاز';
        });
      }
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    unawaited(events?.cancel());
    socket?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              iconChip(colors, Icons.wifi_find, size: 34),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'إضافة جهاز',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
                tooltip: 'إغلاق',
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Main path: find any modded PS4 (GoldHEN) or PS5 (etaHEN) on the shop network and link it in one go.
          FilledButton.icon(
            onPressed: busy ? null : () => addManual(search: true),
            icon: const Icon(Icons.wifi_find),
            label: const Text('بحث عن PS4 / PS5 معدّل'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
          const SizedBox(height: 10),
          Text(note, style: const TextStyle(fontSize: 12)),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: TextStyle(color: colors.error)),
            ),
          for (final device in found.values)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: ListTile(
                leading: iconChip(colors, Icons.sports_esports_outlined),
                title: Text(device['name']?.toString() ?? ''),
                subtitle: Text(
                  '${device['ip']}:${device['port']}',
                  textDirection: TextDirection.ltr,
                ),
                trailing: FilledButton(
                  onPressed: busy ? null : () => pair(device),
                  child: const Text('أضف واربط'),
                ),
              ),
            ),
          const SizedBox(height: 14),
          const Divider(),
          const SizedBox(height: 6),
          const Text(
            'الجهاز مش ظاهر؟ ضيفه بإيدك وبعدين اربطه من إدارة الأجهزة.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: busy ? null : addManual,
            icon: const Icon(Icons.add),
            label: const Text('إضافة جهاز يدوي'),
          ),
        ],
      ),
    );
  }
}

class DeviceFormSheet extends StatefulWidget {
  const DeviceFormSheet({
    required this.api,
    this.device,
    this.autoScan = false,
    super.key,
  });
  final ShopApi api;
  final bool autoScan;
  final Map<String, dynamic>? device;
  @override
  State<DeviceFormSheet> createState() => _DeviceFormSheetState();
}

class _DeviceFormSheetState extends State<DeviceFormSheet> {
  late final TextEditingController name;
  late final TextEditingController rate;
  late final TextEditingController minutes;
  late final TextEditingController doubleRate;
  late final TextEditingController multiRate;
  late final TextEditingController ip;
  late final TextEditingController sortOrder;
  late String type;
  String? linkStatus;
  int? createdId; // set when a new device was created by search + auto link
  String? error;
  bool busy = false;
  bool get editing => widget.device != null;

  @override
  void initState() {
    super.initState();
    final device = widget.device;
    name = TextEditingController(text: device?['name']?.toString() ?? '');
    rate = TextEditingController(text: egpNumber(device?['hourlyRate']));
    minutes = TextEditingController(text: '${device?['defaultMinutes'] ?? 60}');
    doubleRate = TextEditingController(
      text: device?['doubleRate'] == null
          ? ''
          : egpNumber(device?['doubleRate']),
    );
    multiRate = TextEditingController(
      text: device?['multiRate'] == null ? '' : egpNumber(device?['multiRate']),
    );
    ip = TextEditingController(text: device?['ip']?.toString() ?? '');
    sortOrder = TextEditingController(
        text: device?['sortOrder'] == null ? '' : '${device!['sortOrder']}');
    type = device?['type']?.toString() ?? 'ps4';
    if (widget.autoScan)
      WidgetsBinding.instance.addPostFrameCallback((_) => scan());
  }

  @override
  void dispose() {
    name.dispose();
    rate.dispose();
    minutes.dispose();
    doubleRate.dispose();
    multiRate.dispose();
    ip.dispose();
    sortOrder.dispose();
    super.dispose();
  }

  Future<void> save({bool close = true}) async {
    if (busy) return;
    final deviceName = name.text.trim();
    final rateValue = type == 'cafe' ? 0.0 : double.tryParse(
      asciiDigits(rate.text).trim().replaceAll(',', '.'),
    );
    final minutesValue = type == 'cafe' ? 60 : int.tryParse(asciiDigits(minutes.text).trim());
    String? problem;
    bool validOptional(TextEditingController c) {
      final raw = asciiDigits(c.text).trim().replaceAll(',', '.');
      if (raw.isEmpty) return true;
      final n = double.tryParse(raw);
      return n != null && n.isFinite && n >= 0 && n <= 10000 && (n * 100 - (n * 100).round()).abs() < .00001;
    }
    final ps = type == 'ps4' || type == 'ps5';
    if (deviceName.isEmpty || deviceName.length > 80) {
      problem = 'اكتب اسم الجهاز';
    } else if (rateValue == null || !rateValue.isFinite || (type != 'cafe' && rateValue <= 0) || rateValue > 10000) {
      problem = 'سعر الساعة لازم يكون رقم أكبر من صفر';
    } else if (ps && (!validOptional(doubleRate) || !validOptional(multiRate))) {
      problem = 'راجع أسعار الزوجي والمالتي (رقمان عشريان بحد أقصى)';
    } else if (minutesValue == null || minutesValue < 1 || minutesValue > 600) {
      problem = 'المدة الافتراضية من دقيقة لـ ٦٠٠';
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
          '/api/devices/${widget.device!['id']}',
          body: {
            'name': deviceName,
            'type': type,
            'hourlyRate': rateValue,
            'defaultMinutes': minutesValue,
            'doubleRate': ps ? optionalRate(doubleRate) : 0,
            'multiRate': ps ? optionalRate(multiRate) : 0,
            'sortOrder': int.tryParse(asciiDigits(sortOrder.text).trim()),
          },
          method: 'PUT',
        );
      } else {
        await widget.api.request(
          '/api/devices',
          body: {
            'name': deviceName,
            'type': type,
            'hourlyRate': rateValue,
            'defaultMinutes': minutesValue,
            'isVirtual': true,
            'doubleRate': ps ? optionalRate(doubleRate) : 0,
            'multiRate': ps ? optionalRate(multiRate) : 0,
          },
        );
      }
      if (mounted && close) Navigator.pop(context, true);
      if (mounted && !close) setState(() => busy = false);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نحفظ الجهاز';
        });
      }
    }
  }

  /// Empty = 0 = no automatic double/multi pricing for this device.
  double optionalRate(TextEditingController c) =>
      double.tryParse(asciiDigits(c.text).trim().replaceAll(',', '.')) ?? 0;

  /// Scans the shop network for PlayStations (GoldHEN FTP or a running CyberTime payload) and lets the
  /// owner pick one, so nobody has to look up or type an IP address.
  Future<void> scan() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      linkStatus = 'بندوّر على البلايستيشن في الشبكة… (حوالي 10 ثواني)';
    });
    try {
      List<Map<String, dynamic>> found;
      if (!kIsWeb) {
        // Scan the shop LAN from THIS device (works with a cloud server, which can't reach the LAN):
        // an active FTP probe finds a modded console even before the payload is on it, and the UDP
        // listen also catches any console already running our payload.
        final byIp = <String, Map<String, dynamic>>{};
        for (final p in await LocalConsole.scanSubnet()) {
          byIp[p.ip] = {'ip': p.ip, 'console': p.platform, 'health': false};
        }
        await for (final p
            in LocalConsole.discover(window: const Duration(seconds: 3))) {
          byIp[p.ip] = {'ip': p.ip, 'console': p.platform, 'health': true};
        }
        found = byIp.values.toList();
      } else {
        final res = await widget.api.request(
          '/api/discovery/first-link-scan',
          timeout: const Duration(seconds: 45),
          body: {},
        ) as Map<String, dynamic>;
        found = (res['found'] as List? ?? []).cast<Map<String, dynamic>>();
      }
      if (!mounted) return;
      setState(() {
        busy = false;
        linkStatus = null;
      });
      if (found.isEmpty) {
        setState(
          () => error = 'مالقيناش بلايستيشن. اتأكد إن الجهاز شغال ومعدّل وFTP مفعّل (PS4: GoldHEN ← FTP Server، PS5: etaHEN)، وإنه على نفس الراوتر.',
        );
        return;
      }
      final picked = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(
                  'لقينا ${found.length} جهاز',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final c in found)
                ListTile(
                  leading: Icon(
                    c['health'] == true
                        ? Icons.check_circle
                        : Icons.sports_esports_outlined,
                    color: c['health'] == true ? Colors.green : null,
                  ),
                  title: Text(
                    '${c['console'] == 'ps5'
                        ? 'PS5'
                        : c['console'] == 'ps4'
                        ? 'PS4'
                        : 'جهاز'} معدّل',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '${c['ip']}${c['health'] == true ? '  ·  سيبر تايم شغال عليه' : ''}',
                    textDirection: TextDirection.ltr,
                  ),
                  trailing: const Icon(Icons.link),
                  onTap: () => Navigator.pop(sheet, c),
                ),
            ],
          ),
        ),
      );
      if (picked != null && mounted) {
        setState(() {
          ip.text = picked['ip'] as String;
          if (picked['console'] == 'ps4' || picked['console'] == 'ps5')
            type = picked['console'] as String;
        });
        if (editing) { await save(close: false); if (error != null || busy) return; }
        await autoLink();
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          linkStatus = null;
          error = e is ApiError ? e.message : 'البحث ما كملش';
        });
      }
    }
  }

  /// One button: save the console address, send the payload, start it and pair it.
  /// What is actually running on the console, step by step (payload, version, plugin, game).
  Future<void> diagnose() async {
    final id = widget.device?['id'] ?? createdId;
    if (id == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.api.request(
        '/api/devices/$id/diagnostics',
        timeout: const Duration(seconds: 45),
      ) as Map<String, dynamic>;
      final checks = (res['checks'] as List? ?? [])
          .cast<Map<String, dynamic>>();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('فحص الجهاز'),
          content: SizedBox(
            width: 460,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in checks)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      c['ok'] == true
                          ? Icons.check_circle
                          : c['ok'] == false
                          ? Icons.cancel
                          : Icons.info_outline,
                      color: c['ok'] == true
                          ? Colors.green
                          : c['ok'] == false
                          ? Colors.red
                          : Colors.grey,
                    ),
                    title: Text('${c['name']}'),
                    subtitle: Text(
                      '${c['detail'] ?? ''}',
                      textDirection: TextDirection.rtl,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نفحص الجهاز',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> autoLink() async {
    if (busy) return;
    final address = asciiDigits(ip.text).trim();
    if (!LanLink.privateIp(address)) {
      setState(
        () => error = 'اكتب IP البلايستيشن (من إعدادات الشبكة في الجهاز)',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
      linkStatus = 'بنرفع البايلود ونشغّله على الجهاز…';
    });
    try {
      // A new device found by the search is created first (named for its type), then linked.
      var id = widget.device?['id'] ?? createdId;
      if (id == null) {
        final rateValue =
            double.tryParse(
              asciiDigits(rate.text).trim().replaceAll(',', '.'),
            ) ??
            25;
        final created = await widget.api.request(
          '/api/devices',
          body: {
            'name': name.text.trim().isEmpty
                ? '${type.toUpperCase()}-${address.split('.').last}'
                : name.text.trim(),
            'type': type,
            'hourlyRate': rateValue > 0 ? rateValue : 25,
            'defaultMinutes':
                int.tryParse(asciiDigits(minutes.text).trim()) ?? 60,
            'doubleRate': optionalRate(doubleRate),
            'multiRate': optionalRate(multiRate),
          },
        ) as Map<String, dynamic>;
        id = created['id'];
        createdId = id as int?;
      }
      await widget.api.request(
        '/api/devices/$id/link/config',
        body: {'ip': address, 'port': 34288},
        method: 'PUT',
      );
      if (!kIsWeb && type == 'ps4') {
        final link = LanLink(onStep: (s) { if (mounted) setState(() => linkStatus = s); });
        final result = await link.linkDevice(ip: address, type: type, pluginOnly: true);
        if (!result.ok) throw ApiError(0, result.error ?? 'الربط ما كملش');
        final setup = await widget.api.request('/api/devices/$id/link/relay', body: {}) as Map;
        final key = setup['key'] as String;
        await LanLink.prepareRelay(address, key);
        // The main shop board performs the first poll when this sheet closes.
        if (mounted) setState(() { busy = false; linkStatus = 'تم التثبيت والتحقق من الهوية. حالة الشبكة تظهر على لوحة الأجهزة بعد الرجوع؛ لا تحتاج فتح لعبة.'; });
        return;
      } else if (!kIsWeb && type == 'ps5') {
        // Upload + launch the payload from THIS device over the LAN. The cloud server can't reach
        // the shop's consoles, so linking happens client-side; the device itself (name, price, IP)
        // is already registered on the server above.
        final link = LanLink(onStep: (s) {
          if (mounted) setState(() => linkStatus = s);
        });
        final res = await link.linkDevice(ip: address, type: type);
        if (!res.ok || res.token == null) {
          if (type != 'ps4') throw ApiError(0, res.error ?? 'الربط ما كملش');
          if (mounted) setState(() => linkStatus = 'الخدمة لم ترد؛ بنجرب الربط المباشر من سيرفر المحل…');
          await widget.api.request('/api/devices/$id/link/auto', body: {},
            timeout: const Duration(seconds: 90));
        } else {
          if (mounted) setState(() => linkStatus = 'بفعّل الجهاز مع سيرفر المحل…');
          await widget.api.request('/api/devices/$id/link/config',
            method: 'PUT', body: {'ip': address, 'port': 34288, 'token': res.token});
          await widget.api.request('/api/devices/$id/link/pair', body: {},
            timeout: const Duration(seconds: 35));
        }
      } else {
        await widget.api.request(
          '/api/devices/$id/link/auto',
          body: {},
          timeout: const Duration(seconds: 90),
        );
      }
      if (mounted) setState(() => linkStatus = 'بنتظر أول نبضة من الجهاز…');
      final deadline = DateTime.now().add(const Duration(seconds: 35));
      bool fresh = false;
      do {
        final row = await widget.api.request('/api/devices/$id') as Map;
        final device = row['device'] is Map ? row['device'] as Map : row;
        fresh = device['paired'] == true && device['heartbeatFresh'] == true;
        if (fresh) break;
        await Future<void>.delayed(const Duration(seconds: 2));
      } while (mounted && DateTime.now().isBefore(deadline));
      if (!fresh) throw const ApiError(409, 'الرفع تم لكن السيرفر لم يستقبل نبضة مؤكدة. استخدم سيرفر المحل على نفس الواي فاي وافتح لعبة على PS4 لو الربط FTP فقط.');
      if (mounted) {
        setState(() {
          busy = false;
          linkStatus = 'اتربط ✓ السيرفر استقبل نبضة مؤكدة.';
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          linkStatus = null;
          error = e is ApiError ? e.message : 'الربط ما كملش';
        });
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
        child: SingleChildScrollView(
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
                      editing ? 'تعديل الجهاز' : 'جهاز جديد',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, createdId != null),
                    icon: const Icon(Icons.close),
                    tooltip: 'إغلاق',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'اسم الجهاز',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(builder: (context, constraints) {
                final count = constraints.maxWidth < 286 ? 2 : constraints.maxWidth < 540 ? 3 : 4;
                final width = (constraints.maxWidth - 8 * (count - 1)) / count;
                return Wrap(spacing: 8,runSpacing: 8,children: [
                  for (final entry in stationLabels.entries)
                    SizedBox(width: width, child: Semantics(
                      selected: type == entry.key,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.all(7),
                          backgroundColor: type == entry.key ? colors.primaryContainer : null,
                          foregroundColor: type == entry.key ? colors.onPrimaryContainer : colors.onSurface,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          side: BorderSide(color: type == entry.key ? colors.primary : colors.outlineVariant)),
                        onPressed: busy ? null : () => setState(() {
                          type = entry.key;
                          error = null;
                        }),
                        child: Column(mainAxisSize: MainAxisSize.min,children: [
                          DeviceArtwork(type: entry.key,height: 54),
                          const SizedBox(height: 6),
                          FittedBox(fit: BoxFit.scaleDown,child: Text(entry.value,style: const TextStyle(fontSize: 12))),
                        ]),
                      ),
                    )),
                ]);
              }),
              const SizedBox(height: 12),
              if (type == 'cafe')
                const Text('الترابيزة للطلبات فقط. الوقت مش بيتحسب على الفاتورة.')
              else
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: rate,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'سعر الساعة (ج.م)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: minutes,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'المدة الافتراضية',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              if (editing) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: sortOrder,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'ترتيب الجهاز (رقم العرض)',
                    hintText: '1، 2، 3…',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (type == 'ps4' || type == 'ps5') ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: doubleRate,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر الزوجي (يدوي فقط)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: multiRate,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'سعر المالتي (٣ أو ٤ دراعات)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'مع بلجن العدّ، دراع أو اتنين يفضلوا سنجل. ٣ أو ٤ دراعات لمدة ١٠ ثواني يفعّلوا المالتي لو سعره أعلى. فصل دراع ما بيقللش السعر.',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
              if (type == 'ps4' || type == 'ps5') ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: ip,
                        textDirection: TextDirection.ltr,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'IP البلايستيشن',
                          hintText: '192.168.1.50',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: busy ? null : autoLink,
                      icon: const Icon(Icons.link),
                      label: const Text('ربط تلقائي'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: busy ? null : scan,
                  icon: const Icon(Icons.wifi_find),
                  label: const Text('بحث عن البلايستيشن في الشبكة'),
                ),
                if ((widget.device?['id'] ?? createdId) != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: busy ? null : diagnose,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('فحص الجهاز'),
                  ),
                ],
                if (linkStatus != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      linkStatus!,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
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
                      onPressed: () =>
                          Navigator.pop(context, createdId != null),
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

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<Map<String, dynamic>>? devices;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final res = (await widget.api.request('/api/devices') as List)
          .cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          devices = res;
          error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الأجهزة',
        );
      }
    }
  }

  Future<void> edit(Map<String, dynamic>? device, {bool search = false}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) =>
          DeviceFormSheet(api: widget.api, device: device, autoScan: search),
    );
    if (saved == true && mounted) await load();
  }

  bool _switching=false;
  Future<void> standby(Map device,bool idle)async{
    if(_switching)return;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(idle?'قطع الاتصال · خمول':'إعادة الاتصال'),
      content:Text(idle?'اللعب هيفضل مفتوح من غير حساب، ولوحة الحساب هتختفي لحد إعادة الاتصال. الربط هيفضل محفوظ.':'هنرجّع التحكم ونقفل اللعب لحد فتح جلسة.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأكيد'))]));
    if(!mounted || ok!=true || _switching)return;
    _switching=true;
    var msg='تعذر تأكيد حالة الجهاز. راجع الراوتر والجهاز وأعد المحاولة.';
    try{
      final wire=ShopWire();
      await wire.refresh(force:true);
      if(wire.routes.isEmpty)throw const ApiError(0,'اتصل بشبكة المحل');
      final path="/api/router/${device['id']}";
      if(idle && device['heartbeatsEnabled']!=false){
        final rows=await widget.api.request('/api/relay/devices') as List;
        await wire.require(rows.where((r)=>r['id']==device['id']).toList());
      }
      final link=await widget.api.request('$path/standby',body:{}) as Map;
      final before=await wire.call(link);
      await wire.call(link,until:idle?-1:0);
      if(!idle)await widget.api.request('$path/wake',body:{});
      await Future<void>.delayed(const Duration(milliseconds:1400));
      final read=await wire.call(link);
      final ack=read.isNotEmpty && before!=read &&
          (idle ? read.contains(' locked=0 ') && read.contains(' panel_on=0 ') : read.contains(' locked=1 '));
      msg=ack?(idle?'خمول مؤكّد · اللعب مفتوح ولوحة الحساب مخفية':'التحكم رجع للجهاز'):
        'الأمر اتبعت، تأكيد البلجن لسه ما وصلش. راجع شاشة اللعب.';
    }catch(e){if(e is ApiError)msg=e.message;}
    finally{
      _switching=false;
      if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(msg)));await load();}
    }
  }

  Future<void> act(String path, String okText, {String? method}) async {
    try {
      await widget.api.request(path,
          method: method,
          body: method == 'DELETE' ? null : <String, dynamic>{});
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(okText)));
      }
      await load();
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is ApiError ? e.message : 'مقدرناش ننفذ الطلب'),
          ),
        );
      }
    }
  }

  bool _reordering = false;

  // Move a device up/down in the list and persist the new order (sortOrder = 1..N).
  // Only the devices whose position actually changed are sent to the server.
  Future<void> _move(int index, int delta) async {
    if (_reordering) return;
    final list = [...(devices ?? <Map<String, dynamic>>[])];
    final ni = index + delta;
    if (ni < 0 || ni >= list.length) return;
    final tmp = list[index];
    list[index] = list[ni];
    list[ni] = tmp;
    setState(() {
      _reordering = true;
      devices = list; // optimistic reorder
    });
    try {
      for (var i = 0; i < list.length; i++) {
        final want = i + 1;
        if ((list[i]['sortOrder'] as num?)?.toInt() != want) {
          list[i]['sortOrder'] = want;
          await widget.api.request(
            '/api/devices/${list[i]['id']}',
            method: 'PUT',
            body: {'sortOrder': want},
          );
        }
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is ApiError ? e.message : 'مقدرناش نحفظ الترتيب')),
        );
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = devices ?? <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة الأجهزة'),
        actions: [
          IconButton(
            tooltip: 'بحث عن PS4 / PS5 معدّل',
            onPressed: () => edit(null, search: true),
            icon: const Icon(Icons.wifi_find_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => edit(null),
        icon: const Icon(Icons.add),
        label: const Text('إضافة جهاز يدوي'),
      ),
      body: SafeArea(
        child: error != null
            ? Center(child: Text(error!))
            : devices == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: () => edit(null, search: true),
                    icon: const Icon(Icons.wifi_find_outlined),
                    label: const Text('بحث عن PS4 / PS5 معدّل'),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 6, 4, 12),
                    child: Text(
                      'بيدوّر على البلايستيشن المعدّل على نفس الواي فاي، وتختاره فيتضاف ويتربط لوحده.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  for (final (i, device) in rows.indexed)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: SizedBox(width: 40, child: DeviceArtwork(type: device['type']?.toString(), height: 42)),
                        title: Text(device['name']?.toString() ?? ''),
                        subtitle: Text(device['type']=='cafe' ? 'طلبات فقط' :
                          "${deviceTypeLabel(device['type'])} · ${egpLabel(device['hourlyRate'])}/ساعة"
                          " · ${device['isVirtual']==true ? 'يدوي' : device['online'] == true ? 'متصل' : 'مش متصل'}"),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 34, minHeight: 34),
                              tooltip: 'لفوق',
                              onPressed: (_reordering || i == 0)
                                  ? null
                                  : () => _move(i, -1),
                              icon: const Icon(Icons.keyboard_arrow_up),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 34, minHeight: 34),
                              tooltip: 'لتحت',
                              onPressed: (_reordering || i == rows.length - 1)
                                  ? null
                                  : () => _move(i, 1),
                              icon: const Icon(Icons.keyboard_arrow_down),
                            ),
                            PopupMenuButton<String>(
                          tooltip: 'خيارات',
                          onSelected: (value) {
                            if(value=='idle' || value=='wake')standby(device,value=='idle');
                            if (value == 'edit') edit(device);
                            if (value == 'unpair') {
                              act(
                                '/api/devices/${device['id']}/unpair',
                                'اتلغى الربط',
                              );
                            }
                            if (value == 'delete') {
                              act(
                                '/api/devices/${device['id']}',
                                'اتشال الجهاز',
                                method: 'DELETE',
                              );
                            }
                          },
                          itemBuilder: (_) => [
                            if(!kIsWeb && device['relay']==true && device['paired']==true)...[
                              PopupMenuItem(value:'idle',child:Text(device['heartbeatsEnabled']==false?'إعادة إرسال الخمول':'قطع الاتصال · خمول')),
                              if(device['heartbeatsEnabled']==false)const PopupMenuItem(value:'wake',child:Text('إعادة الاتصال')),
                            ],
                            PopupMenuItem(value: 'edit', child: Text('تعديل')),
                            PopupMenuItem(
                              value: 'unpair',
                              child: Text('إلغاء الربط'),
                            ),
                            PopupMenuItem(value: 'delete', child: Text('حذف')),
                          ],
                        ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
