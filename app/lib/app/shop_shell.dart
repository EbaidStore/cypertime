// Main shell: login, server connection, navigation, live board.
part of '../main.dart';

class ShopScreen extends StatefulWidget {
  const ShopScreen({
    required this.toggleTheme,
    required this.apiFactory,
    super.key,
  });
  final ShopApiFactory apiFactory;
  final ValueChanged<bool> toggleTheme;
  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> with WidgetsBindingObserver {
  final server = TextEditingController(text: defaultServer);
  final username = TextEditingController();
  final password = TextEditingController();
  final shopName = TextEditingController();
  final shopPhone = TextEditingController();
  final shopAddress = TextEditingController();
  final shopDevices = TextEditingController();
  final joinCode = TextEditingController();
  String entry = 'login';
  int filter = 0;
  Map<String, dynamic>? summary;
  final storage = const FlutterSecureStorage();
  late final syncCache = SyncCache(storage);
  // Offline-first: one controller holds the persistent op-queue + online/pending/failed state,
  // shared by every screen so mutations survive the local server being unreachable and replay
  // in order (idempotent) when it returns. The status banner listens to its notifiers.
  late final sync = SyncController();
  ShopApi? api;
  Map<String, dynamic>? profile;
  List<Map<String, dynamic>> devices = [];
  // In-app standalone sessions: for a LAN console the cloud server can't reach/pair, the APP itself is
  // the server — it opens, counts down and locks the console directly over the LAN and keeps the record
  // locally (synced to the cloud when it can). Keyed by device id. Only used when the server refuses.
  final Map<int, Map<String, dynamic>> _localSess = {};
  final List<Map<String, dynamic>> _localInvoices = []; // completed local sessions (today's local revenue)
  final Map<int, int> _pendingBill = {}; // deviceId → piastres owed, shown on the console until cleared
  // Scale control: with up to ~1000 consoles we never open 1000 FTP sockets at once. We walk them in
  // bounded batches, and a console that keeps failing its probe is backed off (checked less often) so a
  // room full of powered-off consoles doesn't stall the cycle for the ones that are actually on.
  static const int _probeBatch = 40; // max concurrent LAN connections per sweep step
  final Map<int, int> _probeMiss = {}; // deviceId → consecutive probe failures
  final Map<int, int> _probeSkip = {}; // deviceId → cycles to skip before re-probing a dead console
  int _reportCycle = 0;
  static const _localKey = 'ct-local-sessions-v1';
  // Out-of-control alarms: a siren + a banner when a device drops or is tampered with.
  List<Map<String, dynamic>> alarms = [];
  final Set<int> _sirened = {};
  final Set<int> _dismissed = {};
  bool _alarmsSeeded = false;
  AudioPlayer? _siren;
  Timer? _sirenStop;
  DateTime? savedAt;
  DateTime? validatedAt;
  String? error;
  bool loading = true, refreshing = false, stale = true, foreground = true;
  Timer? timer;
  int ticks = 0;
  int generation = 0;
  // Server discovery: the address is found automatically; typing it is an advanced option only.
  late final locator = ServerLocator(storage);
  Map<String, dynamic>? license;
  bool searching = false, advanced = false;
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(syncCache.load());
    unawaited(_loadLocal()); // restore any in-app local sessions from before a restart
    // Surface how many offline ops are waiting/failed as soon as the app opens.
    unawaited(sync.refreshCounts());
    unawaited(restore().then((_) {
      if (api != null) return null;
      // Under `flutter test` the LAN discovery scan never completes and its spinner would stop
      // pumpAndSettle from settling, so read the saved server address directly instead.
      return _inTest ? _useSavedServerForTest() : locate();
    }));
    unawaited(checkAppUpdate());
    // In widget tests a 1-second repeating setState would stop pumpAndSettle from ever settling,
    // so the periodic clock is skipped under `flutter test`; production always runs it.
    if (!_inTest) {
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !foreground || api == null) return;
        // Only repaint the live clock when a session is actually counting down.
        // When every device is idle/paused/open-time there is nothing to tick, so we
        // skip the per-second full board rebuild and save CPU/battery while the shop is quiet.
        _tickLocal(); // count down + auto-lock/bill any in-app local session
        final counting = devices.any((d) {
          final s = d['session'];
          return s is Map && s['state'] == 'running' && s['openTime'] != true;
        });
        if (counting || _localSess.isNotEmpty) setState(() {});
        if (ticks % 10 == 0) unawaited(refresh());
        if (ticks % 15 == 0) unawaited(reportLocalStatus());
        ticks++;
      });
    }
  }

  // True only under `flutter test`; used to skip the repeating timer so widget tests can settle.
  bool get _inTest {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      unawaited(refresh());
      unawaited(reportLocalStatus());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    _sirenStop?.cancel();
    _siren?.dispose();
    sync.dispose();
    server.dispose();
    username.dispose();
    password.dispose();
    shopName.dispose();
    shopPhone.dispose();
    shopAddress.dispose();
    shopDevices.dispose();
    joinCode.dispose();
    super.dispose();
  }

  // Asks the server for the latest published version and, if this build is older,
  // prompts the cashier to update. Mandatory updates (build < minBuild) can't be skipped.
  Future<void> checkAppUpdate() async {
    if (_updateChecked || kIsWeb) return; // the web app is always served fresh
    _updateChecked = true;
    final platform = Platform.isAndroid
        ? 'android'
        : Platform.isWindows
            ? 'windows'
            : null;
    if (platform == null) return;
    final base = defaultServer.isNotEmpty
        ? defaultServer
        : (api?.origin.origin ?? '');
    if (base.isEmpty) return;
    try {
      final info = await ShopApi(Uri.parse(base)).request(
        '/api/app/version?platform=$platform',
        timeout: const Duration(seconds: 8),
      );
      if (info is! Map) return;
      final build = (info['build'] as num?)?.toInt() ?? 0;
      final minBuild = (info['minBuild'] as num?)?.toInt() ?? 0;
      if (build <= kAppBuild) return; // already up to date
      final url = info['url']?.toString() ?? '';
      final ver = info['version']?.toString() ?? '';
      final notes = info['notes']?.toString() ?? '';
      final mandatory = kAppBuild < minBuild;
      if (!mounted) return;
      await _showUpdateDialog(ver, notes, url, mandatory);
    } catch (_) {
      // Update check never blocks using the app; ignore network/parse errors.
    }
  }

  Future<void> _showUpdateDialog(
      String ver, String notes, String url, bool mandatory) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: !mandatory,
      builder: (ctx) => PopScope(
        canPop: !mandatory,
        child: AlertDialog(
          icon: const Icon(Icons.system_update, size: 36),
          title: Text(mandatory ? 'تحديث مطلوب' : 'في تحديث جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ver.isNotEmpty
                    ? 'النسخة $ver متاحة (نسختك $kAppVersion).'
                    : 'في نسخة أحدث من البرنامج.',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (notes.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(notes.trim()),
              ],
              if (mandatory) ...[
                const SizedBox(height: 8),
                Text(
                  'لازم تحدّث عشان تكمّل استخدام البرنامج.',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            if (!mandatory)
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('بعدين'),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('حمّل التحديث'),
              onPressed: url.isEmpty
                  ? null
                  : () async {
                      final ok = await launchUrl(
                        Uri.parse(url),
                        mode: LaunchMode.externalApplication,
                      );
                      if (!mandatory && ok && ctx.mounted) {
                        Navigator.of(ctx).pop();
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  // Local-agent reporter: probe each real PS console on the shop LAN and tell the cloud which ones
  // are alive, so the dashboard shows "connected" even though the console only talks locally.
  Future<void> reportLocalStatus() async {
    if (kIsWeb) return;
    final client = api;
    if (client == null) return;
    final targets = devices
        .where((d) =>
            d['isVirtual'] != true &&
            (d['type'] == 'ps4' || d['type'] == 'ps5') &&
            (d['ip']?.toString().isNotEmpty ?? false))
        .toList();
    if (targets.isEmpty) return;
    final cycle = ++_reportCycle;
    final reports = <Map<String, dynamic>>[];

    // Drive ONE console: lock it unless a paid session is running with time left. Re-asserted every
    // cycle, so a console that rebooted re-locks itself and "no play without paid time" holds even
    // though the server can't reach the console.
    Future<void> drive(Map<String, dynamic> d) async {
      final type = '${d['type']}';
      final ip = d['ip'].toString();
      final session = d['session'] as Map?;
      final rem = (session?['remainingSeconds'] as num?)?.toInt() ?? 0;
      final state = '${session?['state'] ?? ''}';
      final running = session != null && state != 'ended' && rem > 0;
      final did = (d['id'] as num?)?.toInt();
      final bill = running ? 0 : (_pendingBill[did] ?? 0);
      final console = LocalConsole(
          ip: ip, type: type, fileMode: true, deviceName: '${d['name'] ?? ''}');
      try {
        await console.agentApply(
            locked: !running, seconds: running ? rem : 0, billPiastres: bill);
      } catch (_) {
      } finally {
        console.dispose();
      }
    }

    // Split into consoles to probe this cycle and ones we're backing off (powered-off / unreachable),
    // so a big room doesn't open all sockets at once nor keep hammering dead consoles every sweep.
    final toProbe = <Map<String, dynamic>>[];
    for (final d in targets) {
      final id = (d['id'] as num?)?.toInt() ?? -1;
      final skip = _probeSkip[id] ?? 0;
      if (skip > 0) {
        _probeSkip[id] = skip - 1;
        reports.add({'id': d['id'], 'online': false}); // known-dead, no socket spent
      } else {
        toProbe.add(d);
      }
    }

    // Probe + drive in bounded batches so at most _probeBatch LAN connections are open at a time.
    for (var i = 0; i < toProbe.length; i += _probeBatch) {
      final slice = toProbe.sublist(
          i, (i + _probeBatch).clamp(0, toProbe.length));
      await Future.wait(slice.map((d) async {
        final id = (d['id'] as num?)?.toInt() ?? -1;
        final alive = await _probeConsole(d['ip'].toString(), '${d['type']}');
        reports.add({'id': d['id'], 'online': alive});
        if (alive) {
          _probeMiss[id] = 0;
          _probeSkip[id] = 0;
          await drive(d);
        } else {
          final miss = (_probeMiss[id] ?? 0) + 1;
          _probeMiss[id] = miss;
          _probeSkip[id] = miss.clamp(1, 6); // back off up to ~6 sweeps (~90s) for dead consoles
        }
      }));
    }
    if (cycle != _reportCycle) return; // a newer sweep started; let it report
    // Only report when we actually reached at least one console (i.e. this device is on the shop
    // LAN); otherwise an off-site phone would wrongly mark every console offline.
    if (!reports.any((r) => r['online'] == true)) return;
    try {
      await client.request('/api/agent/report', body: {'devices': reports});
    } catch (_) {}
  }

  // A GoldHEN console has no HTTP agent — it is reachable iff its FTP answers (2121 for PS4, 1337 for PS5).
  Future<bool> _probeConsole(String ip, String type) async {
    final port = type == 'ps5' ? 1337 : 2121;
    Socket? s;
    try {
      s = await Socket.connect(ip, port,
          timeout: const Duration(seconds: 2));
      return true;
    } catch (_) {
      return false;
    } finally {
      s?.destroy();
    }
  }

  // ===== In-app standalone session engine (no server needed to control a LAN console) =====
  Future<void> _loadLocal() async {
    try {
      final raw = await storage.read(key: _localKey);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in (j['sessions'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(e as Map);
        _localSess[(m['deviceId'] as num).toInt()] = m;
      }
      for (final e in (j['invoices'] as List? ?? const [])) {
        _localInvoices.add(Map<String, dynamic>.from(e as Map));
      }
      final bills = j['bills'];
      if (bills is Map) {
        bills.forEach((k, v) {
          final id = int.tryParse('$k');
          if (id != null) _pendingBill[id] = (v as num).toInt();
        });
      }
    } catch (_) {}
  }

  Future<void> _saveLocal() async {
    try {
      await storage.write(
          key: _localKey,
          value: jsonEncode({
            'sessions': _localSess.values.toList(),
            'invoices': _localInvoices,
            'bills': _pendingBill.map((k, v) => MapEntry('$k', v)),
          }));
    } catch (_) {}
  }

  // Build the live session object the board/card reads, with a fresh remaining time.
  Map<String, dynamic> _liveLocal(Map<String, dynamic> ls) {
    final open = ls['openTime'] == true;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final startMs = (ls['startedAtMs'] as num?)?.toInt() ?? nowMs;
    // Elapsed counts up from the start for BOTH open-time and timed sessions, so the open-time
    // counter on the card actually moves (it reads elapsedSeconds).
    final elapsed = ((nowMs - startMs) / 1000).round();
    int rem = 0;
    if (!open) {
      final endMs = (ls['endsAtMs'] as num).toInt();
      rem = ((endMs - nowMs) / 1000).round();
      if (rem < 0) rem = 0;
    }
    // Open-time bill grows with the minutes actually played; timed keeps its stored total.
    final rate = (ls['rate'] as num?)?.toInt() ?? 0; // piastres/hour
    final total = open
        ? (rate * (elapsed / 3600)).round()
        : ((ls['total'] as num?)?.toInt() ?? 0);
    return {
      'id': ls['id'],
      'state': 'running',
      'openTime': open,
      'remainingSeconds': rem,
      'elapsedSeconds': elapsed < 0 ? 0 : elapsed,
      'plannedMinutes': ls['plannedMinutes'],
      'rate': ls['rate'],
      'total': total,
      '_local': true,
    };
  }

  // Re-inject local sessions onto the device rows after every refresh (the server overwrites `devices`).
  // If the server itself now reports a (non-local) session for a device, the server wins.
  void _overlayLocal() {
    for (final d in devices) {
      final id = (d['id'] as num?)?.toInt();
      if (id == null) continue;
      final s = d['session'];
      if (s is Map && s['_local'] != true) {
        _localSess.remove(id);
        continue;
      }
      final ls = _localSess[id];
      if (ls != null) d['session'] = _liveLocal(ls);
    }
  }

  // Called every second: refresh remaining time and auto-lock + bill any session whose time ran out.
  void _tickLocal() {
    if (_localSess.isEmpty) return;
    var changed = false;
    for (final id in _localSess.keys.toList()) {
      final ls = _localSess[id]!;
      if (ls['openTime'] == true) continue;
      final rem =
          (ls['endsAtMs'] as num).toInt() - DateTime.now().millisecondsSinceEpoch;
      if (rem <= 0) {
        _endLocal(id);
        changed = true;
      }
    }
    _overlayLocal();
    if (changed) unawaited(_saveLocal());
  }

  // End a local session: record a local invoice (today's revenue), clear the card, lock the console.
  void _endLocal(int deviceId) {
    final ls = _localSess.remove(deviceId);
    if (ls == null) return;
    final open = ls['openTime'] == true;
    final startMs = (ls['startedAtMs'] as num).toInt();
    final mins = open
        ? ((DateTime.now().millisecondsSinceEpoch - startMs) / 60000).ceil()
        : (ls['plannedMinutes'] as num).toInt();
    final rate = (ls['rate'] as num?)?.toInt() ?? 0; // piastres per hour
    final total = (rate * mins / 60).round();
    _localInvoices.add({
      'deviceId': deviceId,
      'minutes': mins,
      'total': total,
      'atMs': DateTime.now().millisecondsSinceEpoch,
    });
    if (total > 0) _pendingBill[deviceId] = total; // keep it on the console until the cashier clears it
    Map<String, dynamic>? dev;
    for (final d in devices) {
      if ((d['id'] as num?)?.toInt() == deviceId) {
        d['session'] = null;
        dev = d;
      }
    }
    if (dev != null) unawaited(_driveConsole(dev, locked: true, bill: total));
    unawaited(_saveLocal());
  }

  // Total of today's locally-recorded sessions (piastres), to add to the board's revenue figure.
  int _localRevenueToday() {
    final startOfDay =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)
            .millisecondsSinceEpoch;
    var sum = 0;
    for (final inv in _localInvoices) {
      if ((inv['atMs'] as num?)?.toInt() != null &&
          (inv['atMs'] as num).toInt() >= startOfDay) {
        sum += (inv['total'] as num?)?.toInt() ?? 0;
      }
    }
    return sum;
  }

  // Open a session entirely in-app for a reachable LAN console (used when the cloud server can't pair it).
  Future<bool> _openLocalSession(
      Map<String, dynamic> row, Map<String, dynamic> request) async {
    if (kIsWeb) return false;
    final id = (row['id'] as num?)?.toInt();
    final type = '${row['type']}';
    final ip = row['ip']?.toString() ?? '';
    if (id == null || (type != 'ps4' && type != 'ps5') || ip.isEmpty) {
      return false;
    }
    if (!await _probeConsole(ip, type)) return false;
    final mins = (request['minutes'] as num?)?.toInt();
    final open = mins == null;
    final rate = (request['rate'] as num?)?.toInt() ??
        (row['hourlyRate'] as num?)?.toInt() ??
        0;
    final now = DateTime.now();
    _localSess[id] = {
      'deviceId': id,
      'id': -now.millisecondsSinceEpoch,
      'openTime': open,
      'plannedMinutes': mins ?? 0,
      'rate': rate,
      'startedAtMs': now.millisecondsSinceEpoch,
      'endsAtMs':
          open ? 0 : now.add(Duration(minutes: mins)).millisecondsSinceEpoch,
      'total': 0,
    };
    _pendingBill.remove(id); // opening a new session clears the previous bill (it's been settled)
    await _saveLocal();
    _overlayLocal();
    if (mounted) setState(() {});
    await _driveConsole(row,
        locked: false, seconds: open ? 24 * 3600 : mins * 60);
    return true;
  }

  Future<void> restore() async {
    try {
      final raw = await storage.read(key: storageKey);
      if (!mounted || raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final time = DateTime.parse(data['savedAt'] as String);
      final age = DateTime.now().difference(time);
      if (age.isNegative ||
          age > const Duration(hours: 12) ||
          !validCachedSubscription(data['profile'], DateTime.now())) {
        await storage.delete(key: storageKey);
        return;
      }
      final restored = widget.apiFactory(
        ShopApi.parseOrigin(
          data['origin'] as String,
          allowLocalHttp: allowLocalHttp,
        ),
        token: data['token'] as String,
      );
      final cachedProfile = data['profile'] as Map<String, dynamic>;
      final cachedDevices = (data['devices'] as List)
          .cast<Map<String, dynamic>>();
      setState(() {
        api = restored;
        profile = cachedProfile;
        devices = cachedDevices;
        savedAt = time;
      });
      unawaited(refresh());
    } catch (_) {
      if (mounted)
        setState(() => error = 'مقدرناش نفتح النسخة المحفوظة. سجل دخول تاني.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  // Test-only: populate the server field from the saved address without the async LAN scan/spinner.
  Future<void> _useSavedServerForTest() async {
    try {
      final s = await storage.read(key: serverStorageKey);
      if (mounted && s != null && s.isNotEmpty) setState(() => server.text = s);
    } catch (_) {}
  }

  Future<void> locate() async {
    if (!mounted) return;
    setState(() => searching = true);
    final found = await locator.find();
    if (!mounted) return;
    setState(() {
      searching = false;
      if (found != null) server.text = found;
    });
  }

  Future<void> login() async {
    if (loading) return;
    if (server.text.trim().isEmpty) {
      setState(() {
        advanced = true;
        error = 'مالقيناش سيرفر المحل على الشبكة. اتأكد إن الجهاز على واي فاي المحل، أو اكتب العنوان.';
      });
      return;
    }
    if (username.text.trim().isEmpty ||
        password.text.isEmpty ||
        (entry == 'owner' && shopName.text.trim().isEmpty) ||
        (entry == 'staff' && joinCode.text.trim().isEmpty)) {
      setState(() => error = 'كمّل البيانات الأول');
      return;
    }
    if (entry != 'login' && password.text.length < 10) {
      setState(() => error = 'اختار كلمة سر ١٠ حروف أو أكتر');
      return;
    }
    setState(() {
      error = null;
      loading = true;
    });
    try {
      final origin = ShopApi.parseOrigin(
        server.text,
        allowLocalHttp: allowLocalHttp,
      );
      unawaited(
        locator.remember(origin.toString().replaceAll(RegExp(r'/$'), '')),
      );
      final res =
          await widget
                  .apiFactory(origin)
                  .request(
                    entry == 'login'
                        ? '/api/auth/login'
                        : '/api/auth/register/$entry',
                    body: {
                      'username': username.text.trim(),
                      'password': password.text,
                      if (entry == 'owner') 'shopName': shopName.text.trim(),
                      if (entry == 'owner') 'phone': shopPhone.text.trim(),
                      if (entry == 'owner') 'address': shopAddress.text.trim(),
                      if (entry == 'owner')
                        'deviceCount': int.tryParse(shopDevices.text.trim()),
                      if (entry == 'staff') 'code': joinCode.text.trim(),
                    },
                  )
              as Map<String, dynamic>;
      if (!mounted) return;
      final user = res['user'] as Map<String, dynamic>;
      if (user['role'] != 'owner' &&
          user['role'] != 'cashier' &&
          user['role'] != 'platform')
        throw const FormatException('استخدم حساب صاحب محل أو استاف');
      password.clear();
      setState(() {
        api = widget.apiFactory(origin, token: res['token'] as String);
        profile = res;
        stale = true;
      });
      await refresh();
      if (mounted && api != null && res['shopCode'] is String) {
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('كود انضمام الاستاف'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'احتفظ بالكود وشاركه بس مع الاستاف اللي عايزهم ينضموا.',
                ),
                const SizedBox(height: 12),
                SelectableText(
                  res['shopCode'] as String,
                  textDirection: TextDirection.ltr,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('تمام'),
              ),
            ],
          ),
        );
      }
    } on Object catch (e) {
      if (mounted)
        setState(
          () => error = e is ApiError
              ? e.message
              : e is FormatException
              ? e.message
              : 'مقدرناش نتصل بالسيرفر. اتأكد من العنوان والنت.',
        );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> clear({String? reason}) async {
    if (!mounted) return;
    setState(() {
      ++generation;
      api = null;
      profile = null;
      devices = [];
      savedAt = null;
      validatedAt = null;
      stale = true;
      refreshing = false;
      error = reason;
    });
    try {
      await storage.delete(key: storageKey);
      await syncCache.clear();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر مسح بيانات الدخول المحفوظة');
    }
  }

  Future<void> refresh() async {
    final client = api;
    final guard = generation;
    if (!mounted || refreshing || client == null) return;
    setState(() => refreshing = true);
    try {
      final me = await client.request('/api/auth/me') as Map<String, dynamic>;
      final rows = (await client.request('/api/devices') as List)
          .cast<Map<String, dynamic>>();
      if (!mounted || generation != guard) return;
      Map<String, dynamic>? stats;
      try {
        stats = await client.request(
          '/api/reports/summary',
        ) as Map<String, dynamic>;
      } catch (_) {
        /* This optional endpoint is absent from the demo. */
      }
      Map<String, dynamic>? lic;
      try {
        final res = await client.request('/api/license/status');
        if (res is Map<String, dynamic>) lic = res;
      } catch (_) {}
      List<Map<String, dynamic>> openAlarms = alarms;
      try {
        final res = await client.request('/api/alarms?open=true');
        if (res is List) openAlarms = res.cast<Map<String, dynamic>>();
      } catch (_) {}
      if (!mounted || generation != guard) return;
      final now = DateTime.now();
      setState(() {
        summary = stats;
        license = lic;
        profile = me;
        devices = rows;
        alarms = openAlarms;
        savedAt = now;
        validatedAt = now;
        stale = false;
        error = null;
        _overlayLocal(); // the server overwrote `devices` — re-apply any in-app local sessions
      });
      handleAlarms();
      // A successful refresh proves the server is reachable → drain any queued offline ops
      // (in order, idempotent). markOnline flips the banner and replays the queue.
      unawaited(sync.markOnline(client));
      // Keep the offline mirror (devices, café menu, settings, customers) warm for when the net drops.
      unawaited(syncCache.pull(client));
      // Cache only fields this preview displays; never store payload tokens or billing records.
      final snapshot = rows
          .map(
            (r) => {
              for (final k in ['id', 'name', 'online', 'type', 'hourlyRate'])
                k: r[k],
              if (r['session'] case final Map session)
                'session': {
                  for (final k in [
                    'state',
                    'remainingSeconds',
                    'plannedMinutes',
                    'rate',
                    'total',
                  ])
                    k: session[k],
                },
            },
          )
          .toList();
      try {
        await storage.write(
          key: storageKey,
          value: jsonEncode({
            'origin': client.origin.toString(),
            'token': client.token,
            'profile': {
              'user': {'role': (me['user'] as Map)['role']},
              'shop': {
                for (final key in ['name', 'expiresAt'])
                  key: (me['shop'] as Map)[key],
              },
            },
            'savedAt': now.toIso8601String(),
            'devices': snapshot,
          }),
        );
      } catch (_) {
        /* An online board remains usable if secure storage is unavailable. */
      }
      if (generation != guard) await storage.delete(key: storageKey);
    } on Object catch (e) {
      if (!mounted || generation != guard) return;
      if (e is ApiError && (e.status == 401 || e.status == 403)) {
        await clear(reason: e.message);
      } else {
        // Offline / server unreachable: fall back to the local mirror so the board still shows.
        if (devices.isEmpty && syncCache.deviceList.isNotEmpty) {
          setState(() => devices = syncCache.deviceList);
        }
        setState(() {
          stale = true;
          error = 'مفيش اتصال بالسيرفر — بيظهر آخر بيانات محفوظة';
        });
      }
    } finally {
      if (mounted && generation == guard) setState(() => refreshing = false);
    }
  }

  Future<void> logout() async {
    if (loading) return;
    final client = api;
    setState(() => loading = true);
    var remote = false;
    try {
      await client?.request('/api/auth/logout', body: {});
      remote = true;
    } catch (_) {
      /* Tell the user if we could only sign out locally. */
    }
    await clear(
      reason: remote
          ? null
          : 'خرجت من الموبايل، بس السيرفر ما أكدش إنه قفل تسجيل الدخول.',
    );
    if (mounted) setState(() => loading = false);
  }

  /// Bottom-nav destinations on phone: the daily essentials, then "المزيد".
  static const navItems = [
    (Icons.sports_esports_outlined, 'الأجهزة'),
    (Icons.inventory_2_outlined, 'المخزن'),
    (Icons.receipt_long_outlined, 'الفواتير'),
    (Icons.grid_view_outlined, 'المزيد'),
  ];

  void navigate(int i) {
    switch (i) {
      case 1:
        openStock();
      case 2:
        openInvoices();
      case 3:
        showSettings();
    }
  }

  bool wide = false;
  int columns = 2;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final connected = api != null;
    final width = MediaQuery.sizeOf(context).width;
    wide = width >= 900;
    columns = width >= 1500
        ? 4
        : width >= 1150
        ? 3
        : 2;
    // The platform owner (seller) gets the shops & activation-codes console.
    if (connected && isPlatform) {
      return PlatformAdminScreen(
        api: api!,
        onLogout: () {
          if (!(loading || refreshing)) logout();
        },
        toggleTheme: widget.toggleTheme,
      );
    }
    final deskConsole = connected && wide;
    return Scaffold(
      appBar: deskConsole
          ? null
          : AppBar(
              title: Text(
                connected
                    ? ((profile?['shop'] as Map?)?['name'] as String? ??
                          'الأجهزة')
                    : 'سيبر تايم',
              ),
              actions: [
                IconButton(
                  onPressed: () => widget.toggleTheme(
                    Theme.of(context).brightness == Brightness.dark,
                  ),
                  tooltip: 'تبديل المظهر',
                  icon: const Icon(Icons.contrast),
                ),
                if (connected)
                  IconButton(
                    onPressed: loading || refreshing ? null : logout,
                    tooltip: 'خروج',
                    icon: const Icon(Icons.logout),
                  ),
              ],
            ),
      bottomNavigationBar: connected && !wide
          ? NavigationBar(
              height: 66,
              selectedIndex: 0,
              backgroundColor: Theme.of(context).cardTheme.color,
              onDestinationSelected: navigate,
              destinations: [
                for (final (icon, label) in navItems)
                  NavigationDestination(icon: Icon(icon), label: label),
              ],
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            // Live connection + sync status: shows "شغّال أوفلاين", pending and failed
            // counts, and a "مزامنة الآن" retry. Hidden entirely while online with nothing queued.
            if (connected && api != null)
              SyncStatusBanner(
                controller: sync,
                onRetry: () => sync.sync(api!),
              ),
            Expanded(
              child: deskConsole
                  ? desktopConsole(colors)
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 540),
                        child: connected ? board(colors) : loginForm(colors),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void selectEntry(String value) => setState(() {
    entry = value;
    password.clear();
    error = null;
  });

  Widget loginForm(ColorScheme colors) {
    final title = entry == 'owner'
        ? 'تسجيل صاحب محل'
        : entry == 'staff'
        ? 'انضمام الاستاف'
        : 'تسجيل الدخول';
    final subtitle = entry == 'owner'
        ? 'سجّل محل جديد بحساب صاحب المحل.'
        : entry == 'staff'
        ? 'اطلب كود الانضمام من صاحب المحل.'
        : 'ادخل بحساب صاحب المحل أو الاستاف.';
    final action = loading
        ? 'لحظة…'
        : entry == 'owner'
        ? 'سجّل المحل'
        : entry == 'staff'
        ? 'انضم للمحل'
        : 'دخول';
    // Scroll only when the content is actually taller than the screen (small phones, or when the
    // keyboard is open). On a normal screen the card is centered and the page does NOT scroll — no
    // stray scrollbar / overscroll on the login page.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight - 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
              Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colors.primary,
                      Color.lerp(colors.primary, Colors.black, .28)!,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: colors.primary.withValues(alpha: .40),
                      blurRadius: 26,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: const Icon(Icons.sports_esports, color: Colors.white, size: 42),
              ),
              const SizedBox(height: 16),
              Text(
                'سيبر تايم',
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'إدارة صالة الألعاب',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              Card(
                elevation: 12,
                shadowColor: Colors.black.withValues(alpha: .22),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 26, 26, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 20),
                      serverStatus(colors),
                      const SizedBox(height: 16),
                      if (entry == 'owner') ...[
                        TextField(
                          controller: shopName,
                          decoration: const InputDecoration(
                            labelText: 'اسم المحل',
                            prefixIcon: Icon(Icons.storefront_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: shopPhone,
                          keyboardType: TextInputType.phone,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                            labelText: 'رقم الموبايل',
                            prefixIcon: Icon(Icons.phone_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: shopAddress,
                          decoration: const InputDecoration(
                            labelText: 'العنوان',
                            prefixIcon: Icon(Icons.location_on_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: shopDevices,
                          keyboardType: TextInputType.number,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                            labelText: 'عدد الأجهزة عندك',
                            prefixIcon: Icon(Icons.sports_esports_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (entry == 'staff') ...[
                        TextField(
                          controller: joinCode,
                          autocorrect: false,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                            labelText: 'كود انضمام الاستاف',
                            prefixIcon: Icon(Icons.key_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        controller: username,
                        decoration: const InputDecoration(
                          labelText: 'اسم المستخدم',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: password,
                        obscureText: true,
                        onSubmitted: (_) => login(),
                        decoration: const InputDecoration(
                          labelText: 'كلمة السر',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      const SizedBox(height: 20),
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          onPressed: loading ? null : login,
                          child: Text(
                            action,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (entry == 'login')
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: loading ? null : () => selectEntry('owner'),
                                child: const Text('صاحب محل جديد'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: loading ? null : () => selectEntry('staff'),
                                child: const Text('انضم كاستاف'),
                              ),
                            ),
                          ],
                        )
                      else
                        TextButton(
                          onPressed: loading ? null : () => selectEntry('login'),
                          child: const Text('رجوع لتسجيل الدخول'),
                        ),
                    ],
                  ),
                ),
              ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One quiet line instead of an address box. The field only appears under "إعداد متقدم".
  Widget serverStatus(ColorScheme colors) {
    final found = server.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (searching)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                found ? Icons.check_circle : Icons.wifi_find,
                size: 18,
                color: found ? Colors.green : colors.error,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                searching
                    ? 'بندوّر على سيرفر المحل…'
                    : found
                    ? 'متصل بسيرفر المحل'
                    : 'مالقيناش سيرفر المحل على الواي فاي',
                style: const TextStyle(fontSize: 13),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        // Actions sit on their own wrapping line so the status row can never
        // overflow on narrow phones (icon + text only above).
        if ((!searching && !found) || !kIsWeb)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: 4,
              children: [
                if (!searching && !found)
                  TextButton(
                      onPressed: locate, child: const Text('دوّر تاني')),
                if (!kIsWeb)
                  TextButton(
                    onPressed: () => setState(() => advanced = !advanced),
                    child: Text(advanced ? 'إخفاء' : 'إعداد متقدم'),
                  ),
              ],
            ),
          ),
        if (advanced) ...[
          const SizedBox(height: 6),
          TextField(
            controller: server,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'عنوان السيرفر',
              helperText: 'للدعم الفني أو سيرفر أونلاين (https)',
            ),
          ),
        ],
      ],
    );
  }

  // ===================== Desktop cashier console =====================

  /// Status derived once, shared by the grid cards and the side panel.
  ({int tone, String label, int secs, bool running, bool ended, bool idle})
  deviceStatus(Map row, bool old) {
    final session = row['session'] as Map?;
    final running = session?['state'] == 'running';
    final original = (session?['remainingSeconds'] as num?)?.toInt() ?? 0;
    final elapsed = (!old && running && validatedAt != null)
        ? DateTime.now().difference(validatedAt!).inSeconds.clamp(0, 25)
        : 0;
    final secs = (original - elapsed).clamp(0, 999999).toInt();
    final offline = row['online'] != true;
    final openTime = session?['openTime'] == true;
    final critical = running && !openTime && secs <= 60;
    final low = running && !openTime && secs <= 300;
    final ended = session?['state'] == 'ended';
    final label = offline
        ? 'غير متصل'
        : switch (session?['state']) {
            'running' =>
              critical
                  ? 'الوقت بيخلص'
                  : low
                  ? 'قرب يخلص'
                  : 'شغال',
            'paused' => 'موقوف مؤقت',
            'ended' => 'انتهت الجلسة',
            _ => 'متاح',
          };
    final tone = offline
        ? 3
        : ended
        ? 3
        : session?['state'] == 'paused'
        ? 2
        : critical
        ? 3
        : low
        ? 2
        : running
        ? 0
        : session == null
        ? 5
        : 0;
    return (
      tone: tone,
      label: label,
      secs: secs,
      running: running,
      ended: ended,
      idle: session == null && !offline,
    );
  }

  Future<void> quickExtend(int id, int minutes) async {
    final res = await call('/api/sessions/$id/extend', {'minutes': minutes});
    if (res != null) snack('زوّدت $minutes دقيقة');
  }

  Future<void> quickPauseResume(int id, bool pause) async {
    final res = await call(
      '/api/sessions/$id/${pause ? 'pause' : 'resume'}',
      {},
    );
    if (res != null) snack(pause ? 'الجلسة اتوقفت مؤقتًا' : 'الجلسة رجعت تشتغل');
  }

  static const _navyLight = Color(0xff162238);
  static const _navyDark = Color(0xff0b1324);

  Widget desktopConsole(ColorScheme colors) {
    final now = DateTime.now();
    final time = savedAt;
    final age = time == null ? null : now.difference(time);
    final expired =
        age == null ||
        age.isNegative ||
        age > const Duration(hours: 12) ||
        !validCachedSubscription(profile, now);
    final old = expired || stale || (age) > const Duration(seconds: 25);
    final shown = expired ? <Map<String, dynamic>>[] : devices;
    final online = shown.where((d) => d['online'] == true).length;
    final offline = shown.where((d) => d['online'] != true).length;
    final active = shown.where((d) => d['session'] != null).length;
    final free = shown
        .where((d) => d['online'] == true && d['session'] == null)
        .length;
    final filtered = shown.where((d) => switch (filter) {
      1 => d['online'] == true && d['session'] != null,
      2 => d['online'] == true && d['session'] == null,
      3 => d['online'] != true,
      _ => true,
    }).toList();
    final stats = old ? null : summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        consoleHeader(colors),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                alarmBanner(colors),
                consoleStats(colors, stats, offline, active, free),
                const SizedBox(height: 16),
                consoleToolbar(colors),
                const SizedBox(height: 14),
                Expanded(child: consoleGrid(colors, filtered, old, online)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget consoleHeader(ColorScheme colors) {
    final dark = colors.brightness == Brightness.dark;
    final navy = dark ? _navyDark : _navyLight;
    final shop = (profile?['shop'] as Map?)?['name'] as String? ?? 'سيبر تايم';
    final user = profile?['user'] as Map?;
    final who = user?['fullName'] as String? ?? '';
    final role = user?['role'] == 'owner' ? 'مدير المحل' : 'كاشير';
    final found = api != null;
    Widget action(String label, IconData icon, VoidCallback onTap) => Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: TextButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 17, color: Colors.white),
        label: Text(label, style: const TextStyle(color: Colors.white)),
        style: TextButton.styleFrom(
          backgroundColor: Colors.white.withValues(alpha: .10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      ),
    );
    return Container(
      color: navy,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xff3b82f6), Color(0xff2454c6)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.sports_esports,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(width: 11),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                shop,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'إدارة الصالة · $role',
                style: const TextStyle(color: Color(0xffb8c9df), fontSize: 11),
              ),
            ],
          ),
          const Spacer(),
          Icon(
            Icons.circle,
            size: 9,
            color: found ? const Color(0xff4ade80) : const Color(0xfff87171),
          ),
          const SizedBox(width: 6),
          Text(
            found ? 'متصل بالسيرفر' : 'مش متصل',
            style: TextStyle(
              color: found ? const Color(0xff86efac) : const Color(0xfffca5a5),
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (who.isNotEmpty) ...[
            const SizedBox(width: 14),
            Text(
              '$who · $role',
              style: const TextStyle(color: Color(0xffbed0e8), fontSize: 13),
            ),
          ],
          const Spacer(),
          if (!kIsWeb)
            action('ربط محلي', Icons.wifi_tethering,
                () => showLocalLinkSheet(context,
                    api: api,
                    devices: devices,
                    onBound: () {
                      unawaited(reportLocalStatus());
                      unawaited(refresh());
                    })),
          action('المخزن', Icons.inventory_2_outlined, openStock),
          if (hasPermission('revenue'))
            action('الإيراد', Icons.insights_outlined, openRevenue),
          action('الفواتير', Icons.receipt_long_outlined, openInvoices),
          action('المزيد', Icons.grid_view_outlined, showSettings),
          const SizedBox(width: 8),
          IconButton(
            onPressed: () => widget.toggleTheme(
              Theme.of(context).brightness == Brightness.dark,
            ),
            tooltip: 'تبديل المظهر',
            icon: const Icon(Icons.contrast, color: Colors.white),
          ),
          IconButton(
            onPressed: loading || refreshing ? null : logout,
            tooltip: 'خروج',
            icon: const Icon(Icons.logout, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget consoleStats(
    ColorScheme colors,
    Map? stats,
    int offline,
    int active,
    int free,
  ) {
    final dark = colors.brightness == Brightness.dark;
    Widget cell(IconData icon, String label, String value, int tone) {
      final (ink, surface) = tints(colors, tone);
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ink.withValues(alpha: dark ? .35 : .25)),
            boxShadow: dark
                ? [
                    BoxShadow(
                      color: ink.withValues(alpha: .14),
                      blurRadius: 20,
                      spreadRadius: -6,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: ink, size: 23),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: ink,
                      ),
                    ),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        cell(Icons.check_circle_outline, 'متاح دلوقتي', '$free', 5),
        const SizedBox(width: 12),
        cell(Icons.sports_esports_outlined, 'شغّالة دلوقتي', '$active', 0),
        const SizedBox(width: 12),
        cell(
          Icons.account_balance_wallet_outlined,
          'إيراد النهاردة',
          (stats == null && _localRevenueToday() == 0)
              ? '—'
              : egpLabel(((stats?['todayTotal'] as num?)?.toInt() ?? 0) + _localRevenueToday()),
          1,
        ),
      ],
    );
  }

  Widget consoleToolbar(ColorScheme colors) {
    return Row(
      children: [
        Text(
          'أجهزة المحل',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(width: 16),
        for (final (i, label) in ['الكل', 'شغال', 'متاح', 'غير متصل'].indexed)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: ChoiceChip(
              showCheckmark: false,
              shape: const StadiumBorder(),
              label: Text(label),
              selected: filter == i,
              onSelected: (_) => setState(() => filter = i),
            ),
          ),
        const Spacer(),
        OutlinedButton.icon(
          onPressed: refreshing ? null : refresh,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('تحديث'),
        ),
        // Device linking is a LAN operation (scan + FTP) — only on the native apps (phone/desktop),
        // never on the web dashboard, which can't reach the shop LAN. Keep the board clean on the web.
        if (!kIsWeb) ...[
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            onPressed: openSearch,
            icon: const Icon(Icons.wifi_find_outlined, size: 18),
            label: const Text('ربط الأجهزة'),
          ),
        ],
      ],
    );
  }

  Widget consoleGrid(
    ColorScheme colors,
    List<Map<String, dynamic>> filtered,
    bool old,
    int online,
  ) {
    if (filtered.isEmpty) {
      return Center(
        child: Text(
          'مفيش أجهزة بالفلتر ده',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      );
    }
    return LayoutBuilder(
      builder: (ctx, constraints) {
        // Stretch cards to fill the full width — no empty gap on the side.
        final cols = (constraints.maxWidth / 300).floor().clamp(1, 6);
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < filtered.length; i += cols)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var j = 0; j < cols; j++) ...[
                          if (j > 0) const SizedBox(width: 14),
                          Expanded(
                            child: i + j < filtered.length
                                ? consoleCard(colors, filtered[i + j], old)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (isOwner && api != null) ...[
                const SizedBox(height: 4),
                StorefrontCard(api: api!),
              ],
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Widget consoleCard(ColorScheme colors, Map<String, dynamic> row, bool old) {
    final dark = colors.brightness == Brightness.dark;
    final st = deviceStatus(row, old);
    final session = row['session'] as Map?;
    final (accent, surface) = tints(colors, st.tone);
    final name = row['name']?.toString() ?? 'جهاز';
    final typeLabel = deviceTypeLabel(row['type']);
    final canStart = row['online'] == true || row['isVirtual'] == true;
    final sid = (session?['id'] as num?)?.toInt();
    final openTime = session?['openTime'] == true;
    // Active (running/ending) cards glow in their status colour; idle/offline stay calm.
    final lively = session != null && row['online'] == true;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: lively
              ? accent.withValues(alpha: dark ? .55 : .40)
              : (dark ? ctBorderDark : const Color(0xffdbe4f0)),
          width: lively ? 1.5 : 1,
        ),
        boxShadow: lively && dark
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: .20),
                  blurRadius: 26,
                  spreadRadius: -6,
                ),
              ]
            : null,
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              iconChip(
                colors,
                deviceIcon(row['type']),
                tone: st.tone,
                size: 36,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      typeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: lively && dark
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: .5),
                            blurRadius: 12,
                            spreadRadius: -2,
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  st.label,
                  style: TextStyle(
                    color: dark ? const Color(0xff07122b) : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(
            child: RingClock(
              seconds: session == null || openTime ? null : st.secs,
              fraction: session == null
                  ? (st.idle ? 1 : 0)
                  : openTime
                  ? 1
                  : (() {
                      final planned =
                          (session['plannedMinutes'] as num?)?.toDouble() ?? 0;
                      return planned > 0 ? (st.secs / (planned * 60)) : 0.0;
                    }()),
              tone: st.tone,
              diameter: 128,
              centerText: session == null
                  ? (st.idle ? 'متاح' : 'مش متصل')
                  : openTime
                  ? 'وقت مفتوح'
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                'سعر الساعة ${egpLabel(session?['rate'] ?? row['hourlyRate'])}',
                style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
              ),
              const Spacer(),
              if (session != null)
                Text(
                  egpLabel(session['total']),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: colors.onSurface,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (session == null)
            SizedBox(
              height: 46,
              child: FilledButton.icon(
                onPressed: canStart ? () => startSession(row) : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 22),
                label: Text(
                  canStart ? 'ابدأ جلسة' : 'مش متصل',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: canStart
                      ? tints(colors, 5).$1
                      : null,
                  foregroundColor: const Color(0xff07122b),
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: FilledButton.icon(
                      onPressed: () => showSession(row, name),
                      icon: const Icon(Icons.point_of_sale, size: 19),
                      label: const Text(
                        'إنهاء وتحصيل',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    onPressed: sid == null ? null : () => quickExtend(sid, 15),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: const Text(
                      '+15 د',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget board(ColorScheme colors) {
    final time = savedAt;
    final now = DateTime.now();
    final age = time == null ? null : now.difference(time);
    final expired =
        age == null ||
        age.isNegative ||
        age > const Duration(hours: 12) ||
        !validCachedSubscription(profile, now);
    final old = expired || stale || age > const Duration(seconds: 25);
    final shown = expired ? <Map<String, dynamic>>[] : devices;
    final online = shown.where((d) => d['online'] == true).length;
    final active = shown.where((d) => d['session'] != null).length;
    final filtered = shown
        .where(
          (d) => switch (filter) {
            1 => d['online'] == true && d['session'] != null,
            2 => d['online'] == true && d['session'] == null,
            3 => d['online'] != true,
            _ => true,
          },
        )
        .toList();
    final stats = old ? null : summary;
    return RefreshIndicator(
      onRefresh: refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
          alarmBanner(colors),
          // LAN linking belongs on the phone/desktop apps, not the web dashboard.
          if (!kIsWeb)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton.icon(
                onPressed: () => showLocalLinkSheet(context,
                    api: api,
                    devices: devices,
                    onBound: () {
                      unawaited(reportLocalStatus());
                      unawaited(refresh());
                    }),
                icon: const Icon(Icons.wifi_tethering),
                label: const Text('ربط جهاز محليًا (ارفع البايلود من الفون)'),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12)),
              ),
            ),
          if (old)
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_off_outlined),
                title: Text(
                  expired
                      ? 'مفيش بيانات محفوظة صالحة'
                      : 'عرض نسخة محفوظة، مش حالة الأجهزة دلوقتي',
                ),
                subtitle: Text(
                  time == null
                      ? (error ?? 'بنحمّل البيانات من السيرفر')
                      : 'آخر تحديث: ${time.toLocal().toString().substring(0, 16)}',
                ),
                trailing: IconButton(
                  onPressed: refreshing ? null : refresh,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'تحديث',
                ),
              ),
            ),
          if (license?['required'] == true &&
              (license?['canStartSessions'] != true ||
                  license?['status'] == 'grace' ||
                  (license?['daysLeft'] as num? ?? 99) <= 5))
            Card(
              color: tints(
                colors,
                license?['canStartSessions'] == true ? 2 : 3,
              ).$2,
              child: ListTile(
                leading: Icon(
                  Icons.lock_clock_outlined,
                  color: tints(
                    colors,
                    license?['canStartSessions'] == true ? 2 : 3,
                  ).$1,
                ),
                title: Text(license?['message'] as String? ?? ''),
                trailing: FilledButton(
                  onPressed: openSubscription,
                  child: Text(
                    license?['status'] == 'unlicensed' ? 'تفعيل' : 'تجديد',
                  ),
                ),
              ),
            )
          else if (subscriptionWarning != null)
            Card(
              color: tints(colors, 2).$2,
              child: ListTile(
                leading: Icon(
                  Icons.workspace_premium_outlined,
                  color: tints(colors, 2).$1,
                ),
                title: Text(subscriptionWarning!),
                trailing: TextButton(
                  onPressed: openSubscription,
                  child: const Text('تجديد'),
                ),
              ),
            ),
          if (!old)
            statsGrid([
              stat(
                colors,
                Icons.account_balance_wallet_outlined,
                (stats == null && _localRevenueToday() == 0)
              ? '—'
              : egpLabel(((stats?['todayTotal'] as num?)?.toInt() ?? 0) + _localRevenueToday()),
                'إيراد اليوم',
              ),
              stat(
                colors,
                Icons.schedule,
                '$active',
                'جلسات شغالة دلوقتي',
                tone: 1,
              ),
              stat(
                colors,
                Icons.wifi,
                '$online من ${shown.length}',
                'جهاز متصل بالشبكة',
              ),
              InkWell(
                onTap: openAlarms,
                borderRadius: BorderRadius.circular(14),
                child: stat(
                  colors,
                  Icons.notifications_none,
                  '${stats?['openAlarms'] ?? '—'}',
                  'إنذارات مفتوحة',
                  tone: 2,
                ),
              ),
              stat(
                colors,
                Icons.local_cafe_outlined,
                '${stats?['lowStock'] ?? '—'}',
                'أصناف مخزونها قرب يخلص',
                tone: 2,
              ),
            ]),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'الأجهزة',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: openSearch,
                icon: const Icon(Icons.wifi_find_outlined, size: 18),
                label: const Text('بحث عن PS4 / PS5'),
              ),
            ],
          ),
          const SizedBox(height: 7),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (i, label) in [
                  'الكل',
                  'شغال',
                  'متاح',
                  'غير متصل',
                ].indexed)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      label: Text(label),
                      selected: filter == i,
                      onSelected: (_) => setState(() => filter = i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (!old && filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('مفيش أجهزة بالفِلتر ده'),
            ),
              ]),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, r) {
                  final i = r * columns;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var j = 0; j < columns; j++) ...[
                            if (j > 0) const SizedBox(width: 10),
                            Expanded(
                              child: i + j < filtered.length
                                  ? deviceCard(filtered[i + j], old, colors)
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
                childCount: (filtered.length + columns - 1) ~/ columns,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
          if (isOwner && api != null) ...[
            StorefrontCard(api: api!),
            const SizedBox(height: 6),
          ],
          if (isOwner)
            OutlinedButton.icon(
              onPressed: openDiscovery,
              icon: const Icon(Icons.wifi_find),
              label: const Text('إضافة جهاز أو اكتشافه على الواي فاي'),
            ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  /// Five summary tiles: one row on a PC, two per row on a phone.
  Widget statsGrid(List<Widget> tiles) {
    final per = wide ? tiles.length : 2;
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += per)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = 0; j < per; j++) ...[
                if (j > 0) const SizedBox(width: 10),
                Expanded(
                  child: i + j < tiles.length
                      ? tiles[i + j]
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
      ],
    );
  }

  String? get subscriptionWarning {
    final shop = profile?['shop'] as Map?;
    if (shop == null) return null;
    if (shop['expired'] == true) {
      return 'الاشتراك خلص. جدد عشان الشغل يكمل.';
    }
    final days = (shop['daysLeft'] as num?)?.toInt();
    if (days != null && days <= 3) return 'فاضل $days يوم في الاشتراك.';
    return null;
  }

  Future<void> openSearch() async {
    final client = api;
    if (client == null) return;
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => DeviceFormSheet(api: client, autoScan: true),
    );
    if (added == true) unawaited(refresh());
  }

  Future<void> openDiscovery() async {
    final client = api;
    if (client == null) return;
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => DiscoverySheet(api: client),
    );
    if (added == true) unawaited(refresh());
  }

  void pushScreen(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  // Alarm types that mean a device left control / may be theft -> siren + red banner.
  static const Set<String> _sirenTypes = {
    'offline_mid_session', 'lease_lost', 'control_lost', 'state_mismatch',
    'overtime_play', 'lock_unconfirmed', 'tamper', 'play_without_session', 'plugin_missing',
  };

  int _alarmId(Map<String, dynamic> a) => (a['id'] as num?)?.toInt() ?? -1;

  List<Map<String, dynamic>> get criticalAlarms =>
      alarms.where((a) => _sirenTypes.contains(a['type'])).toList();

  List<Map<String, dynamic>> get activeAlarms =>
      criticalAlarms.where((a) => !_dismissed.contains(_alarmId(a))).toList();

  void handleAlarms() {
    final live = criticalAlarms.map(_alarmId).toSet();
    // forget alarms that resolved so a future repeat sirens again
    _sirened.removeWhere((id) => !live.contains(id));
    _dismissed.removeWhere((id) => !live.contains(id));
    // On the first load don't blare for alarms that were already open (could be hours old,
    // or a console that was just asleep): show the banner, but only sound for events that
    // happen while the dashboard is open.
    if (!_alarmsSeeded) {
      _alarmsSeeded = true;
      _sirened.addAll(live);
      return;
    }
    final fresh = live.where((id) => !_sirened.contains(id)).toList();
    if (fresh.isNotEmpty) {
      _sirened.addAll(fresh);
      playSiren();
    } else if (live.isEmpty) {
      stopSiren();
    }
  }

  Future<void> playSiren() async {
    _sirenStop?.cancel();
    try {
      _siren ??= AudioPlayer();
      final p = _siren!;
      await p.setReleaseMode(ReleaseMode.loop);
      await p.stop();
      await p.play(AssetSource('siren.wav'), volume: 1.0);
      // stop after a while even if nobody acknowledges, so it doesn't run forever
      _sirenStop = Timer(const Duration(seconds: 20), stopSiren);
    } catch (_) {/* audio not available (e.g. browser blocked autoplay) -> banner still shows */}
  }

  void stopSiren() {
    _sirenStop?.cancel();
    _sirenStop = null;
    try {
      _siren?.stop();
    } catch (_) {}
  }

  Future<void> muteAlarms() async {
    stopSiren();
    final ids = criticalAlarms.map(_alarmId).toList();
    setState(() => _dismissed.addAll(ids));
    final client = api;
    if (client == null) return;
    for (final id in ids) {
      try {
        await client.request('/api/alarms/$id/ack', method: 'POST');
      } catch (_) {}
    }
  }

  Widget alarmBanner(ColorScheme colors) {
    final active = activeAlarms;
    if (active.isEmpty) return const SizedBox.shrink();
    final names = active
        .map((a) => (a['deviceName'] ?? a['device'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    final headline = active.length == 1
        ? (active.first['message']?.toString() ?? 'جهاز خرج من التحكم')
        : 'في ${active.length} أجهزة خرجت من التحكم';
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xff2a0e12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xffff4d5e), width: 1.4),
        boxShadow: const [BoxShadow(color: Color(0x55ff4d5e), blurRadius: 24, spreadRadius: 1)],
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(color: Color(0x33ff4d5e), shape: BoxShape.circle),
            child: const Icon(Icons.warning_amber_rounded, color: Color(0xffff6b7a), size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('🚨 إنذار',
                    style: TextStyle(
                        color: const Color(0xffff8a94), fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: .3)),
                const SizedBox(height: 3),
                Text(headline,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15.5)),
                if (names.isNotEmpty && active.length > 1) ...[
                  const SizedBox(height: 2),
                  Text(names.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withOpacity(.7), fontSize: 12.5)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: muteAlarms,
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xffff4d5e),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
            icon: const Icon(Icons.notifications_off_rounded, size: 18),
            label: const Text('سكّت', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  void openAlarms() {
    final client = api;
    if (client == null) return;
    pushScreen(AlarmsScreen(api: client));
  }

  void openSubscription() {
    final client = api;
    if (client == null) return;
    pushScreen(SubscriptionScreen(api: client, onChanged: refresh));
  }

  void openStock() {
    final client = api;
    if (client == null) return;
    pushScreen(
      StockScreen(
        api: client,
        canEdit: isOwner,
        canManage: hasPermission('stock'),
      ),
    );
  }

  void openInvoices() {
    final client = api;
    if (client == null) return;
    pushScreen(RecordsScreen(api: client, invoices: true));
  }

  void openRevenue() {
    final client = api;
    if (client == null) return;
    pushScreen(OperationsScreen(api: client));
  }

  void showSettings() {
    final shop = profile?['shop'] as Map?;
    final user = profile?['user'] as Map?;
    final client = api;
    if (client == null) return;
    pushScreen(
      Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: iconChip(
                      Theme.of(context).colorScheme,
                      Icons.storefront_outlined,
                    ),
                    title: const Text('المحل'),
                    subtitle: Text('${shop?['name'] ?? '—'}'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: iconChip(
                      Theme.of(context).colorScheme,
                      Icons.person_outline,
                    ),
                    title: const Text('نوع الحساب'),
                    subtitle: Text(
                      user?['role'] == 'owner' ? 'صاحب المحل' : 'استاف',
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: iconChip(
                      Theme.of(context).colorScheme,
                      Icons.dns_outlined,
                    ),
                    title: const Text('السيرفر'),
                    subtitle: Text(
                      client.origin.toString(),
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (isOwner ||
                ((user?['permissions'] as List?)?.contains('invoices') ??
                    false)) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.point_of_sale_outlined),
                  title: const Text('الورديات والخزنة'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () =>
                      pushScreen(ShiftsScreen(api: client, owner: isOwner)),
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('العملاء والعضويات'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () =>
                      pushScreen(CustomersScreen(api: client, owner: isOwner)),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (hasPermission('items'))
              Card(
                child: ListTile(
                  leading: const Icon(Icons.local_cafe_outlined),
                  title: const Text('طلبات الكافيه'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => pushScreen(CafeOrdersScreen(api: client)),
                ),
              ),
            if (isOwner)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.wifi),
                  title: const Text('أكواد الواي فاي'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => pushScreen(WifiPoolScreen(api: client)),
                ),
              ),
            if (hasPermission('revenue'))
              Card(
                child: ListTile(
                  leading: const Icon(Icons.show_chart),
                  title: const Text('تقارير التشغيل'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => pushScreen(OperationsScreen(api: client)),
                ),
              ),
            if (isOwner)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: const Text('المرتبات والسُلف'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => pushScreen(PayrollScreen(api: client)),
                ),
              ),
            if (isOwner) ...[
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: iconChip(
                        Theme.of(context).colorScheme,
                        Icons.sports_esports_outlined,
                      ),
                      title: const Text('إدارة الأجهزة'),
                      subtitle: const Text('إضافة، تعديل، ربط الأجهزة'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => pushScreen(DevicesScreen(api: client)),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: iconChip(
                        Theme.of(context).colorScheme,
                        Icons.group_outlined,
                      ),
                      title: const Text('الموظفين وكود الانضمام'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => pushScreen(StaffScreen(api: client)),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: iconChip(
                        Theme.of(context).colorScheme,
                        Icons.tune,
                      ),
                      title: const Text('إعدادات المحل'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => pushScreen(ShopSettingsScreen(api: client)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: iconChip(
                      Theme.of(context).colorScheme,
                      Icons.workspace_premium_outlined,
                    ),
                    title: const Text('الاشتراك'),
                    subtitle: Text(subscriptionWarning ?? 'الاشتراك شغال'),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: openSubscription,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: iconChip(
                      Theme.of(context).colorScheme,
                      Icons.notifications_none,
                      tone: 2,
                    ),
                    title: const Text('الإنذارات'),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: openAlarms,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: SwitchListTile(
                value: Theme.of(context).brightness == Brightness.dark,
                onChanged: (_) => widget.toggleTheme(
                  Theme.of(context).brightness == Brightness.dark,
                ),
                title: const Text('الوضع الداكن'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void showRecords(bool invoices) {
    final client = api;
    if (client == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => invoices
            ? RecordsScreen(api: client, invoices: true)
            : StockScreen(
                api: client,
                canEdit: isOwner,
                canManage: hasPermission('stock'),
              ),
      ),
    );
  }

  Widget deviceCard(Map<String, dynamic> row, bool old, ColorScheme colors) {
    final session = row['session'] as Map?;
    final running = session?['state'] == 'running';
    final original = (session?['remainingSeconds'] as num?)?.toInt() ?? 0;
    final elapsed = (!old && running && validatedAt != null)
        ? DateTime.now().difference(validatedAt!).inSeconds.clamp(0, 25)
        : 0;
    final secs = (original - elapsed).clamp(0, 999999);
    final secsInt = secs.toInt();
    final offline = row['online'] != true;
    final openTime = session?['openTime'] == true;
    // Low-time warning tiers (ignored for open-time sessions, which have no end).
    final critical = running && !openTime && secsInt <= 60;
    final low = running && !openTime && secsInt <= 300;
    final state = offline
        ? 'غير متصل'
        : switch (session?['state']) {
            'running' =>
              critical
                  ? 'الوقت بيخلص'
                  : low
                  ? 'قرب يخلص'
                  : 'شغال',
            'paused' => 'موقوف مؤقت',
            'ended' => 'انتهت الجلسة',
            _ => 'متاح',
          };
    final tone = offline
        ? 3
        : session?['state'] == 'ended'
        ? 3
        : session?['state'] == 'paused'
        ? 2
        : critical
        ? 3
        : low
        ? 2
        : running
        ? 0
        : 5;
    final planned = (session?['plannedMinutes'] as num?)?.toDouble();
    final progress = planned != null && planned > 0
        ? (1 - secs / (planned * 60)).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final name = row['name']?.toString() ?? 'جهاز';
    final typeLabel = deviceTypeLabel(row['type']);
    final accent = tints(colors, tone).$1;
    final canStart = row['online'] == true || row['isVirtual'] == true;
    final pads = (row['controllers'] as num?)?.toInt();
    final meta = [
      if (session?['playLabel'] is String && session!['playLabel'] != 'عادي')
        session['playLabel'] as String,
      if (pads != null && pads > 0) '🎮×$pads',
      if (session?['openTime'] == true)
        'وقت مفتوح'
      else if (planned != null)
        '${planned.toInt()} دقيقة',
      if ((session?['rate'] ?? row['hourlyRate']) != null)
        '${egpLabel(session?['rate'] ?? row['hourlyRate'])}/ساعة',
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: accent, width: 4)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  iconChip(
                    colors,
                    Icons.sports_esports_outlined,
                    tone: tone,
                    size: 30,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          typeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: pill(
                  colors,
                  old ? 'آخر حالة: $state' : state,
                  tone,
                  dense: true,
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: CountdownTiles(
                  seconds: session == null ? null : secsInt,
                  size: 52,
                  tone: session == null ? 5 : tone,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                session == null
                    ? 'جاهز لبداية جلسة'
                    : old
                    ? 'وقت آخر تحديث'
                    : 'باقي من الوقت',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10),
              ),
              const SizedBox(height: 7),
              LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                borderRadius: BorderRadius.circular(10),
                color: accent,
              ),
              const SizedBox(height: 7),
              Text(
                meta,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10),
              ),
              const SizedBox(height: 7),
              if (session != null)
                OutlinedButton(
                  onPressed: () => showSession(row, name),
                  style: OutlinedButton.styleFrom(
                    minimumSize: compactButtonSize,
                    padding: compactButtonPadding,
                  ),
                  child: const Text('تفاصيل الجلسة', style: compactButtonText),
                )
              else
                FilledButton(
                  onPressed: canStart ? () => startSession(row) : null,
                  style: FilledButton.styleFrom(
                    minimumSize: compactButtonSize,
                    padding: compactButtonPadding,
                  ),
                  child: Text(
                    canStart ? 'ابدأ جلسة' : 'مش متصل',
                    style: compactButtonText,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  bool hasPermission(String permission) =>
      isOwner ||
      ((profile?['user'] as Map?)?['permissions'] as List?)?.contains(
            permission,
          ) ==
          true;

  bool get isOwner => (profile?['user'] as Map?)?['role'] == 'owner';

  bool get isPlatform => (profile?['user'] as Map?)?['role'] == 'platform';

  void snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<Map<String, dynamic>?> call(
    String path,
    Map<String, dynamic> body, {
    String? method,
  }) async {
    final client = api;
    if (client == null) return null;
    try {
      // Route through the offline queue: if the local server is unreachable the op is
      // persisted (not lost) and replayed in order when it returns; the server dedupes by
      // requestId so a replay can never double-charge or double-start.
      final res =
          await sync.mutate(client, path, body: body, method: method, label: path);
      if (res is Map && res['queued'] == true) {
        _applyOptimistic(path, body); // reflect the change on the board immediately
        if (mounted) setState(() {});
        snack('اتسجّلت محليًا، هتتزامن لما الاتصال بالسيرفر يرجع');
        return <String, dynamic>{'queued': true};
      }
      unawaited(refresh());
      return res is Map<String, dynamic> ? res : <String, dynamic>{'ok': true};
    } on ApiError catch (e) {
      snack(e.message);
      return null;
    } on Object {
      snack('مقدرناش ننفذ الطلب');
      return null;
    }
  }

  /// Immediate local reflection for a queued (offline) shell operation, so the cashier sees
  /// the board change without waiting for the server. Best-effort and conservative: it patches
  /// the in-memory device/session only for the operations whose outcome is unambiguous offline.
  /// On the next successful refresh the real server state replaces this.
  void _applyOptimistic(String path, Map<String, dynamic>? body) {
    Map<String, dynamic>? deviceById(int id) {
      for (final d in devices) {
        if ((d['id'] as num?)?.toInt() == id) return d;
      }
      return null;
    }

    final m = RegExp(r'^/api/devices/(\d+)/session$').firstMatch(path);
    if (m != null) {
      final dev = deviceById(int.parse(m.group(1)!));
      if (dev != null) {
        final mins = (body?['minutes'] as num?)?.toInt();
        dev['session'] = {
          'id': -DateTime.now().millisecondsSinceEpoch, // temp negative id until synced
          'state': 'running',
          'openTime': mins == null,
          'remainingSeconds': (mins ?? 0) * 60,
          'pendingSync': true,
        };
      }
      return;
    }
    final s = RegExp(r'^/api/sessions/(-?\d+)/(extend|pause|resume|close)$')
        .firstMatch(path);
    if (s != null) {
      final sid = int.parse(s.group(1)!);
      final op = s.group(2)!;
      for (final d in devices) {
        final sess = d['session'];
        if (sess is Map && (sess['id'] as num?)?.toInt() == sid) {
          switch (op) {
            case 'close':
              d['session'] = null;
              break;
            case 'pause':
              sess['state'] = 'paused';
              sess['pendingSync'] = true;
              break;
            case 'resume':
              sess['state'] = 'running';
              sess['pendingSync'] = true;
              break;
            case 'extend':
              final add = (body?['minutes'] as num?)?.toInt() ?? 0;
              sess['remainingSeconds'] =
                  ((sess['remainingSeconds'] as num?)?.toInt() ?? 0) + add * 60;
              sess['pendingSync'] = true;
              break;
          }
          break;
        }
      }
    }
  }

  Future<void> startSession(Map<String, dynamic> row) async {
    final request = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => StartSessionSheet(device: row, canSetRate: isOwner),
    );
    if (request == null || !mounted) return;
    final res = await call('/api/devices/${row['id']}/session', request);
    if (res != null) {
      snack('بدأت الجلسة على ${row['name'] ?? 'الجهاز'}');
      _pendingBill.remove((row['id'] as num?)?.toInt()); // new session settles the old bill
      unawaited(_saveLocal());
      // Unlock the console immediately over the LAN (don't wait for the next agent cycle).
      final secs = (res['remainingSeconds'] as num?)?.toInt() ??
          (((request['minutes'] as num?)?.toInt() ?? 60) * 60);
      unawaited(_driveConsole(row, locked: false, seconds: secs));
      unawaited(refresh());
      return;
    }
    // The cloud server can't pair/reach a LAN console, so it refused. Run the session IN-APP instead:
    // the app opens, counts down and locks the console itself, and keeps the record locally.
    if (await _openLocalSession(row, request)) {
      snack('بدأت الجلسة على ${row['name'] ?? 'الجهاز'} (محليًا)');
    }
  }

  // Direct, immediate console control over the LAN — used on start/stop so the lock/unlock lands at once
  // instead of waiting for the periodic agent cycle. No server in the path.
  Future<void> _driveConsole(Map<String, dynamic> row,
      {required bool locked, int seconds = 0, int bill = 0}) async {
    if (kIsWeb) return;
    final type = '${row['type']}';
    if (type != 'ps4' && type != 'ps5') return;
    final ip = row['ip']?.toString() ?? '';
    if (ip.isEmpty) return;
    final console = LocalConsole(
        ip: ip, type: type, fileMode: true, deviceName: '${row['name'] ?? ''}');
    try {
      await console.agentApply(
          locked: locked, seconds: seconds, billPiastres: bill);
    } catch (_) {
    } finally {
      console.dispose();
    }
  }

  Future<void> showSession(Map<String, dynamic> row, String name) async {
    final sess = row['session'];
    if (sess is Map && sess['_local'] == true) {
      await _showLocalSession(row, name);
      return;
    }
    final client = api;
    final id = ((row['session'] as Map?)?['id'] as num?)?.toInt();
    if (client == null || id == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => SessionSheet(
        api: client,
        sessionId: id,
        deviceName: name,
        isOwner: isOwner,
        sync: sync,
      ),
    );
    if (changed == true) unawaited(refresh());
  }

  // Controls for an in-app local session (the cloud has no record of it): extend or end, all local.
  Future<void> _showLocalSession(Map<String, dynamic> row, String name) async {
    final id = (row['id'] as num?)?.toInt();
    if (id == null) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(name,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('جلسة محلية — التطبيق بيتحكم في الجهاز مباشرة',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'extend'),
                icon: const Icon(Icons.add),
                label: const Text('+ ١٥ دقيقة'),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'close'),
                style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xffff4d5e),
                    padding: const EdgeInsets.symmetric(vertical: 14)),
                icon: const Icon(Icons.stop),
                label: const Text('إنهاء وقفل الجهاز',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'extend') {
      final ls = _localSess[id];
      if (ls != null && ls['openTime'] != true) {
        ls['endsAtMs'] = (ls['endsAtMs'] as num).toInt() + 15 * 60 * 1000;
        await _saveLocal();
        final rem = ((ls['endsAtMs'] as num).toInt() -
                DateTime.now().millisecondsSinceEpoch) ~/
            1000;
        await _driveConsole(row, locked: false, seconds: rem);
        _overlayLocal();
        if (mounted) setState(() {});
        snack('اتمدّدت ١٥ دقيقة');
      }
    } else if (action == 'close') {
      _endLocal(id);
      if (mounted) setState(() {});
      snack('اتقفلت الجلسة');
    }
  }
}
