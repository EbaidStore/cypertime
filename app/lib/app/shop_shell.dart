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
  bool pictureLayout = false;
  final Set<dynamic> _starting = {};
  Map<String, dynamic>? summary;
  final storage = const FlutterSecureStorage();
  late final syncCache = SyncCache(storage);
  // Offline-first: one controller holds the persistent op-queue + online/pending/failed state,
  // shared by every screen so mutations survive the local server being unreachable and replay
  // in order (idempotent) when it returns. The status banner listens to its notifiers.
  late final sync = SyncController(allowReplay: (op) => op.method == 'POST' && RegExp(r'^/api/sessions/\d+/items$').hasMatch(op.path));
  ShopApi? api;
  Map<String, dynamic>? profile;
  List<Map<String, dynamic>> devices = [];
  // Experimental direct-LAN mode. Always explicitly selected; never a fallback
  // after the authoritative server rejects a request. The journal is shop-scoped.
  final Map<int, Map<String, dynamic>> _localSess = {};
  final List<Map<String, dynamic>> _localInvoices = [];
  final Set<int> _localOnline = {};
  final Set<int> _localBusy = {};
  String? _localKey;
  bool _reportingLocal = false;
  Future<void> _localWrites = Future<void>.value();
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
  int boardRevision = 0;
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
    unawaited(restoreLayout());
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
        if (!mounted || api == null) return;
        if (!foreground) { _tickLocal(); return; }
        // Only repaint the live clock when a session is actually counting down.
        // When every device is idle/paused/open-time there is nothing to tick, so we
        // skip the per-second full board rebuild and save CPU/battery while the shop is quiet.
        _tickLocal(); // count down + auto-lock/bill any in-app local session
        final counting = devices.any((d) {
          final s = d['session'];
          return s is Map && s['state'] == 'running';
        });
        if (counting || _localSess.isNotEmpty) setState(() {});
        if (ticks % 5 == 0) unawaited(refresh());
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

  Map<String, dynamic>? _row(int id) {
    for (final d in devices) {
      if (d['id'] == id) return d;
    }
    return null;
  }

  bool _localCandidate(Map row) =>
      !kIsWeb && isOwner && row['paired'] == false &&
      row['isVirtual'] != true && row['type'] == 'ps4' &&
      LanLink.privateIp('${row['ip'] ?? ''}') &&
      (row['session'] == null || (row['session'] as Map)['_local'] == true);

  bool _canLocalStart(Map row) => !stale && _localKey != null &&
      license?['canStartSessions'] == true && _localCandidate(row) &&
      row['session'] == null && !_localSess.containsKey(row['id']);

  bool _sameLocal(Map row, Map s) =>
      _localCandidate(row) && row['ip'] == s['ip'];

  bool _online(Map row) => row['online'] == true ||
      (_localCandidate(row) && _localOnline.contains(row['id']));

  // Only active, verified plugin heartbeats count as LAN connectivity. No
  // synthetic server heartbeat, and no commands to paired/server-owned devices.
  Future<void> reportLocalStatus() async {
    if (kIsWeb || !isOwner || _reportingLocal || stale || api == null) return;
    final guard = generation;
    _reportingLocal = true;
    try {
      final candidates = devices.where(_localCandidate).toList();
      final results = await Future.wait(candidates.map((d) async {
        final id = (d['id'] as num).toInt();
        final alive = await LocalConsole.probePlugin(d['ip'] as String);
        return (id, d['ip'], alive);
      }));
      if (!mounted || generation != guard || stale) return;
      setState(() {
        _localOnline.clear();
        for (final r in results) {
          final d = _row(r.$1);
          if (d != null && d['ip'] == r.$2 && _localCandidate(d) && r.$3) {
            _localOnline.add(r.$1);
          }
        }
      });
      // Retry a pending lock on reconnect, but never auto-unlock a device.
      for (final r in results) {
        final ls = _localSess[r.$1];
        final d = _row(r.$1);
        if (ls != null && d != null && r.$3 && ls['state'] == 'ended' &&
            ls['lockConfirmed'] != true && _sameLocal(d, ls)) {
          await _confirmLocalLock(r.$1);
        }
      }
    } finally {
      _reportingLocal = false;
    }
  }

  Future<void> _loadLocal(ShopApi client, Map me, int guard) async {
    final id = (me['shop'] as Map?)?['id'];
    if (id == null) return;
    final key = 'ct-local-sessions-v2:${client.origin}:$id';
    if (key == _localKey) return;
    if (!mounted || generation != guard) return;
    _localSess.clear();
    _localInvoices.clear();
    _localOnline.clear();
    _localKey = null;
    try {
      final raw = await storage.read(key: key);
      if (!mounted || generation != guard) return;
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        for (final e in (j['sessions'] as List? ?? const [])) {
          final m = Map<String, dynamic>.from(e as Map);
          if (m['ratePiastres'] is int && m['endsAtMs'] is int) {
            _localSess[(m['deviceId'] as num).toInt()] = m;
          }
        }
        for (final e in (j['invoices'] as List? ?? const [])) {
          _localInvoices.add(Map<String, dynamic>.from(e as Map));
        }
      }
      _localKey = key;
    } catch (_) {
      // A broken journal must not be overwritten by a new session.
      _localKey = null;
    }
  }

  Future<void> _saveLocal() async {
    final key = _localKey;
    if (key == null) throw StateError('سجل الجلسات المحلية غير متاح');
    final value = jsonEncode({'sessions': _localSess.values.toList(), 'invoices': _localInvoices});
    final save = _localWrites.catchError((Object _) {}).then((_) => storage.write(key: key, value: value));
    _localWrites = save;
    await save;
  }

  void _overlayLocal() {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final d in devices) {
      final ls = _localSess[d['id']];
      // An authoritative server session always wins; keep the local journal for
      // manual reconciliation rather than silently losing an unpaid bill.
      if (ls != null && _sameLocal(d, ls)) {
        d['session'] = projectLocalSession(ls, now);
      }
    }
  }

  void _tickLocal() {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in _localSess.keys.toList()) {
      final ls = _localSess[id]!;
      if (ls['state'] == 'running' && now >= (ls['endsAtMs'] as int)) {
        unawaited(_endLocal(id));
      }
    }
    _overlayLocal();
  }

  Future<bool> _driveConsole(Map<String, dynamic> row, Map<String, dynamic> ls,
      {required bool locked, int seconds = 0, int bill = 0}) async {
    final id = (row['id'] as num).toInt();
    final current = _row(id);
    if (current == null || !_sameLocal(current, ls) || (!locked && stale)) return false;
    final console = LocalConsole(ip: ls['ip'] as String, type: 'ps4',
        fileMode: true, deviceName: '${row['name'] ?? ''}');
    try {
      await console.agentApply(locked: locked, seconds: seconds, billPiastres: bill);
      return true;
    } catch (_) {
      return false;
    } finally {
      await console.dispose();
    }
  }

  Future<bool> _confirmLocalLock(int id) async {
    final ls = _localSess[id];
    final row = _row(id);
    if (ls == null || row == null || ls['state'] != 'ended' || !_sameLocal(row, ls) ||
        !_localBusy.add(id)) return false;
    try {
      final bill = ((projectLocalSession(ls, DateTime.now().millisecondsSinceEpoch)['total'] as num) * 100).round();
      final ok = await _driveConsole(row, ls, locked: true, bill: bill);
      if (ok) {
        ls['lockConfirmed'] = true;
        await _saveLocal();
      }
      if (mounted) setState(() {});
      return ok;
    } catch (_) {
      ls['lockConfirmed'] = false;
      return false;
    } finally {
      _localBusy.remove(id);
    }
  }

  Future<bool> _endLocal(int id) async {
    final ls = _localSess[id];
    if (ls == null) return false;
    if (ls['state'] != 'ended') {
      ls['state'] = 'ended';
      ls['endedAtMs'] = math.min(DateTime.now().millisecondsSinceEpoch, ls['endsAtMs'] as int);
      ls['lockConfirmed'] = false;
      _overlayLocal();
      try { await _saveLocal(); } catch (_) { if (mounted) snack('تعذر حفظ الفاتورة المحلية'); }
    }
    return _confirmLocalLock(id);
  }

  Future<bool> _openLocalSession(Map<String, dynamic> row, Map<String, dynamic> request) async {
    final id = (row['id'] as num).toInt();
    final d = _row(id);
    if (d == null || !_canLocalStart(d) || !_localBusy.add(id)) return false;
    try {
      final ip = d['ip'] as String;
      final open = request['openTime'] == true;
      final mins = open ? 1440 : (request['minutes'] as num?)?.toInt() ?? 0;
      final play = request['playLabel'] ?? 'عادي';
      final tier = play == 'زوجي' ? 'doubleRate' : play == 'مالتي' ? 'multiRate' : 'hourlyRate';
      final rate = (request['rate'] ?? d[tier]) as num?;
      if (mins < 1 || mins > 1440 || rate == null || !rate.isFinite || rate <= 0 || rate > 10000) return false;
      if (!await LocalConsole.probePlugin(ip)) return false;
      if (!mounted || !_canLocalStart(d) || _row(id)?['ip'] != ip) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      final ls = <String, dynamic>{
        'deviceId': id, 'id': -now, 'ip': ip, 'state': 'running',
        'openTime': open, 'playLabel': play, 'plannedMinutes': mins,
        'ratePiastres': (rate * 100).round(), 'startedAtMs': now,
        'endsAtMs': now + mins * 60000,
      };
      _localSess[id] = ls;
      try {
        // Persist before unlocking so a restart cannot lose a successful start.
        await _saveLocal();
      } catch (_) {
        _localSess.remove(id);
        return false;
      }
      if (!await _driveConsole(d, ls, locked: false, seconds: mins * 60)) {
        // Preserve a lock-pending record instead of allowing another start.
        ls['state'] = 'ended';
        ls['endedAtMs'] = now;
        ls['lockConfirmed'] = false;
        try { await _saveLocal(); } catch (_) {}
        _overlayLocal();
        return false;
      }
      _localOnline.add(id);
      _overlayLocal();
      if (mounted) setState(() {});
      return true;
    } finally {
      _localBusy.remove(id);
    }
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
    for (final id in _localSess.keys.toList()) {
      if (_localSess[id]?['state'] == 'running') await _endLocal(id);
    }
    if (!mounted) return;
    setState(() {
      ++generation;
      _localSess.clear();
      _localInvoices.clear();
      _localOnline.clear();
      _localKey = null;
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
    final revision = boardRevision;
    if (!mounted || refreshing || client == null) return;
    setState(() => refreshing = true);
    try {
      final me = await client.request('/api/auth/me') as Map<String, dynamic>;
      final rows = (await client.request('/api/devices') as List)
          .cast<Map<String, dynamic>>();
      final sampleAt = DateTime.now();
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
      await _loadLocal(client, me, guard);
      if (!mounted || generation != guard) return;
      final now = DateTime.now();
      setState(() {
        summary = stats;
        license = lic;
        profile = me;
        if (revision == boardRevision) devices = rows;
        alarms = openAlarms;
        savedAt = now;
        if (revision == boardRevision) validatedAt = sampleAt;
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
              if (r['session'] case final Map session when session['_local'] != true)
                'session': {
                  for (final k in [
                    'id', 'openTime', 'elapsedSeconds', 'rateBaseCharge', 'rateFromElapsed', 'timeCharge', 'itemsTotal', 'playLabel',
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
                for (final key in ['id', 'name', 'expiresAt'])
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
    if (_localSess.isNotEmpty || _localBusy.isNotEmpty) {
      snack('أنه جلسات التشغيل المحلي وحصّل فواتيرها قبل تسجيل الخروج');
      return;
    }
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
    final elapsed = running && session?['_local'] != true ? boardDrift(old) : 0;
    final secs = (original - elapsed).clamp(0, 999999).toInt();
    final offline = !_online(row);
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

  Widget localLedgerNotice() {
    if (_localSess.isEmpty && _localInvoices.isEmpty) return const SizedBox.shrink();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final total = _localInvoices.where((i) => (i['paidAtMs'] as int) >= today)
        .fold<num>(0, (sum, i) => sum + (i['total'] as num));
    return Card(
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.wifi_tethering),
        title: Text('محلي تجريبي · تحصيل اليوم ${egpLabel(total)} · معلق ${_localSess.length}'),
        subtitle: const Text('السجل المحلي منفصل عن إيراد السيرفر؛ لا تغلق التطبيق أثناء جلسة محلية'),
        trailing: IconButton(icon: const Icon(Icons.receipt_long), tooltip: 'السجل المحلي',
          onPressed: () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(
            title: const Text('السجل المحلي — غير مزامن'),
            content: SizedBox(width: 500, child: ListView(shrinkWrap: true, children: [
              for (final s in _localSess.values)
                ListTile(title: Text('جهاز ${s['deviceId']} · ${s['ip']}'),
                  subtitle: Text(s['state'] == 'ended' ? 'فاتورة معلقة · ${s['lockConfirmed'] == true ? 'قفل مؤكد' : 'قفل غير مؤكد'}' : 'جلسة محلية سارية'),
                  trailing: Text(egpLabel(projectLocalSession(s, now.millisecondsSinceEpoch)['total']))),
              for (final i in _localInvoices.reversed.take(50))
                ListTile(title: Text('جهاز ${i['deviceId']} · تحصيل نقدي'),
                  subtitle: Text(DateTime.fromMillisecondsSinceEpoch(i['paidAtMs'] as int).toLocal().toString().substring(0, 16)),
                  trailing: Text(egpLabel(i['total']))),
            ])),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
          )),
        ),
      ),
    );
  }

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
    final online = shown.where(_online).length;
    final offline = shown.where((d) => !_online(d)).length;
    final active = shown.where((d) => d['session'] != null).length;
    final free = shown
        .where((d) => _online(d) && d['session'] == null)
        .length;
    final filtered = shown.where((d) => switch (filter) {
      1 => _online(d) && d['session'] != null,
      2 => _online(d) && d['session'] == null,
      3 => !_online(d),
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
                localLedgerNotice(),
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
          if (!kIsWeb && isOwner)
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
          stats == null ? '—' : egpLabel(stats['todayTotal']),
          1,
        ),
      ],
    );
  }

  Future<void> restoreLayout() async {
    try {
      final value = await storage.read(key: 'cybertime-device-layout');
      if (mounted && value != null) setState(() => pictureLayout = value == 'pictures');
    } catch (_) {}
  }

  Widget layoutPicker() => PopupMenuButton<bool>(
    tooltip: 'شكل عرض الأجهزة',
    icon: Icon(pictureLayout ? Icons.image_outlined : Icons.grid_view),
    initialValue: pictureLayout,
    onSelected: (value) async {
      setState(() => pictureLayout = value);
      try { await storage.write(key: 'cybertime-device-layout', value: value ? 'pictures' : 'names'); } catch (_) {}
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: false, child: Text('عرض بالأسماء')),
      PopupMenuItem(value: true, child: Text('عرض بصور الأجهزة')),
    ],
  );

  int boardDrift(bool old) => old || validatedAt == null ? 0 :
      DateTime.now().difference(validatedAt!).inSeconds.clamp(0, 300).toInt();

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
        layoutPicker(),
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
    final localStart = _canLocalStart(row);
    final canStart = localStart || row['online'] == true || row['isVirtual'] == true;
    final sid = (session?['id'] as num?)?.toInt();
    final openTime = session?['openTime'] == true;
    final bill = liveSession(session, session?['_local'] == true ? 0 : boardDrift(old));
    // Active (running/ending) cards glow in their status colour; idle/offline stay calm.
    final lively = session != null && _online(row);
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
          if (pictureLayout) DeviceArtwork(type: row['type']?.toString()),
          const SizedBox(height: 16),
          Center(
            child: RingClock(
              seconds: session == null ? null : openTime ? bill.elapsed : bill.remaining,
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
                  : null,
              label: openTime ? 'وقت مفتوح' : null,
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
                  egpLabel(bill.total),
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
                onPressed: canStart && !old && !_starting.contains(row['id']) ? () => startSession(row) : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 22),
                label: Text(
                  localStart ? 'ابدأ محليًا' : canStart ? 'ابدأ جلسة' : 'مش متصل',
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
                    onPressed: sid == null ? null : sid < 0 ? () => showSession(row, name) : () => quickExtend(sid, 15),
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
    final online = shown.where(_online).length;
    final active = shown.where((d) => d['session'] != null).length;
    final filtered = shown
        .where(
          (d) => switch (filter) {
            1 => _online(d) && d['session'] != null,
            2 => _online(d) && d['session'] == null,
            3 => !_online(d),
            _ => true,
          },
        )
        .toList();
    final stats = old ? null : summary;
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
        children: [
          alarmBanner(colors),
          localLedgerNotice(),
          // LAN linking belongs on the phone/desktop apps, not the web dashboard.
          if (!kIsWeb && isOwner)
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
                stats == null ? '—' : egpLabel(stats['todayTotal']),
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
              layoutPicker(),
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
          for (var i = 0; i < filtered.length; i += columns)
            Padding(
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
            ),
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
    final elapsed = running && session?['_local'] != true ? boardDrift(old) : 0;
    final secs = (original - elapsed).clamp(0, 999999);
    final bill = liveSession(session, session?['_local'] == true ? 0 : boardDrift(old));
    final secsInt = bill.remaining;
    final offline = !_online(row);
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
    final localStart = _canLocalStart(row);
    final canStart = localStart || row['online'] == true || row['isVirtual'] == true;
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
              if (pictureLayout) DeviceArtwork(type: row['type']?.toString()),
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
                  seconds: session == null ? null : openTime ? bill.elapsed : secsInt,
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
                    : openTime ? 'الوقت المستهلك' : 'باقي من الوقت',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10),
              ),
              const SizedBox(height: 7),
              if (!openTime) LinearProgressIndicator(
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
              if (session != null) Text(egpLabel(bill.total), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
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
                  onPressed: canStart && !old && !_starting.contains(row['id']) ? () => startSession(row) : null,
                  style: FilledButton.styleFrom(
                    minimumSize: compactButtonSize,
                    padding: compactButtonPadding,
                  ),
                  child: Text(
                    localStart ? 'ابدأ محليًا' : canStart ? 'ابدأ جلسة' : 'مش متصل',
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
          await sync.mutate(client, path, body: body, method: method, label: path, queueWhenOffline: false);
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

  Future<void> startSession(Map<String, dynamic> row) async {
    final localRequested = _canLocalStart(row);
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
    if (_starting.contains(row['id'])) return;
    setState(() => _starting.add(row['id']));
    try {
      if (localRequested) {
        final latest = _row((row['id'] as num).toInt());
        if (latest == null || !_canLocalStart(latest)) { snack('حالة الجهاز تغيرت؛ حدّث القائمة'); return; }
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('تشغيل محلي تجريبي'),
          content: const Text('الجلسة محلية وغير مزامنة مع حسابات السيرفر. جهاز كاشير واحد فقط، واترك التطبيق شغال وفي الواجهة. القفل التلقائي غير مضمون لو التطبيق أو الشبكة توقفوا.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ابدأ محليًا')),
          ],
        ));
        if (ok != true || !mounted) return;
        final started = await _openLocalSession(row, request);
        if (mounted) snack(started ? 'بدأت الجلسة المحلية' : 'لم يبدأ الوقت: راجع البلجن والشبكة وحالة القفل');
        return;
      }

      final res = await call('/api/devices/${row['id']}/session', request);
      if (res != null && res['id'] != null) {
        if (mounted) setState(() {
          boardRevision++;
          for (final d in devices) {
            if (d['id'] == row['id']) d['session'] = res;
          }
        });
        snack('بدأت الجلسة على ${row['name'] ?? 'الجهاز'}');
      }
    } finally {
      if (mounted) setState(() => _starting.remove(row['id']));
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
    if (client == null || id == null || id <= 0) return;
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

  // The experimental local ledger is deliberately separate from cloud payments.
  Future<void> _showLocalSession(Map<String, dynamic> row, String name) async {
    final id = (row['id'] as num).toInt();
    final ls = _localSess[id];
    if (ls == null || !_sameLocal(row, ls)) return;
    final ended = ls['state'] == 'ended';
    final bill = projectLocalSession(ls, DateTime.now().millisecondsSinceEpoch);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).cardTheme.color,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const Text('جلسة محلية تجريبية — غير مزامنة مع السيرفر'),
            Text(egpLabel(bill['total']), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            if (ended) ...[
              Text(ls['lockConfirmed'] == true ? 'تم تأكيد أمر القفل من البلجن' : 'القفل غير مؤكد؛ افتح لعبة وتحقق من الشبكة.'),
              OutlinedButton(onPressed: () => Navigator.pop(ctx, 'retry'), child: const Text('إعادة فحص وقفل')),
              FilledButton(onPressed: ls['lockConfirmed'] == true ? () => Navigator.pop(ctx, 'paid') : null,
                  child: const Text('تسجيل تحصيل محلي')),
            ] else ...[
              if (ls['openTime'] != true)
                OutlinedButton(onPressed: () => Navigator.pop(ctx, 'extend'), child: const Text('+ ١٥ دقيقة')),
              FilledButton(onPressed: () => Navigator.pop(ctx, 'close'), child: const Text('إنهاء وقفل الجهاز')),
            ],
          ]),
        ),
      ),
    );
    if (!mounted || _localSess[id] != ls || action == null) return;
    if (action == 'close' || action == 'retry') {
      final ok = await _endLocal(id);
      if (mounted) snack(ok ? 'أُرسل القفل وأكده البلجن' : 'انتهت الجلسة؛ القفل غير مؤكد. راجع الجهاز.');
    } else if (action == 'extend' && ls['state'] == 'running' && !_localBusy.contains(id)) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final deadline = ls['endsAtMs'] as int;
      if (now >= deadline || (ls['plannedMinutes'] as int) + 15 > 1440) return;
      ls['endsAtMs'] = deadline + 900000;
      ls['plannedMinutes'] = (ls['plannedMinutes'] as int) + 15;
      try { await _saveLocal(); } catch (_) {
        ls['endsAtMs'] = deadline;
        ls['plannedMinutes'] = (ls['plannedMinutes'] as int) - 15;
        if (mounted) snack('تعذر حفظ التمديد');
        return;
      }
      if (mounted) snack('اتمددت ١٥ دقيقة محليًا');
    } else if (action == 'paid' && ls['state'] == 'ended' && ls['lockConfirmed'] == true) {
      final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('تأكيد تحصيل محلي'),
        content: Text('تم استلام ${egpLabel(bill['total'])} نقدًا؟ لن تُضاف لحسابات السيرفر تلقائيًا.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد التحصيل'))],
      ));
      if (confirm != true || !mounted || _localSess[id] != ls) return;
      final invoice = {...ls, 'total': bill['total'], 'paidAtMs': DateTime.now().millisecondsSinceEpoch};
      _localInvoices.add(invoice);
      _localSess.remove(id);
      try { await _saveLocal(); } catch (_) {
        _localInvoices.remove(invoice); _localSess[id] = ls;
        if (mounted) snack('تعذر تسجيل التحصيل المحلي');
        return;
      }
      final d = _row(id);
      if (d != null && (d['session'] as Map?)?['_local'] == true) d['session'] = null;
      if (mounted) snack('اتسجل التحصيل محليًا');
    }
    _overlayLocal();
    if (mounted) setState(() {});
  }
}
