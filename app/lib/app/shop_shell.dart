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
  final server = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  final shopName = TextEditingController();
  final shopPhone = TextEditingController();
  final shopAddress = TextEditingController();
  final shopDevices = TextEditingController();
  final joinCode = TextEditingController();
  String entry = 'login';
  int filter = 0;
  bool pictureLayout = true;
  String? stationFilter;
  final Set<dynamic> _starting = {};
  final Set<int> _extending = {};
  bool _deviceDialogOpen = false;
  Map<String, dynamic>? summary;
  final storage = const FlutterSecureStorage();
  SyncCache syncCache = SyncCache(const FlutterSecureStorage());
  // Offline-first: one controller holds the persistent op-queue + online/pending/failed state,
  // shared by every screen so mutations survive the local server being unreachable and replay
  // in order (idempotent) when it returns. The status banner listens to its notifiers.
  final List<SyncController> _retiredSync = [];
  String _syncScope = 'unbound';
  late SyncController sync = _newSync(_syncScope);
  SyncController _newSync(String scope) => SyncController(queue: OfflineQueue(scope: scope),
      allowReplay: (op) => op.method == 'POST' && RegExp(r'^/api/sessions/\d+/items$').hasMatch(op.path));
  ShopApi? api;
  Map<String, dynamic>? profile;
  List<Map<String, dynamic>> devices = [];
  // Read-only migration archive. Never creates, drives or bills a local session.
  final Map<int, Map<String, dynamic>> _localSess = {};
  final List<Map<String, dynamic>> _localInvoices = [];
  String? _localKey;
  bool _reportingLocal = false;
  List<dynamic> _relayRows = [];
  int _relayRowsGeneration = -1;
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
  int? _latency;
  int _probeId = 0;
  bool? _reachable;
  bool _checking = false, _refreshAgain = false;
  DateTime? _lastExtras, _lastPull;
  ShopApi? _extrasClient;
  bool get _fresh => !stale && validatedAt != null &&
      DateTime.now().difference(validatedAt!).inSeconds < 25;

  Future<void> _bindAccount(ShopApi client, Map me) async {
    final shop = (me['shop'] as Map?)?['id'];
    final user = (me['user'] as Map?)?['id'];
    if (shop == null || user == null) return;
    final scope = '${client.origin}:$shop:$user';
    if (scope == _syncScope) return;
    _retiredSync.add(sync);
    _syncScope = scope;
    sync = _newSync(scope)..markOffline();
    syncCache = SyncCache(storage, scope: scope);
    await Future.wait([syncCache.load(), sync.refreshCounts()]);
  }

  Future<void> _extras(ShopApi client, int guard) async {
    if (identical(_extrasClient,client)) return;
    _extrasClient = client;
    _lastExtras = DateTime.now();
    Future<dynamic> optional(String path) async {
      try { return await client.request(path, timeout: client.readTimeout); }
      catch (_) { return null; }
    }
    try {
      final results = await Future.wait([
        optional('/api/reports/summary'), optional('/api/license/status'),
        optional('/api/alarms?open=true'),
      ]);
      if (!mounted || generation != guard || client != api || stale) return;
      setState(() {
        summary = results[0] is Map<String,dynamic> ? results[0] : null;
        if (results[1] is Map<String,dynamic>) license = results[1];
        if (results[2] is List) alarms = results[2];
      });
      if (results[2] is List) handleAlarms();
    } finally {
      if (identical(_extrasClient,client)) _extrasClient = null;
    }
  }
  // Server discovery: the address is found automatically; typing it is an advanced option only.
  late final locator = ServerLocator(storage);
  Map<String, dynamic>? license;
  bool searching = false, advanced = false;
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(restoreLayout());
    // Surface how many offline ops are waiting/failed as soon as the app opens.
    unawaited(sync.refreshCounts());
    unawaited(restore().then((_) {
      if (api != null || router!=null) return null;
      // Under `flutter test` the LAN discovery scan never completes and its spinner would stop
      // pumpAndSettle from settling, so read the saved server address directly instead.
      return _inTest ? _useSavedServerForTest() : locate();
    }));

    // In widget tests a 1-second repeating setState would stop pumpAndSettle from ever settling,
    // so the periodic clock is skipped under `flutter test`; production always runs it.
    if (!_inTest) {
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || api == null || preparing || router!=null) return;
        if (!foreground) { if (ticks++ % 5 == 0) unawaited(reportLocalStatus()); return; }
        // Only repaint the live clock when a session is actually counting down.
        // When every device is idle/paused/open-time there is nothing to tick, so we
        // skip the per-second full board rebuild and save CPU/battery while the shop is quiet.

        final counting = devices.any((d) {
          final s = d['session'];
          return s is Map && s['state'] == 'running';
        });
        if (counting) setState(() {});
        if (ticks % (api!.local ? 2 : 5) == 0 && !refreshing) unawaited(refresh());
        if (ticks % 5 == 0) unawaited(reportLocalStatus());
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
    if (foreground && router==null && !preparing) {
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
    for(final oldSync in _retiredSync) { oldSync.dispose(); }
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
    final base = api?.origin.origin ?? '';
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
      if (!mounted || api?.origin.origin != base) return;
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

  bool _online(Map row) => row['online'] == true;
  bool _playing(Map row, bool old) {
    final s = row['session'];
    if (s is! Map || !(s['state']=='running' || s['state']=='paused')) return false;
    final drift = s['state']=='running' && s['_local']!=true ? boardDrift(old,s) : 0;
    return ((s['remainingSeconds'] as num?) ?? 0) > drift;
  }

  final String _relayInstance = (() {
    final random = math.Random.secure();
    String hex(int n) => List.generate(n, (_) => random.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
  })();

  Future<void> reportLocalStatus() async {
    final client = api;
    if (router!=null || preparing || kIsWeb || !hasPermission('sessions') || _reportingLocal || client == null) return;
    _reportingLocal = true;
    final guard = generation;
    try {
      List rows;
      try {
        rows = await client.request('/api/relay/devices', timeout: const Duration(seconds: 5)) as List;
        if (generation != guard) return;
        _relayRows=rows; _relayRowsGeneration=guard;
      } catch (_) {
        if (_relayRowsGeneration!=guard) return;
        rows=_relayRows;
      }
      if (!mounted || generation != guard) return;
      // A bounded batch avoids exhausting Wi-Fi sockets on large shops.
      for (var i = 0; i < rows.length && mounted && generation == guard; i += 8) {
        await Future.wait(rows.skip(i).take(8).whereType<Map>().map((r) => LanLink.relayPoll(client, r, _relayInstance)));
      }
    } catch (_) {
      // The server remains the authority. No local sessions or invoices are created.
    } finally { _reportingLocal = false; }
  }

  Future<void> _loadLocal(ShopApi client, Map me, int guard) async {
    final id = (me['shop'] as Map?)?['id'];
    if (id == null) return;
    final key = 'ct-local-sessions-v2:${client.origin}:$id';
    if (key == _localKey) return;
    if (!mounted || generation != guard) return;
    _localSess.clear();
    _localInvoices.clear();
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

  Future<void> restore() async {
    try {
      if(!kIsWeb){
        router=await RouterDrawer.load();
        if(router!=null)return;
      }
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
      if (kIsWeb && restored.origin.origin != Uri.base.origin) return;
      final pinned = await storage.read(key: serverStorageKey);
      if (!mounted) return;
      if (pinned != null && pinned.isNotEmpty &&
          Uri.tryParse(pinned)?.hasAuthority == true && Uri.parse(pinned).origin != restored.origin.origin) {
        await storage.delete(key: storageKey);
        return;
      }
      server.text = restored.origin.origin;
      await _bindAccount(restored, cachedProfile);
      if (!mounted) return;
      final cachedDevices = (data['devices'] as List)
          .cast<Map<String, dynamic>>();
      setState(() {
        api = restored;
        profile = cachedProfile;
        devices = cachedDevices;
        savedAt = time;
        validatedAt = null;
        sync.markOffline();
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
    if (found == null && !kIsWeb && mounted) setState(() => advanced = true);
    if (found != null && !_inTest) unawaited(_probeServer());
  }

  Future<void> login() async {
    if (loading || searching) return;
    ++_probeId;
    _checking = false;
    if (server.text.trim().isEmpty) {
      setState(() {
        serverPanel=!kIsWeb;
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
        server.text, allowLocalHttp: allowLocalHttp,
      );
      if (kIsWeb && origin.origin != Uri.base.origin) {
        throw const FormatException('افتح صفحة السيرفر المطلوب مباشرة.');
      }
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
      await locator.remember(origin.toString());
      // Enable offline sign-in next time: cache a salted hash of the password + the token
      // and profile, so the cashier can still open the app if the server is unreachable.
      await OfflineAuth(storage).remember(
        origin: origin.toString(),
        username: username.text.trim(),
        password: password.text,
        token: res['token'] as String,
        profile: res,
      );
      if (!mounted) return;
      password.clear();
      server.text = origin.toString();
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
      // Server unreachable (offline / cold-started): fall back to cached offline sign-in for
      // this same server + user, verified against the salted password hash stored last time.
      if (entry == 'login' && e is ApiError && e.status == 0 && mounted) {
        try {
          final origin = ShopApi.parseOrigin(
            server.text, allowLocalHttp: allowLocalHttp,
          );
          final cached = await OfflineAuth(storage).verify(
            origin: origin.toString(),
            username: username.text.trim(),
            password: password.text,
          );
          if (cached != null && mounted) {
            password.clear();
            server.text = origin.toString();
            // Restore the last-synced devices so the board isn't empty offline.
            final cachedDevices = (cached['devices'] as List)
                .cast<Map<String, dynamic>>();
            setState(() {
              api = widget.apiFactory(
                origin, token: cached['token'] as String,
              );
              profile = cached['profile'] as Map<String, dynamic>;
              devices = cachedDevices;
              savedAt = DateTime.now();
              stale = true;
            });
            sync.markOffline();
            unawaited(refresh()); // keeps retrying; reconnects when the server returns
            return;
          }
        } catch (_) {
          // fall through to the normal error message below
        }
      }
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
    stationFilter = null;
    if (!mounted) return;
    final oldCache = syncCache;
    syncCache = SyncCache(storage);
    setState(() {
      ++generation;
      _lastExtras = _lastPull = null;
      _latency = null;
      _refreshAgain = false;
      _reachable = null;
      _checking = false;
      _probeId++;
      _updateChecked = false;
      summary = license = null;
      alarms = [];
      _sirened.clear();
      _dismissed.clear();
      _alarmsSeeded = false;
      filter = 0;
      entry = 'login';
      _localSess.clear();
      _localInvoices.clear();
      _localKey = null;
      _relayRows=[]; _relayRowsGeneration=-1;
      _retiredSync.add(sync);
      _syncScope="unbound";
      sync=_newSync(_syncScope);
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
      await oldCache.clear();
    } catch (_) {
      if (mounted) setState(() => error = 'تعذر مسح بيانات الدخول المحفوظة');
    }
  }

  Future<void> refresh() async {
    if(router!=null || preparing)return;
    final client = api;
    final guard = generation;
    final revision = boardRevision;
    if (!mounted || client == null) return;
    if (refreshing) { _refreshAgain = true; return; }
    setState(() => refreshing = true);
    final watch = Stopwatch()..start();
    try {
      // While offline, give a cold-started cloud server time to wake (its first request after
      // an idle sleep can take ~20s). The short readTimeout would expire before the server
      // answers, so the periodic refresh could never reconnect and the app stayed stuck offline.
      // A longer timeout only while offline rides out the cold start and auto-recovers; once
      // online we keep the fast readTimeout.
      final reconnectTimeout = (sync.online.value && profile != null)
          ? client.readTimeout
          : const Duration(seconds: 30);
      final responses = await Future.wait<dynamic>([
        client.request('/api/auth/me', timeout: reconnectTimeout),
        client.request('/api/devices', timeout: reconnectTimeout),
      ]);
      final me = responses[0] as Map<String,dynamic>;
      final rows = (responses[1] as List).cast<Map<String,dynamic>>();
      final now = DateTime.now();
      watch.stop();
      if (!mounted || generation != guard || api != client) return;
      if (revision != boardRevision) { _refreshAgain = true; return; }
      await _bindAccount(client, me);
      if (!mounted || generation != guard || api != client) return;
      if (revision != boardRevision) { _refreshAgain = true; return; }
      final returning = stale;
      setState(() {
        profile = me;
        devices = rows;
        savedAt = validatedAt = now;
        stale = false;
        error = null;
        _latency = watch.elapsedMilliseconds;
      });
      if (!_inTest) unawaited(checkAppUpdate());
      if (returning || _lastExtras == null || now.difference(_lastExtras!).inSeconds >= 5) {
        unawaited(_extras(client,guard));
      }
      unawaited(_loadLocal(client, me, guard));
      if (_syncScope != 'unbound') {
        unawaited(sync.markOnline(client));
        if (returning || _lastPull == null || now.difference(_lastPull!).inSeconds >= 20) {
          _lastPull = now;
          unawaited(syncCache.pull(client));
        }
      }
      // Cache only fields this preview displays; never store payload tokens or billing records.
      if (revision != boardRevision) return;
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
              'user': {'role': (me['user'] as Map)['role'], 'id': (me['user'] as Map)['id'],
                'permissions': [if (((me['user'] as Map)['permissions'] as List?)?.contains('items') == true) 'items']},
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
      // Keep the offline-login board in step with the latest sync, so an offline sign-in
      // (which survives logout, unlike the cache above) restores the current devices.
      unawaited(OfflineAuth(storage).saveBoard(
        origin: client.origin.toString(),
        token: client.token,
        devices: snapshot,
      ));
      if (generation != guard) await storage.delete(key: storageKey);
    } on Object catch (e) {
      if (!mounted || generation != guard) return;
      if (e is ApiError && (e.status == 401 || e.status == 403)) {
        await clear(reason: e.message);
      } else {
        sync.markOffline();
        // Offline / server unreachable: fall back to the local mirror so the board still shows.
        final scope = '${client.origin}:${(profile?['shop'] as Map?)?['id']}:${(profile?['user'] as Map?)?['id']}';
        if (scope==_syncScope && devices.isEmpty && syncCache.deviceList.isNotEmpty) {
          setState(() => devices = syncCache.deviceList);
        }
        setState(() {
          stale = true;
          error = 'مفيش اتصال بالسيرفر — بيظهر آخر بيانات محفوظة';
        });
      }
    } finally {
      if (mounted && generation == guard) {
        setState(() => refreshing = false);
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh());
        }
      }
    }
  }

  Future<void> logout() async {
    if (loading) return;
    final client = api;
    setState(() => loading = true);
    final bound = sync;
    if (_syncScope != 'unbound') {
      await bound.refreshCounts();
      if (!mounted || client != api || bound != sync) {
        if (mounted) setState(() => loading = false);
        return;
      }
      if (bound.storageError.value || bound.pending.value > 0 || bound.failed.value > 0) {
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('التسليم لسه مش مؤكّد'),
            content: Text(bound.storageError.value
                ? 'تعذر فحص الطلبات المحفوظة. الخروج مش هيقفل الوردية.'
                : 'فيه ${bound.pending.value} طلب معلّق و${bound.failed.value} مرفوض. الخروج مش هيسلّم الوردية. لازم ترجع بنفس الحساب على نفس الجهاز عشان تراجع الطلبات.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج فقط')),
              FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('الرجوع للمزامنة')),
            ],
          ),
        );
        if (leave != true || !mounted || client != api || bound != sync) {
          if (mounted) setState(() => loading = false);
          return;
        }
      }
    }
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

  RouterDrawer? router;
  bool preparing=false, serverPanel=false;
  Future<void> enterRouter()async{
    final current=api;
    if(current==null || preparing || router!=null || profile==null)return;
    String first='',second='';
    final code=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      scrollable:true,title:const Text('شغل على الراوتر'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('افتح وردية فاضية باسمك. الجهاز ده هيبقى الكاشير الوحيد لحد المزامنة. لازم راوتر المحل وجهاز PS4 مربوط. مدة التشغيل ١٢ ساعة. احتفظ بالرمز لفتح الوردية بدون نت.'),
        const SizedBox(height:12),
        TextField(obscureText:true,keyboardType:TextInputType.number,onChanged:(v)=>first=asciiDigits(v),
          decoration:const InputDecoration(labelText:'رمز الوردية من ٦ إلى ١٠ أرقام')),
        const SizedBox(height:12),
        TextField(obscureText:true,keyboardType:TextInputType.number,onChanged:(v)=>second=asciiDigits(v),
          decoration:const InputDecoration(labelText:'تأكيد الرمز')),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,first==second?first:''),child:const Text('تجهيز الوردية'))]));
    if(!mounted || code==null || current!=api)return;
    if(!RegExp(r'^[0-9]{6,10}$').hasMatch(code)){snack('راجع الرمز والتأكيد');return;}
    setState(()=>preparing=true);
    try{
      await sync.atShiftBoundary(()async{
        await sync.sync(current);
        if(sync.pending.value>0 || sync.failed.value>0 || sync.storageError.value)
          throw const ApiError(409,'راجع الطلبات المعلقة والمرفوضة الأول');
        while(_reportingLocal || refreshing){await Future<void>.delayed(const Duration(milliseconds:150));}
        if(!mounted || current!=api || profile==null)return;
        final ready=await RouterDrawer.prepare(current,profile!,code);
        router=ready;
        await ready.unlock(code);
      });
    }catch(e){
      if(mounted)snack(e is ApiError?e.message:'تعذر تجهيز الوردية. راجع شبكة المحل وجرّب بنفس الحساب.');
    }finally{if(mounted)setState(()=>preparing=false);}
  }

  void finishRouter(){
    final bound=router!;
    setState((){
      router=null;
      api=bound.api;stale=true;boardRevision++;
      _lastPull=null;
    });
    snack('السيرفر استلم الشغل. راجع الوردية والجرد قبل الإقفال.');
    unawaited(refresh());
    unawaited(reportLocalStatus());
  }

  bool wide = false;
  int columns = 2;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if(router!=null)return RouterScreen(drawer:router!,done:finishRouter);
    if(preparing)return const Scaffold(body:Center(child:Text('جاري تجهيز الوردية على شبكة المحل…')));
    final connected = api != null;
    final width = MediaQuery.sizeOf(context).width;
    wide = width >= 900;
    columns = pictureLayout ? (width < 340 ? 1 : width < 620 ? 2 : width < 820 ? 3 : 4) : width >= 1500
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
                if (connected) _networkBadge(compact: true),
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
      // Small floating store button. The app is RTL, so the default (end) location places it
      // in the bottom-left corner, WhatsApp-style, instead of the big card on the board.
      floatingActionButton:
          connected && api != null ? StorefrontFab(api: api!) : null,
      body: SafeArea(
        child: Column(
          children: [
            // Live connection + sync status: shows "شغّال أوفلاين", pending and failed
            // counts, and a "مزامنة الآن" retry. Hidden entirely while online with nothing queued.
            if (connected && api != null)
              SyncStatusBanner(
                controller: sync,
                onRetry: refresh,
              ),
            Expanded(
              child: deskConsole
                  ? desktopConsole(colors)
                  : Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: connected && pictureLayout ? 900 : 540),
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
    if(serverPanel && !kIsWeb){
      return Center(child:SingleChildScrollView(padding:const EdgeInsets.all(16),child:Card(
        child:Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('إعداد الاتصال',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
          const SizedBox(height:10),serverStatus(colors),
          const SizedBox(height:12),FilledButton(onPressed:()=>setState((){serverPanel=false;error=null;}),child:const Text('رجوع للدخول')),
        ])))));
    }
    if(entry=='login'){
      return LayoutBuilder(builder:(context,box){
        final w=math.min(404.0,box.maxWidth-20);
        final small=box.maxHeight<435;
        return Center(child:FittedBox(fit:BoxFit.scaleDown,child:SizedBox(width:w,child:Card(
          margin:EdgeInsets.zero,child:Padding(padding:EdgeInsets.all(small?12:20),child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
              Row(children:[
                const Expanded(child:Text('تسجيل الدخول',style:TextStyle(fontWeight:FontWeight.bold,fontSize:19))),
                if(!kIsWeb)TextButton(onPressed:loading?null:()=>setState((){serverPanel=true;password.clear();}),
                  child:const Text('إعداد الاتصال')),
              ]),
              if(!small)Padding(padding:const EdgeInsets.only(bottom:12),child:Text(
                _selected==null?'اختار السيرفر من إعداد الاتصال':'${_selected!.networkLabel} · ${_selected!.origin.host}',
                maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:colors.onSurfaceVariant,fontSize:12))),
              const SizedBox(height:10),
              TextField(controller:username,textInputAction:TextInputAction.next,autocorrect:false,
                decoration:const InputDecoration(labelText:'اسم المستخدم')),
              const SizedBox(height:12),
              TextField(controller:password,obscureText:true,onSubmitted:(_)=>login(),
                decoration:const InputDecoration(labelText:'كلمة السر')),
              if(error!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(error!,style:TextStyle(color:colors.error,fontSize:13))),
              const SizedBox(height:14),
              FilledButton(onPressed:loading||searching?null:login,child:Text(action)),
              Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
                Expanded(child:TextButton(onPressed:loading?null:()=>selectEntry('owner'),child:const FittedBox(fit:BoxFit.scaleDown,child:Text('صاحب محل جديد')))),
                Expanded(child:TextButton(onPressed:loading?null:()=>selectEntry('staff'),child:const FittedBox(fit:BoxFit.scaleDown,child:Text('انضم كاستاف')))),
              ]),
          ]))))));
      });
    }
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
                      if(!kIsWeb)TextButton(onPressed:()=>setState((){password.clear();serverPanel=true;}),child:const Text('إعداد الاتصال')),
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
                          onPressed: loading || searching ? null : login,
                          child: Text(
                            action,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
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

  ShopApi? get _selected {
    try {
      return widget.apiFactory(ShopApi.parseOrigin(server.text, allowLocalHttp: allowLocalHttp));
    } catch (_) { return null; }
  }

  Future<void> _probeServer() async {
    final selected = _selected;
    final id = ++_probeId;
    if (selected == null) {
      setState(() { _checking = false; _reachable = false; });
      return;
    }
    setState(() { _checking = true; _reachable = null; });
    final ok = await selected.health();
    if (!mounted || id != _probeId || api != null) return;
    setState(() { _checking = false; _reachable = ok; });
  }

  Future<void> _discoverLan() async {
    if (kIsWeb || loading || searching || api != null) return;
    final id = ++_probeId;
    setState(() { searching = true; _checking = false; error = null; });
    String? candidate;
    try {
      candidate = await ServerLocator.listenForBeacon(const Duration(seconds: 4));
    } catch (_) {}
    if (!mounted || id != _probeId || api != null) return;
    setState(() => searching = false);
    if (candidate == null) {
      setState(() {
        advanced = true;
        error = 'ما وصلش إعلان السيرفر. اكتب عنوان كمبيوتر المحل يدويًا.';
      });
      return;
    }
    final address = candidate;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأكيد كمبيوتر المحل'),
      content: Text('طابق العنوان مع كمبيوتر الكاشير قبل تسجيل الدخول.\n$address'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('استخدم العنوان')),
      ],
    ));
    if (confirmed != true || !mounted || id != _probeId || api != null) return;
    setState(() {
      password.clear();
      server.text = address;
      advanced = true;
    });
    await _probeServer();
  }

  Future<void> _chooseServer(bool local) async {
    final id = ++_probeId;
    final previous = await locator.previous(local);
    if (!mounted || id != _probeId || loading || api != null) return;
    final fallback = Uri.tryParse(defaultServer);
    final configured = fallback != null && fallback.hasAuthority &&
        ShopApi.localAddress(fallback) == local ? defaultServer : '';
    final target = _selected?.local == local ? server.text :
        previous ?? (configured.isNotEmpty ? configured :
        local && !kIsWeb && Platform.isWindows ? 'http://127.0.0.1:5080' : '');
    setState(() {
      if (server.text != target) password.clear();
      server.text = target;
      advanced = local || target.isEmpty;
      _checking = false;
      _reachable = null;
      error = null;
    });
    if (target.isNotEmpty) await _probeServer();
  }

  Widget serverStatus(ColorScheme colors) {
    final selected = _selected;
    final label = selected?.networkLabel ?? 'اختار السيرفر';
    final status = _checking || searching ? 'جاري الفحص' : _reachable == true
        ? 'نجح الفحص' : _reachable == false ? 'تعذّر الاتصال' : 'لم يتم الفحص';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!kIsWeb) Wrap(spacing: 6, children: [
        ChoiceChip(label: const Text('شبكة المحل'), selected: selected?.local == true,
          onSelected: loading || searching ? null : (_) => _chooseServer(true)),
        ChoiceChip(label: const Text('سحابي'), selected: selected?.local == false,
          onSelected: loading || searching ? null : (_) => _chooseServer(false)),
      ]),
      Row(children: [
        Icon(_reachable == true ? Icons.check_circle : Icons.dns_outlined,
          color: _reachable == true ? Colors.green : _reachable == false ? colors.error : colors.primary, size: 18),
        const SizedBox(width: 6),
        Expanded(child: Text('$label · $status', style: const TextStyle(fontSize: 13))),
        IconButton(tooltip: 'فحص السيرفر', onPressed: loading || _checking || searching ? null : _probeServer,
          icon: const Icon(Icons.refresh)),
      ]),
      if (!advanced && selected != null) Text(selected.origin.origin,
          textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 13)),
      if (!kIsWeb) Wrap(children: [
        TextButton(onPressed: loading || searching ? null : _discoverLan,
          child: const Text('بحث في الشبكة')),
        TextButton(onPressed: loading || searching ? null : () => setState(() => advanced = !advanced),
          child: Text(advanced ? 'إخفاء' : 'إعداد متقدم')),
      ]),
      if (!kIsWeb && advanced) TextField(
        controller: server, enabled: !loading && !searching,
        textDirection: TextDirection.ltr, keyboardType: TextInputType.url,
        onChanged: (_) => setState(() {
          ++_probeId; _checking = false; _reachable = null;
          password.clear();
        }),
        onSubmitted: (_) => _probeServer(),
        decoration: const InputDecoration(labelText: 'عنوان السيرفر',
          hintText: 'http://192.168.1.40:5080',
          helperText: 'اكتب عنوان كمبيوتر المحل الحالي على الشبكة الموثوقة', helperMaxLines: 2),
      ),
    ]);
  }

  Widget _networkBadge({required bool compact}) {
    final client = api!;
    final activeSync = sync;
    return ValueListenableBuilder<bool>(
      valueListenable: activeSync.online,
      builder: (context, online, _) {
        final ready = _fresh && online;
        final label = client.networkLabel;
        final status = ready ? 'متصل' : refreshing && savedAt == null ? 'فحص' : 'غير متصل';
        final color = ready ? const Color(0xff67dda5) : const Color(0xffffb459);
        return TextButton.icon(
          key: const ValueKey('server-status'),
          onPressed: () => _networkDetails(client,activeSync),
          icon: Icon(client.local ? Icons.lan_outlined : Icons.cloud_outlined,
              color: compact ? null : color, size: 17),
          label: Text('$label · $status', style: TextStyle(
              color: compact ? null : color, fontSize: compact ? 11 : 13)),
        );
      },
    );
  }

  Future<void> _networkDetails(ShopApi client, SyncController controller) async {
    await controller.refreshCounts();
    if (!mounted || client != api || controller != sync) return;
    final at = validatedAt ?? savedAt;
    bool startLocal=false;
    final retry = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('الاتصال والمزامنة'),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('السيرفر ${client.networkLabel}'),
        SelectableText(client.origin.origin, textDirection: TextDirection.ltr),
        const SizedBox(height: 10),
        if (_fresh && _latency != null) Text('آخر رد للأجهزة والحساب خلال $_latency مللي ثانية')
        else const Text('بيانات الأجهزة غير مؤكدة حاليًا'),
        Text(at == null ? 'لم تصل بيانات' : 'آخر تحديث للأجهزة ${at.toLocal().toString().substring(0,19)}'),
        const Divider(),
        if (controller.storageError.value) const Text('تعذر فحص الطلبات المحفوظة')
        else Text('طلبات هذا الجهاز المعلقة ${controller.pending.value} · المرفوضة ${controller.failed.value}'),
        const SizedBox(height: 8),
        if(!kIsWeb && (Platform.isAndroid || Platform.isWindows) && hasPermission('sessions') && hasPermission('invoices'))
          OutlinedButton(onPressed:(){startLocal=true;Navigator.pop(ctx,false);},child:const Text('شغل على الراوتر')),
        Text(client.local
          ? 'شغّل الفون والكمبيوتر على نفس سيرفر المحل. الاتصال المحلي لا يحتاج إنترنت. الطلبات هنا لا تنتقل للسحابة.'
          : 'الطلبات تخص السيرفر الظاهر هنا. الاتصال براوتر المحل لا يحوّل الحساب تلقائيًا لسيرفر محلي.'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('رجوع')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('تحديث ومزامنة')),
      ],
    ));
    if(startLocal && mounted && client==api){await enterRouter();return;}
    if (retry == true && mounted && client == api) {
      _lastPull = _lastExtras = null;
      await refresh();
    }
  }

  // ===================== Desktop cashier console =====================

  /// Status derived once, shared by the grid cards and the side panel.
  ({int tone, String label, int secs, bool running, bool ended, bool idle})
  deviceStatus(Map row, bool old) {
    final session = row['session'] as Map?;
    final running = session?['state'] == 'running';
    final original = (session?['remainingSeconds'] as num?)?.toInt() ?? 0;
    final elapsed = running && session?['_local'] != true ? boardDrift(old,session) : 0;
    final secs = (original - elapsed).clamp(0, 999999).toInt();
    final offline = !_online(row);
    final openTime = session?['openTime'] == true;
    final critical = running && !openTime && secs <= 60;
    final low = running && !openTime && secs <= 300;
    final ended = session?['state'] == 'ended' || (running && secs == 0);
    final label = ended ? 'بانتظار التحصيل' : row['relay']==true && row['heartbeatsEnabled']==false?'خمول':offline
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
    if (!_extending.add(id)) return;
    Map<String,dynamic>? res;
    try {
      res = await call('/api/sessions/$id/extend', {'minutes': minutes, 'requestId':sync.queue.newRequestId()});
    } finally { _extending.remove(id); }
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
    if (!isOwner || (_localSess.isEmpty && _localInvoices.isEmpty)) return const SizedBox.shrink();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final total = _localInvoices.where((i) => (i['paidAtMs'] as int) >= today)
        .fold<num>(0, (sum, i) => sum + (i['total'] as num));
    return Card(
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.wifi_tethering),
        title: Text('أرشيف قديم غير مرحّل · تحصيل اليوم ${egpLabel(total)} · معلق ${_localSess.length}'),
        subtitle: const Text('سجل محفوظ للرجوع إليه فقط؛ راجعه مع الإيراد ولا تحصّل مرتين'),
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
            actions: [
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _clearLocalLedger();
                },
                child: const Text('تم المراجعة — امسح السجل'),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
            ],
          )),
        ),
      ),
    );
  }

  /// Clears the old, un-synced local ledger (reference-only sessions + invoices) after the
  /// owner has reconciled it with the real revenue. Reference-only data, so this only removes
  /// the local journal — it never touches server records — and it asks to confirm first.
  Future<void> _clearLocalLedger() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مسح السجل المحلي'),
        content: const Text(
          'ده هيشيل السجل القديم غير المزامن نهائيًا من الجهاز ده. تأكد إنك راجعته مع الإيراد الأول عشان ما يضيعش. تكمّل؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('امسح'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final key = _localKey;
    setState(() {
      _localSess.clear();
      _localInvoices.clear();
    });
    if (key != null) {
      try {
        await storage.delete(key: key);
      } catch (_) {}
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اتمسح السجل المحلي القديم.')),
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
        (stale && !validCachedSubscription(profile, now));
    final old = expired || stale || (age) > const Duration(seconds: 25);
    final shown = expired ? <Map<String, dynamic>>[] : devices;
    final online = shown.where(_online).length;
    final offline = shown.where((d) => !_online(d)).length;
    final active = shown.where((d) => _playing(d,old)).length;
    final free = shown
        .where((d) => _online(d) && d['session'] == null)
        .length;
    final filtered = shown.where(matchesStation).where((d) => switch (filter) {
      1 => _playing(d,old),
      4 => d['session'] != null && !_playing(d,old),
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
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                alarmBanner(colors),
                localLedgerNotice(),
                consoleStats(colors, stats, offline, active, free),
                const SizedBox(height: 6),
                consoleToolbar(colors),
                const SizedBox(height: 6),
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
    return Container(color:navy,padding:const EdgeInsets.symmetric(horizontal:16,vertical:3),
      child:Row(children:[
        Expanded(child:Text(shop,maxLines:1,overflow:TextOverflow.ellipsis,
            style:const TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))),
        _networkBadge(compact:false),
        const SizedBox(width:14),
        TextButton(onPressed:openInvoices,child:const Text('الفواتير',style:TextStyle(color:Colors.white))),
        TextButton(onPressed:showSettings,child:const Text('المزيد',style:TextStyle(color:Colors.white))),
      ]));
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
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
        if (hasPermission('revenue')) ...[
          cell(
            Icons.account_balance_wallet_outlined,
            'فواتير النهاردة',
            stats?['todayTotal'] == null ? '—' : egpLabel(stats!['todayTotal']),
            1,
          ),
          const SizedBox(width:12),
        ],
        cell(Icons.pending_actions_outlined, 'غير محصل',stats==null?'—':egpLabel(stats['outstandingSessions']),2),
        if(!isOwner) ...[const SizedBox(width:12), cell(Icons.schedule,'مدة ورديتي',shiftClock,0)],
      ],
    );
  }

  bool matchesStation(Map row) => stationFilter == null || row['type'] == stationFilter;

  Widget stationPicker({required List<Map<String,dynamic>> shown}) => PopupMenuButton<String>(
    tooltip: 'تصفية حسب النشاط',
    icon: Icon(stationFilter == null ? Icons.tune : deviceIcon(stationFilter),
      color: stationFilter == null ? null : const Color(0xffd49b12)),
    initialValue: stationFilter ?? '*',
    onSelected: (type) => setState(() => stationFilter = type == '*' ? null : type),
    itemBuilder: (_) => [
      PopupMenuItem(value: '*', child: Text('كل الأنشطة  (${shown.length})')),
      for (final type in stationLabels.keys)
        if (shown.any((row) => row['type'] == type))
          PopupMenuItem(value: type, child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 36, child: DeviceArtwork(type: type,height: 32)),
            const SizedBox(width: 10),
            Text('${deviceTypeLabel(type)}  (${shown.where((d) => d['type'] == type).length})'),
          ])),
    ],
  );

  Widget stationTile(ColorScheme colors, Map<String,dynamic> row, bool old) {
    final type = row['type']?.toString();
    final cafe = type == 'cafe';
    final s = row['session'] as Map?;
    final status = deviceStatus(row,old);
    final bill = liveSession(s, s?['_local'] == true ? 0 : boardDrift(old,s));
    final open = s?['openTime'] == true;
    final tap = deviceCardAction(row,old);
    final dark = colors.brightness == Brightness.dark;
    final ink = dark ? const Color(0xfff4f5f8) : const Color(0xff141b27);
    final muted = dark ? const Color(0xffb6bbc5) : const Color(0xff4f5b69);
    final warning = status.ended || status.tone == 3;
    const gold = Color(0xffffc539);
    final amber = dark ? gold : const Color(0xff805200);
    final cyan = dark ? const Color(0xff67dffa) : const Color(0xff006782);
    final accent = old ? muted : warning ? (dark ? const Color(0xffff8289) : const Color(0xffaf2338))
      : status.idle || status.tone == 2 ? amber : cyan;
    final pads = row['controllers'];
    final ps = type == 'ps4' || type == 'ps5';
    final mode = s?['playLabel'] ?? 'عادي';
    final note = old ? 'تقديري • آخر بيانات محفوظة' : row['controlPending'] == true ? 'في انتظار تأكيد اللعب'
      : cafe ? 'الطلبات فقط' : s == null ? deviceTypeLabel(type)
      : ps ? "${mode == 'عادي' ? 'سنجل' : mode}${pads is num && pads > 0 ? ' • $pads دراع' : ' • ${egpLabel(s['rate'])}/ساعة'}"
      : deviceTypeLabel(type);
    final button = s == null ? (old ? 'حدّث البيانات' : tap == null ? 'غير متاح' : cafe ? 'فتح ترابيزة' : 'ابدأ جلسة')
      : cafe ? 'إدارة الطلبات' : 'تفاصيل الجلسة';
    Widget metric(String label,String value,Color color) => Expanded(child: Container(
      padding: const EdgeInsets.symmetric(vertical: 7,horizontal: 4),
      decoration: BoxDecoration(color: ink.withValues(alpha: .055),borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        Text(label,style: TextStyle(fontSize: 10,color: muted),maxLines: 1,overflow: TextOverflow.ellipsis),
        const SizedBox(height: 3),
        FittedBox(fit: BoxFit.scaleDown, child: Text(value,textDirection: TextDirection.ltr,
          style: TextStyle(fontSize: 15,color: color,fontWeight: FontWeight.bold))),
      ]),
    ));
    return Material(
      color: dark ? const Color(0xff171a20) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: s == null ? muted.withValues(alpha:.23) : accent.withValues(alpha:.60))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey("device-card-${row['id']}"), onTap: tap,
        child: Padding(padding: EdgeInsets.all(wide ? 8 : 11), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(row['name']?.toString() ?? deviceTypeLabel(type),maxLines: 1,overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16,color: ink,fontWeight: FontWeight.bold)),
            const SizedBox(height: 3),
            Row(children: [
              Icon(Icons.circle,size: 7,color: accent), const SizedBox(width: 5),
              Expanded(child: Text(old ? 'بيانات محفوظة' : cafe && status.running && !status.ended ? 'ترابيزة مفتوحة' : status.label,
                maxLines: 1,overflow: TextOverflow.ellipsis,style: TextStyle(color: accent,fontSize: 11,fontWeight: FontWeight.bold))),
            ]),
            if (pictureLayout) Container(
              margin: EdgeInsets.symmetric(vertical: wide?2:6),
              decoration: BoxDecoration(gradient: RadialGradient(radius:.68,colors:[
                (s == null ? gold : accent).withValues(alpha: dark ? .15 : .20), Colors.transparent])),
              child: DeviceArtwork(type: type, height: wide ? 64 : 96),
            ) else const SizedBox(height: 12),
            if (s != null) Row(children: [
              metric('الحساب',egpLabel(bill.total),amber),
              const SizedBox(width: 5),
              metric(open ? 'المدة' : 'المتبقي',hms(open ? bill.elapsed : bill.remaining),warning ? accent : cyan),
            ]) else Center(child: FittedBox(fit: BoxFit.scaleDown,child: Text(
              cafe ? 'من غير رسوم وقت' : '${egpLabel(row['hourlyRate'])} / ساعة',
              style: TextStyle(fontSize: 14,color: ink,fontWeight: FontWeight.bold)))),
            const Spacer(),
            Padding(padding: EdgeInsets.symmetric(vertical: wide?4:8),
              child: Text(note,textAlign: TextAlign.center,maxLines: 2,overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12,color: row['controlPending'] == true ? amber : muted))),
            FilledButton(onPressed: tap,
              style: FilledButton.styleFrom(backgroundColor: status.ended ? const Color(0xffff8589) : wide && s==null?amber.withValues(alpha:.10):gold,
                visualDensity:wide?VisualDensity.compact:VisualDensity.standard,
                tapTargetSize:wide?MaterialTapTargetSize.shrinkWrap:MaterialTapTargetSize.padded,
                foregroundColor: wide && s==null?amber:const Color(0xff17150f), minimumSize: Size(0,wide?38:44),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
              child: FittedBox(fit: BoxFit.scaleDown,child: Row(mainAxisSize: MainAxisSize.min,children:[

                Text(button,style: const TextStyle(fontWeight: FontWeight.bold,fontSize: 13)),
              ]))),
          ],
        )),
      ),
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

  int boardDrift(bool old, [Map? session]) {
    if (old && session?['id'] == null) return 0;
    final sample = session?['_sampleAtMs'];
    final at = sample is int ? DateTime.fromMillisecondsSinceEpoch(sample) : validatedAt ?? savedAt;
    return at == null ? 0 : DateTime.now().difference(at).inSeconds.clamp(0, 43200).toInt();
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
        Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
        for (final (i, label) in ['الكل', 'شغال', 'متاح', 'غير متصل', 'بانتظار التحصيل'].indexed)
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
        ]))),
        stationPicker(shown: devices),
        TextButton(onPressed:refreshing?null:refresh,child:const Text('تحديث')),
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
        final cols = (constraints.maxWidth / (pictureLayout ? 245 : 300)).floor().clamp(1, 7).toInt();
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
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Widget consoleCard(ColorScheme colors, Map<String, dynamic> row, bool old) {
    if (pictureLayout || row['type'] == 'cafe') return stationTile(colors, row, old);
    final dark = colors.brightness == Brightness.dark;
    final st = deviceStatus(row, old);
    final session = row['session'] as Map?;
    final (accent, surface) = tints(colors, st.tone);
    final name = row['name']?.toString() ?? 'جهاز';
    final typeLabel = deviceTypeLabel(row['type']);
    final canStart = row['online'] == true || row['isVirtual'] == true;
    final sid = (session?['id'] as num?)?.toInt();
    final openTime = session?['openTime'] == true;
    final bill = liveSession(session, session?['_local'] == true ? 0 : boardDrift(old,session));
    // Active (running/ending) cards glow in their status colour; idle/offline stay calm.
    final lively = session != null && _online(row);
    final onTap = deviceCardAction(row, old);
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
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('device-card-${row['id']}'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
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
                    Expanded(
                      child: Text(
                        '${session == null ? 'سعر الساعة' : (session['playLabel'] ?? 'عادي') == 'عادي' ? 'سنجل' : session['playLabel']} · ${egpLabel(session?['rate'] ?? row['hourlyRate'])}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(width: 8),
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
                              'إدارة الجلسة',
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
                          onPressed: sid == null || sid <= 0 || old || openTime ||
                                  (session['state'] != 'running' && session['state'] != 'paused')
                              ? null : () => quickExtend(sid, 15),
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
          ),
        ),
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
        (stale && !validCachedSubscription(profile, now));
    final old = expired || stale || age > const Duration(seconds: 25);
    final shown = expired ? <Map<String, dynamic>>[] : devices;
    final online = shown.where(_online).length;
    final active = shown.where((d) => _playing(d,old)).length;
    final filtered = shown.where(matchesStation)
        .where(
          (d) => switch (filter) {
            1 => _playing(d,old),
            4 => d['session'] != null && !_playing(d,old),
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
          if (isOwner && license?['required'] == true &&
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
              if (hasPermission('revenue')) stat(
                colors,
                Icons.account_balance_wallet_outlined,
                stats?['todayTotal'] == null ? '—' : egpLabel(stats!['todayTotal']),
                'فواتير اليوم',
              ),
              stat(colors, Icons.pending_actions_outlined, stats == null ? '—' : egpLabel(stats['outstandingSessions']), 'غير محصّل', tone: 2),
              if(!isOwner) stat(colors, Icons.schedule, shiftClock, 'مدة ورديتي'),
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
                'جاهز أو متصل',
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
              stationPicker(shown: shown),
              layoutPicker(),
              if (!kIsWeb) IconButton(
                onPressed: openSearch,
                icon: const Icon(Icons.wifi_find_outlined, size: 18),
                tooltip: 'بحث عن PS4 / PS5',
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
                  'بانتظار التحصيل',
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
    if (pictureLayout && !wide) {
      return SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
        for (final tile in tiles) SizedBox(width:(MediaQuery.sizeOf(context).width-24)/2, child:tile),
      ]));
    }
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
    if (!isOwner) return null;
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

  void openShifts(ShopApi client) {
    final shopId = (profile?['shop'] as Map?)?['id'];
    final userId = (profile?['user'] as Map?)?['id'];
    final bound = sync;
    final scope = '${client.origin}:$shopId:$userId';
    if (shopId is! int || userId is! int || _syncScope != scope || api != client) {
      snack('استنى تحديث بيانات الحساب وجرب تاني.');
      unawaited(refresh());
      return;
    }
    final handover = ShiftHandover(
      api: client, sync: bound, cache: syncCache, shopId: shopId, userId: userId,
      isCurrent: () => mounted && api == client && sync == bound && _syncScope == scope,
      onCommitted: () {
        boardRevision++;
        _lastExtras = null;
        unawaited(refresh());
      },
    );
    pushScreen(ShiftsScreen(api: client, owner: isOwner, handover: handover));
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

  int? _lastAutoRateId;
  String? _rateScope;
  void handleAlarms() {
    final notices = alarms.where((a) => a['type']=='auto_rate').toList();
    if (_rateScope != _syncScope) {
      _rateScope = _syncScope;
      _lastAutoRateId = null;
    }
    final last = _lastAutoRateId;
    _lastAutoRateId = notices.fold<int>(last ?? 0, (v, a) => math.max(v, _alarmId(a)));
    if (last != null) {
      final messages = notices.where((a) => _alarmId(a)>last)
          .map((a) => "${a['deviceName']} · ${a['message']}").join('\n');
      if (messages.isNotEmpty && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(messages)));
      }
    }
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
    if (!isOwner) return;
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
            if(wide) ...[
              Wrap(spacing:8,runSpacing:6,children:[
                TextButton(onPressed:openStock,child:const Text('المخزن')),
                if(hasPermission('revenue'))TextButton(onPressed:openRevenue,child:const Text('الإيراد')),
                if(!kIsWeb)TextButton(onPressed:openSearch,child:const Text('ربط الأجهزة')),
                layoutPicker(),
                TextButton(onPressed:()=>widget.toggleTheme(Theme.of(context).brightness==Brightness.dark),child:const Text('تبديل المظهر')),
                TextButton(onPressed:(){Navigator.of(context).pop();logout();},child:const Text('خروج')),
              ]),
            ],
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
                      openShifts(client),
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
                  title: const Text('الحضور والمرتبات'),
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
                  if (isOwner) ListTile(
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
    if (pictureLayout || row['type'] == 'cafe') return stationTile(colors, row, old);
    final session = row['session'] as Map?;
    final running = session?['state'] == 'running';
    final original = (session?['remainingSeconds'] as num?)?.toInt() ?? 0;
    final elapsed = running && session?['_local'] != true ? boardDrift(old,session) : 0;
    final secs = (original - elapsed).clamp(0, 999999);
    final bill = liveSession(session, session?['_local'] == true ? 0 : boardDrift(old,session));
    final secsInt = bill.remaining;
    final offline = !_online(row);
    final openTime = session?['openTime'] == true;
    // Low-time warning tiers (ignored for open-time sessions, which have no end).
    final critical = running && !openTime && secsInt <= 60;
    final low = running && !openTime && secsInt <= 300;
    final state = (session?['state']=='ended' || (running && secsInt==0)) ? 'بانتظار التحصيل' : offline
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
      if (session != null)
        (session['playLabel'] ?? 'عادي') == 'عادي' ? 'سنجل' : session['playLabel'].toString(),
      if (pads != null && pads > 0) '🎮×$pads',
      if(row['controlPending']==true) 'في انتظار تأكيد اللعب',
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
      child: InkWell(
        key: ValueKey('device-card-${row['id']}'),
        onTap: deviceCardAction(row, old),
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
                      canStart ? 'ابدأ جلسة' : 'مش متصل',
                      style: compactButtonText,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Card taps only open a form/sheet. No tap can start or charge a session directly.
  VoidCallback? deviceCardAction(Map<String, dynamic> row, bool old) {
    final session = row['session'] as Map?;
    if (session != null) {
      final id = (session['id'] as num?)?.toInt();
      if (id == null || id <= 0) return null;
      return () => showSession(row, row['name']?.toString() ?? 'جهاز');
    }
    if (old || _starting.contains(row['id']) ||
        (row['online'] != true && row['isVirtual'] != true)) return null;
    return () => startSession(row);
  }

  bool hasPermission(String permission) =>
      isOwner ||
      ((profile?['user'] as Map?)?['permissions'] as List?)?.contains(
            permission,
          ) ==
          true;

  String get shiftClock {
    final opened = DateTime.tryParse('${summary?['shiftOpenedAt']}');
    if(opened==null) return 'لا توجد وردية مفتوحة باسمك';
    final minutes = DateTime.now().difference(opened).inMinutes.clamp(0,999999).toInt();
    return '${minutes ~/ 60} س ${minutes % 60} د';
  }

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
      // Time and billing operations require an authoritative server response.
      final res =
          await sync.mutate(client, path, body: body, method: method, label: path, queueWhenOffline: false);
      if (client != api || !mounted) return null;
      boardRevision++;
      _lastExtras = null;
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
    if (_deviceDialogOpen || _starting.contains(row['id'])) return;
    final initiatingClient = api;
    _deviceDialogOpen = true;
    Map<String, dynamic>? request;
    try {
      request = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Theme.of(context).cardTheme.color,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (_) => StartSessionSheet(device: row, canSetRate: isOwner),
      );
    } finally {
      _deviceDialogOpen = false;
    }
    if (request == null || !mounted || initiatingClient != api) return;
    if (_starting.contains(row['id'])) return;
    setState(() => _starting.add(row['id']));
    try {
      final res = await call('/api/devices/${row['id']}/session', request);
      if (mounted && initiatingClient == api && res != null && res['id'] != null) {
        unawaited(reportLocalStatus());
        if (mounted) setState(() {
          boardRevision++;
          final fresh = {...res, '_sampleAtMs':DateTime.now().millisecondsSinceEpoch};
          for (final d in devices) {
            if (d['id'] == row['id']) d['session'] = fresh;
          }
        });
        if (row['type'] == 'cafe') {
          await showSession({...row, 'session': res}, row['name'].toString());
          return;
        }
        snack(row['relay']==true
            ? 'بدأ الحساب على ${row['name']}. راجع تأكيد الجهاز من الكارت.'
            : 'بدأت الجلسة على ${row['name'] ?? 'الجهاز'}');
      }
    } finally {
      if (mounted) setState(() => _starting.remove(row['id']));
    }
  }

  Future<void> showSession(Map<String, dynamic> row, String name) async {
    final client = api;
    final id = ((row['session'] as Map?)?['id'] as num?)?.toInt();
    if (_deviceDialogOpen || client == null || id == null || id <= 0) return;
    _deviceDialogOpen = true;
    try {
      await showModalBottomSheet<bool>(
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
          sync: _syncScope == 'unbound' ? null : sync,
          initialSession: Map<String,dynamic>.from(row['session'] as Map),
          sampledAt: validatedAt ?? savedAt,
          cachedMenu: hasPermission('items') ? syncCache.menuList : const [],
          initiallyOffline: !_fresh,
        ),
      );
    } finally {
      _deviceDialogOpen = false;
      // Back, outside-tap and swipe dismissal must also refresh the shared board.
      if (mounted && api == client) {
        boardRevision++;
        _lastExtras = null;
        unawaited(reportLocalStatus());
        unawaited(refresh());
      }
    }
  }

}
