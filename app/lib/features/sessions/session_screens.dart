// Sessions: start, live session, menu picker, invoice.
part of '../../main.dart';

class StartSessionSheet extends StatefulWidget {
  const StartSessionSheet({
    required this.device,
    this.canSetRate = true,
    super.key,
  });
  final Map<String, dynamic> device;
  final bool canSetRate;
  @override
  State<StartSessionSheet> createState() => _StartSessionSheetState();
}

class _StartSessionSheetState extends State<StartSessionSheet> {
  late final TextEditingController minutes;
  late final TextEditingController rate;
  String? error;
  bool openTime = false;
  String playLabel = 'عادي';

  double? _rateOf(String key) {
    final v = widget.device[key];
    return v is num && v > 0 ? v.toDouble() : null;
  }

  double? get singleRate => _rateOf('hourlyRate');
  double? get doubleRate => _rateOf('doubleRate');
  double? get multiRate => _rateOf('multiRate');

  @override
  void initState() {
    super.initState();
    minutes = TextEditingController(
      text: '${widget.device['defaultMinutes'] ?? 60}',
    );
    rate = TextEditingController(text: egpNumber(widget.device['hourlyRate']));
  }

  @override
  void dispose() {
    minutes.dispose();
    rate.dispose();
    super.dispose();
  }

  void pickMinutes(int m) {
    minutes.text = '$m';
    setState(() => error = null);
  }

  void pickRate(String label, double r) {
    rate.text = egpNumber(r);
    setState(() { playLabel = label; error = null; });
  }

  void submit() {
    if (widget.device['type'] == 'cafe') {
      Navigator.pop(context, <String, dynamic>{'openTime':true, 'playLabel':'طلبات'});
      return;
    }
    final m = int.tryParse(asciiDigits(minutes.text).trim());
    final r = double.tryParse(
      asciiDigits(rate.text).trim().replaceAll(',', '.'),
    );
    String? problem;
    if (!openTime && (m == null || m < 1 || m > 600)) {
      problem = 'المدة من دقيقة لـ ٦٠٠ دقيقة';
    } else if (widget.canSetRate && (r == null || !r.isFinite || r <= 0 || r > 10000 || (r * 100 - (r * 100).round()).abs() > .00001)) {
      problem = 'سعر الساعة لازم يكون رقم أكبر من صفر';
    }
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      if (openTime) 'openTime': true else 'minutes': m!,
      'playLabel': playLabel,
      if (widget.canSetRate && r != null && r != (playLabel == 'زوجي' ? doubleRate : playLabel == 'مالتي' ? multiRate : singleRate))
        'rate': r,
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (errorInk, errorBg) = tints(colors, 3);
    final console = const {'ps4', 'ps5'}.contains(widget.device['type']);
    final unconfirmed = console && widget.device['isVirtual'] != true &&
        widget.device['online'] == false;
    // rate tiers this device actually has configured (single always; double/multi if priced)
    final tiers = <(String, double)>[
      if (singleRate != null) ('عادي', singleRate!),
      if (doubleRate != null) ('زوجي', doubleRate!),
      if (multiRate != null) ('مالتي', multiRate!),
    ];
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
                  iconChip(colors, Icons.play_arrow, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'بداية جلسة · ${widget.device['name'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: 'إغلاق',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (widget.device['type'] == 'cafe') ...[
                const DeviceArtwork(type:'cafe',height:110),
                const SizedBox(height:12),
                const Text('هتتحاسب على الطلبات بس، من غير رسوم وقت.', textAlign: TextAlign.center),
              ] else ...[
              if (unconfirmed) ...[
                Text('اتصال البلايستيشن مش مؤكّد. راجع الربط على شبكة المحل قبل البدء.',
                    style: TextStyle(color: errorInk, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
              ],
              // Timed vs open-ended time
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('بالوقت'), icon: Icon(Icons.timer_outlined)),
                  ButtonSegment(value: true, label: Text('وقت مفتوح'), icon: Icon(Icons.all_inclusive)),
                ],
                selected: {openTime},
                onSelectionChanged: (s) => setState(() {
                  openTime = s.first;
                  error = null;
                }),
              ),
              if (!openTime) ...[
                const SizedBox(height: 14),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text('المدة',
                      style: TextStyle(color: colors.onSurfaceVariant, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in const [(15, 'ربع ساعة'), (30, 'نص ساعة'), (60, 'ساعة'), (90, 'ساعة ونص'), (120, 'ساعتين')])
                      _chip(colors, p.$2, int.tryParse(asciiDigits(minutes.text)) == p.$1, () => pickMinutes(p.$1)),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: minutes,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'أو اكتب المدة بالدقيقة',
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tints(colors, 2).$2,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'وقت مفتوح: العدّاد بيزيد والفاتورة بتتحسب على الوقت اللي اتلعب فعلًا لحد ما تقفل الجلسة.',
                    style: TextStyle(color: tints(colors, 2).$1, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              ...[
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text('السعر',
                      style: TextStyle(color: colors.onSurfaceVariant, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
                const SizedBox(height: 8),
                if (tiers.isNotEmpty || console)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tiers)
                        _chip(colors, "${console && t.$1 == 'عادي' ? 'سنجل' : t.$1} · ${egpNumber(t.$2)}", playLabel == t.$1, () => pickRate(t.$1, t.$2)),
                      if (console && multiRate == null)
                        const ActionChip(label: Text('مالتي · غير مسعّر'), onPressed: null),
                    ],
                  ),
                if (console && multiRate == null) ...[
                  const SizedBox(height: 8),
                  Text(widget.canSetRate
                      ? 'لتفعيل المالتي، حدّد سعره من إدارة الأجهزة ← تعديل الجهاز.'
                      : 'اطلب من المدير يحدّد سعر المالتي للجهاز.',
                      style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
                ],
                if (widget.canSetRate) const SizedBox(height: 16),
                if (widget.canSetRate) TextField(
                  controller: rate,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'سعر الساعة (ج.م)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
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
              FilledButton(
                onPressed: submit,
                child: Text(widget.device['type'] == 'cafe' ? 'فتح الترابيزة' : openTime ? 'ابدأ وقت مفتوح' : 'ابدأ الجلسة'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(ColorScheme colors, String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: on ? colors.primary : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: on ? colors.primary : colors.outlineVariant),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: on ? colors.onPrimary : colors.onSurface,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

class SessionSheet extends StatefulWidget {
  const SessionSheet({
    required this.api,
    required this.sessionId,
    required this.deviceName,
    required this.isOwner,
    this.sync,
    this.initialSession, this.sampledAt, this.initiallyOffline = false, this.cachedMenu = const [],
    super.key,
  });
  final ShopApi api;
  final int sessionId;
  final String deviceName;
  final bool isOwner;
  // Only additions to the drinks bill may be queued. Timing, transfer and checkout require a live server.
  final SyncController? sync;
  final Map<String,dynamic>? initialSession;
  final DateTime? sampledAt;
  final bool initiallyOffline;
  final List<Map<String,dynamic>> cachedMenu;
  @override
  State<SessionSheet> createState() => _SessionSheetState();
}

class _SessionSheetState extends State<SessionSheet> {
  Map<String, dynamic>? session;
  String? error;
  bool busy = false;
  bool changed = false;
  int revision = 0;
  int ticks = 0;
  bool reading = false;
  bool readingOnline = false;
  bool transientIssue = false;
  String? readError;
  String? currentDeviceName;
  DateTime baseAt = DateTime.now();
  Timer? ticker;

  @override
  void initState() {
    super.initState();
    if (widget.initialSession?['id'] == widget.sessionId) {
      session = widget.initialSession;
      baseAt = widget.sampledAt ?? DateTime.now();
      transientIssue = widget.initiallyOffline;
    }
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      // No repeating timer in widget tests.
    } else {
      ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (++ticks % (widget.api.local ? 2 : 5) == 0) unawaited(load());
      });
    }
    load();
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  void adopt(Map<String, dynamic> data) {
    session = data;
    revision++;
    baseAt = DateTime.now();
  }

  Future<void> load() async {
    if (reading || busy) return;
    reading = true;
    final guard = revision;
    try {
      final res = await widget.api.request(
        '/api/sessions/${widget.sessionId}', timeout: widget.api.readTimeout,
      ) as Map<String, dynamic>;
      if (!mounted || guard != revision || busy) return;
      setState(() { adopt(res); readingOnline = true; transientIssue = false; readError = null; });
    } on Object catch (e) {
      if (mounted && guard == revision && !busy) {
        if (e is ApiError && OfflineQueue.retryable(e.status)) widget.sync?.markOffline();
        setState(
          () {
            readingOnline = false;
            transientIssue = e is ApiError && OfflineQueue.retryable(e.status);
            if (!transientIssue) session = null;

            readError = e is ApiError ? e.message : 'مقدرناش نقرأ الجلسة';
          },
        );
      }
    } finally { reading = false; }
  }

  ({int elapsed, int remaining, double timeCharge, double total}) get live => liveSession(session, DateTime.now().difference(baseAt).inSeconds.clamp(0,43200).toInt());
  int get liveSeconds => live.remaining;

  Future<void> act(
    String path, {
    Map<String, dynamic>? body,
    String? method,
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final controller = widget.sync;
      if(path.endsWith('/items') && (!readingOnline || controller?.online.value==false))
        throw const ApiError(409,'الأوفلاين يحتاج وردية مجهزة على راوتر المحل');
      if (path.endsWith('/extend')) {
        body = {...?body, 'requestId': (controller?.queue ?? OfflineQueue()).newRequestId()};
      }
      final res = controller != null
          ? await controller.mutate(widget.api, path,
              body: body ?? <String, dynamic>{}, method: method, label: path.endsWith('/items') ? 'طلب مشروب على ${currentDeviceName ?? widget.deviceName}' : path, queueWhenOffline: path.endsWith('/items') && method != 'DELETE')
          : await widget.api.request(
              path,
              body: body ?? <String, dynamic>{},
              method: method,
            );
      if (!mounted) return;
      if (res is Map && res['queued'] == true) {
        // Offline: the op is persisted and will replay. Mark the sheet changed so the
        // board refreshes on close, and tell the cashier it's saved locally.
        setState(() {
          changed = true;
          readingOnline = false;
          transientIssue = true;
          revision++;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('اتسجّلت محليًا، هتتزامن لما الاتصال بالسيرفر يرجع'),
          ),
        );
      } else if (res is Map<String, dynamic>) {
        setState(() {
          adopt(res);
          readingOnline = true;
          transientIssue = false;
          readError = null;
          changed = true;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش ننفذ الطلب',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> transfer() async {
    if (busy) return;
    List<Map<String, dynamic>> devices;
    try {
      final res = await widget.api.request('/api/devices');
      devices = (res as List).cast<Map<String, dynamic>>();
    } catch (_) {
      if (mounted) setState(() => error = 'مقدرناش نجيب الأجهزة');
      return;
    }
    // the device this session is on now
    final current = devices.firstWhere(
      (d) => ((d['session'] as Map?)?['id'] as num?)?.toInt() == widget.sessionId,
      orElse: () => <String, dynamic>{},
    );
    final targets = devices
        .where((d) =>
            d['id'] != current['id'] &&
            (d['type'] == 'cafe') == (current['type'] == 'cafe') &&
            d['session'] == null &&
            (d['isVirtual'] == true || d['online'] == true))
        .toList();
    if (!mounted) return;
    if (targets.isEmpty) {
      setState(() => error = 'مفيش جهاز تاني متاح');
      return;
    }
    final picked = await showDialog<int>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('انقل الجلسة لجهاز'),
        children: [
          for (final d in targets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, (d['id'] as num).toInt()),
              child: Row(
                children: [
                  Icon(deviceIcon(d['type']?.toString()), size: 20),
                  const SizedBox(width: 10),
                  Text(d['name']?.toString() ?? 'جهاز'),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await act('/api/sessions/${widget.sessionId}/transfer',
        body: {'targetDeviceId': picked});
    if (mounted && error == null) {
      setState(() => currentDeviceName = targets.firstWhere((d) => d['id'] == picked)['name']?.toString());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اتنقلت الجلسة للجهاز الجديد')),
      );
    }
  }

  Future<void> changePlayMode() async {
    if (busy || session == null) return;
    try {
      final rows = await widget.api.request('/api/devices') as List;
      final device = rows.cast<Map>().firstWhere((d) => d['id'] == session?['deviceId']);
      if (!mounted) return;
      final current = session?['playLabel'] ?? 'عادي';
      final options = [
        ('عادي', 'سنجل', device['hourlyRate']),
        ('زوجي', 'زوجي', device['doubleRate']),
        ('مالتي', 'مالتي', device['multiRate']),
      ];
      final picked = await showDialog<(String, num)>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('تغيير نوع اللعب من الآن'),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text('الحساب السابق محفوظ؛ السعر الجديد يبدأ من لحظة التغيير.'),
            ),
            for (final option in options)
              SimpleDialogOption(
                onPressed: option.$3 is num && (option.$3 as num) > 0
                    ? () => Navigator.pop(ctx, (option.$1, option.$3 as num))
                    : null,
                child: Row(
                  children: [
                    Expanded(child: Text(option.$2)),
                    Text(option.$3 is num && (option.$3 as num) > 0
                        ? '${egpLabel(option.$3)}/ساعة' : 'حدد السعر أولًا'),
                    if (current == option.$1) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.check_circle, size: 18, color: Theme.of(ctx).colorScheme.primary),
                    ],
                  ],
                ),
              ),
            if (options.any((o) => o.$3 is! num || (o.$3 as num) <= 0))
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Text('الأسعار غير المحددة تُضاف من إدارة الأجهزة.'),
              ),
          ],
        ),
      );
      if (picked != null && mounted) {
        await act('/api/sessions/${widget.sessionId}/rate',
          body: {'hourlyRate': picked.$2, 'playLabel': picked.$1});
      }
    } catch (e) {
      if (mounted) setState(() => error = e is ApiError ? e.message : 'مقدرناش نجيب أسعار الجهاز');
    }
  }

  Future<void> extend() async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (_) => const ExtendDialog(),
    );
    if (minutes == null || minutes < 1) return;
    await act(
      '/api/sessions/${widget.sessionId}/extend',
      body: {'minutes': minutes},
    );
  }

  Future<void> addDrink() async {
    final item = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => MenuPickerSheet(api: widget.api, cached: widget.cachedMenu,
          offline: !readingOnline && transientIssue),
    );
    if (item == null || !mounted) return;
    await act(
      '/api/sessions/${widget.sessionId}/items',
      body: {'menuItemId': item['id'], 'qty': item['qty'] ?? 1},
    );
  }

  Future<void> showAudit() async {
    try {
      final events = await widget.api.request(
        '/api/sessions/${widget.sessionId}/audit',
      ) as List;
      if (!mounted) return;
      const names = {
        'start': 'بداية',
        'extend': 'تمديد',
        'pause': 'إيقاف مؤقت',
        'resume': 'استكمال',
        'close': 'قفل وفاتورة',
        'lock': 'قفل الدراع',
        'unlock': 'فتح الدراع',
        'elapsed': 'الوقت خلص',
        'device_stop': 'إيقاف من الجهاز',
        'device_pause': 'إيقاف مؤقت من الجهاز',
        'device_resume': 'استكمال من الجهاز',
        'lease_lost': 'انقطاع التحكم',
        'manual_rate': 'تعديل سعر الساعة',
      };
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('سجل حركة الجلسة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (events.isEmpty) const Text('مفيش حركة مسجلة.'),
              for (final e in events)
                ListTile(
                  dense: true,
                  title: Text(names[e['kind']] ?? 'حركة جلسة'),
                  subtitle: Text(
                    '${e['actor']} · ${DateTime.tryParse('${e['at']}')?.toLocal().toString().split('.').first ?? '—'}',
                  ),
                  trailing: e['minutes'] == null
                      ? null
                      : Text('${e['minutes']} د'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted)
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل سجل الجلسة.',
        );
    }
  }

  Future<void> closeSession() async {
    if (busy || session == null) return;
    final snapshot = Map<String, dynamic>.of(session!);
    final method = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('إغلاق الجلسة وإصدار الفاتورة'),
        children: [
          for (final entry in const {
            'cash': 'نقدي',
            'wallet': 'محفظة',
            'prepaid': 'رصيد العميل',
            'prepaid_hours': 'من باقة الوقت',
            'deferred': 'فاتورة آجلة',
            'cash_member': 'نقدي مع حساب عميل',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, entry.key),
              child: Text(entry.value),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('رجوع'),
          ),
        ],
      ),
    );
    if (method == null || !mounted) return;
    int? customerId;
    if (method != 'cash' && method != 'wallet') {
      customerId = await chooseCustomer(context, widget.api);
      if (customerId == null || !mounted) return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final sync = widget.sync;
      if (sync != null) {
        // Do not close a bill while this cashier still has unposted drinks for it.
        var queueState = await sync.queue.forSession(widget.sessionId);
        if (queueState.waiting > 0) {
          await sync.sync(widget.api);
          queueState = await sync.queue.forSession(widget.sessionId);
        }
        if (!mounted) return;
        if (queueState.waiting > 0) {
          throw const ApiError(409,'فيه طلبات مشروبات لسه ماوصلتش للسيرفر. راجع الاتصال وجرب التحصيل تاني.');
        }
        if (queueState.rejected.isNotEmpty) {
          final reviewed = queueState.rejected;
          final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
            scrollable:true, title:const Text('طلبات لم تُضف للفاتورة'),
            content:Text([
              for(final op in reviewed) 'صنف رقم ${op.body?['menuItemId']} × ${op.body?['qty'] ?? 1}',
              'راجع الطلبات مع العميل. بعد التأكيد هترجع للجلسة عشان تضيف الناقص قبل التحصيل.',
            ].join('\n')),
            actions:[
              TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('رجوع')),
              FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('راجعت الطلبات')),
            ],
          ));
          if (ok==true) {
            await sync.queue.acknowledgeFailures(reviewed.map((op)=>op.requestId).toSet());
            await sync.refreshCounts();
          }
          if (mounted) setState(() => busy=false);
          return;
        }
      }
      if (!mounted) return;
      final body = <String,dynamic>{
        if(snapshot['itemsTotal'] is num) 'expectedItemsPiastres': ((snapshot['itemsTotal'] as num)*100).round(),
        if(snapshot['deviceId'] is num) 'expectedDeviceId': snapshot['deviceId'],
        if(snapshot['rate'] is num) 'expectedRatePiastres': ((snapshot['rate'] as num)*100).round(),
        'paymentMethod': method == 'cash_member' ? 'cash' : method,
        if (customerId != null) 'customerId': customerId,
        // Keep the PS4/PS5 running, lock play instead of power off.
        'powerAction':'none',
      };
      Map<String,dynamic> res;
      try {
        res = await widget.api.request('/api/sessions/${widget.sessionId}/close',body:body) as Map<String,dynamic>;
      } on ApiError catch(e) {
        if(e.status!=409 || e.code!='offline_close_confirmation' || !mounted) rethrow;
        final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('الجهاز غير متصل'),
          content:const Text('تأكد بنفسك إن اللعب متوقف. سيتم إصدار الفاتورة دون تأكيد فني لقفل الجهاز.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('رجوع')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('متوقف بالفعل؛ حصّل'))],
        ));
        if(confirmed!=true || !mounted) { if(mounted) setState(()=>busy=false); return; }
        res=await widget.api.request('/api/sessions/${widget.sessionId}/close',body:{...body,'confirmOfflineClose':true}) as Map<String,dynamic>;
      }
      if (!mounted) return;
      await showInvoiceSheet(context, res, api: widget.api);
      if (!mounted) return;
      Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : e is FormatException ? e.message : 'مقدرناش نقفل الجلسة';
        });
        if (e is ApiError && e.code == 'bill_changed') await load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final data = session;
    final cafe = data?['playLabel'] == 'طلبات' && data?['rate'] == 0;
    final state = data?['state']?.toString() ?? 'running';
    final running = state == 'running';
    final paused = state == 'paused';
    final canEdit = data != null && (running || paused);
    final canOrder = data != null && (running || paused || state == 'ended');
    final disabled = busy || data == null || !readingOnline;
    // Known offline sales belong to the dedicated, network-verified drawer.
    const canQueue = false;
    final (errorInk, errorBg) = tints(colors, 3);
    final items = (data?['items'] as List? ?? []).whereType<Map>().toList();
    final tone = paused
        ? 2
        : running
        ? 0
        : 3;
    final dark = colors.brightness == Brightness.dark;
    final planned = (data?['plannedMinutes'] as num?)?.toDouble() ?? 0;
    final openTime = data?['openTime'] == true;
    final progress = planned > 0
        ? (1 - liveSeconds / (planned * 60)).clamp(0.0, 1.0).toDouble()
        : 0.0;

    Widget billRow(String label, Object? value, {bool big = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: big ? 15 : 13,
              fontWeight: big ? FontWeight.bold : FontWeight.normal,
              color: big ? colors.onSurface : colors.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          Text(
            egpLabel(value),
            style: TextStyle(
              fontSize: big ? 20 : 14,
              fontWeight: FontWeight.bold,
              color: big ? colors.primary : colors.onSurface,
            ),
          ),
        ],
      ),
    );

    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          iconChip(
                            colors,
                            Icons.sports_esports_outlined,
                            tone: tone,
                            size: 40,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              currentDeviceName ?? widget.deviceName,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                              ),
                            ),
                          ),
                          pill(
                            colors,
                            paused
                                ? 'موقوف'
                                : running
                                ? 'شغّال'
                                : 'خلص الوقت',
                            tone,
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context, changed),
                            icon: const Icon(Icons.close),
                            tooltip: 'إغلاق',
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (!readingOnline && (readError != null || data != null))
                        Row(children: [
                          Expanded(child: Text(data == null ? readError! :
                            transientIssue ? 'توقيت وحساب تقديري لحد رجوع السيرفر. التحصيل متوقف.' : 'جاري تأكيد الجلسة…')),
                          IconButton(onPressed: reading || busy ? null : load, icon: const Icon(Icons.refresh)),
                        ]),
                      if (widget.sync case final controller?)
                        ValueListenableBuilder<int>(
                          valueListenable: controller.pending,
                          builder: (context, count, _) => count == 0 ? const SizedBox.shrink() :
                            Text('على الجهاز $count طلب قيد المزامنة. راجع الفاتورة بعد تأكيدها.'),
                        ),
                      if (data == null && error == null && readError == null)
                        const LinearProgressIndicator(),
                      if (data != null) ...[
                        Text(
                          cafe ? 'طلبات فقط • بدون سعر للساعة' : '${(data['playLabel'] ?? 'عادي') == 'عادي' ? 'سنجل' : data['playLabel']} · ${egpLabel(data['rate'])}/ساعة',
                          style: TextStyle(color: colors.onSurfaceVariant, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        LayoutBuilder(builder: (context, constraints) {
                          final columns = constraints.maxWidth >= 500 ? 3 : 2;
                          final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
                          Widget action(String label, IconData icon, VoidCallback? tap, {bool primary = false}) =>
                            SizedBox(
                              width: width,
                              child: primary
                                ? FilledButton.tonalIcon(
                                    onPressed: tap, icon: Icon(icon, size: 18),
                                    label: Text(label, textAlign: TextAlign.center),
                                    style: FilledButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9)),
                                  )
                                : OutlinedButton.icon(
                                    onPressed: tap, icon: Icon(icon, size: 18),
                                    label: Text(label, textAlign: TextAlign.center),
                                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9)),
                                  ),
                            );
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (canEdit && !cafe)
                                action('تغيير السنجل / المالتي', Icons.group, disabled ? null : changePlayMode, primary: true),
                              if (canOrder)
                                action(cafe ? 'أضف طلب' : 'أضف مشروب', Icons.local_cafe_outlined, (disabled && !canQueue) || busy ? null : addDrink, primary: true),
                              if (canEdit)
                                action(cafe ? 'نقل لترابيزة' : 'نقل لجهاز تاني', Icons.swap_horiz, disabled ? null : transfer),
                              if (canEdit && !openTime)
                                action('تمديد مخصص', Icons.more_time, disabled ? null : extend),
                              if (canEdit && widget.isOwner)
                                action(paused ? 'استكمال' : 'إيقاف مؤقت',
                                  paused ? Icons.play_arrow : Icons.pause, disabled ? null : () => act(
                                    '/api/sessions/${widget.sessionId}/${paused ? 'resume' : 'pause'}')),
                              if (canEdit)
                                action('QR منيو الجلسة', Icons.qr_code_2,
                                  disabled ? null : () => showCafeCode(context, widget.api, widget.sessionId)),
                              if (widget.isOwner)
                                action('سجل الحركة', Icons.history, disabled ? null : showAudit),
                            ],
                          );
                        }),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(color: errorBg, borderRadius: BorderRadius.circular(10)),
                          child: Text(error!, style: TextStyle(color: errorInk, fontSize: 13, fontWeight: FontWeight.bold)),
                        ),
                      ],
                      const SizedBox(height: 18),
                      if (cafe) const DeviceArtwork(type:'cafe',height:90) else
                      // Hero: a compact clock leaves more room for the operations above it.
                      Center(
                        child: RingClock(
                          seconds: openTime
                              ? live.elapsed
                              : liveSeconds,
                          fraction: openTime ? 1 : (planned > 0 ? (1 - progress) : 0),
                          tone: tone,
                          diameter: MediaQuery.sizeOf(context).height < 740 ? 132 : 164,
                          label: paused
                              ? 'موقوفة مؤقتًا'
                              : running
                              ? (openTime ? 'الوقت المستهلك' : 'الوقت المتبقي')
                              : 'خلص الوقت',
                          sub: openTime
                              ? 'وقت مفتوح'
                              : planned > 0
                              ? 'من ${planned.toInt()} دقيقة'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 18),
                      // Quick add-time only for timed sessions.
                      if (!openTime && canEdit) Row(
                        children: [
                          for (final m in [15, 30, 60]) ...[
                            if (m != 15) const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: disabled
                                    ? null
                                    : () => act(
                                        '/api/sessions/${widget.sessionId}/extend',
                                        body: {'minutes': m},
                                      ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                                child: Text(
                                  '+$m د',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                      // Bill breakdown card.
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).cardTheme.color,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: dark
                                ? const Color(0xff26304b)
                                : const Color(0xffdbe4f0),
                          ),
                        ),
                        child: Column(
                          children: [
                            if (!cafe) billRow('وقت اللعب', live.timeCharge),
                            billRow(cafe ? 'الطلبات' : 'المشروبات', data?['itemsTotal']),
                            Divider(
                              height: 16,
                              color: dark
                                  ? const Color(0xff26304b)
                                  : const Color(0xffe4e9f2),
                            ),
                            billRow('الإجمالي', live.total, big: true),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'المشروبات',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                      const SizedBox(height: 8),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            'مفيش مشروبات على الجلسة لسه',
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      for (final item in items)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsetsDirectional.only(start: 14),
                          decoration: BoxDecoration(
                            color: dark
                                ? const Color(0xff101728)
                                : const Color(0xfff4f7fc),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.primary.withValues(alpha: .15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${item['qty']}×',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${item['name']}',
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                              Text(
                                egpLabel(item['total']),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              IconButton(
                                onPressed: disabled || !canOrder
                                    ? null
                                    : () => act(
                                        '/api/sessions/${widget.sessionId}/items/${item['id']}',
                                        method: 'DELETE',
                                      ),
                                icon: const Icon(Icons.delete_outline, size: 18),
                                tooltip: 'شيل من الجلسة',
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                child: SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: disabled || !canOrder ? null : closeSession,
                    icon: const Icon(Icons.point_of_sale, size: 22),
                    label: Text(
                      'إغلاق وتحصيل · ${egpLabel(live.total)}',
                      softWrap: true,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MenuPickerSheet extends StatefulWidget {
  const MenuPickerSheet({required this.api, this.cached = const [], this.offline = false, super.key});
  final List<Map<String,dynamic>> cached;
  final bool offline;
  final ShopApi api;
  @override
  State<MenuPickerSheet> createState() => _MenuPickerSheetState();
}

class _MenuPickerSheetState extends State<MenuPickerSheet> {
  List<Map<String, dynamic>>? items;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      if (!widget.offline || widget.cached.isEmpty) {
        final res = (await widget.api.request('/api/menu',timeout: widget.api.readTimeout) as List)
            .cast<Map<String, dynamic>>();
        if (mounted) setState(() => items = res);
        return;
      }
    } on Object catch (e) {
      if (!mounted) return;
      if (e is! ApiError || !OfflineQueue.retryable(e.status) || widget.cached.isEmpty) {
        setState(() => error = e is ApiError ? e.message : 'مقدرناش نحمّل المشروبات');
        return;
      }
    }
    if (mounted) setState(() {
      items = widget.cached;
      error = 'منيو محفوظ. السعر والمخزون يتأكدوا عند المزامنة.';
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              iconChip(
                Theme.of(context).colorScheme,
                Icons.local_cafe_outlined,
                size: 34,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'أضف مشروب على الجلسة',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
          if (error != null) Text(error!),
          if (items == null && error == null)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (items != null && !items!.any((i) => i['active'] != false))
            const Padding(padding: EdgeInsets.all(12), child: Text('لا توجد أصناف مفعّلة في الكافيه. أضف الأصناف من إدارة المخزون.')),
          if (items != null && items!.any((i) => i['active'] != false)) Flexible(child: ListView(shrinkWrap: true, children: [
          for (final item in items!.where((i) => i['active'] != false))
            ListTile(
              enabled: ((item['stock'] as num?)?.toInt() ?? 0) > 0,
              leading: itemThumb(
                Theme.of(context).colorScheme,
                item['image'],
                item['emoji'],
              ),
              title: Text(item['name']?.toString() ?? ''),
              subtitle: Text(((item['stock'] as num?)?.toInt() ?? 0) > 0 ? 'متاح: ${item['stock']}' : 'المخزون نفد؛ راجع المسؤول'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(egpLabel(item['price']), style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(tooltip: 'كمية', icon: const Icon(Icons.playlist_add),
                  onPressed: ((item['stock'] as num?)?.toInt() ?? 0) < 1 ? null : () async {
                    final max = ((item['stock'] as num).toInt()).clamp(1, 50).toInt();
                    final qty = await showDialog<int>(context: context, builder: (_) => SimpleDialog(
                      title: const Text('اختر الكمية'),
                      children: [for (var n=1; n<=max; n++) SimpleDialogOption(
                        onPressed: () => Navigator.pop(context, n), child: Text('$n'))],
                    ));
                    if (qty != null && context.mounted) Navigator.pop(context, {...item, 'qty': qty});
                  }),
              ]),
              onTap: () => Navigator.pop(context, item),
            ),
          ])),
        ],
      ),
    ),
  );
}

Future<void> showInvoiceSheet(
  BuildContext context,
  Map<String, dynamic> invoice, {
  ShopApi? api,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    scrollable: true,
    title: Text('فاتورة ${invoice['number'] ?? ''}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in (invoice['lines'] as List? ?? []).whereType<Map>())
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${line['description']}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                Text(
                  egpLabel(line['total']),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        const Divider(),
        Row(
          children: [
            const Text(
              'الإجمالي',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            Text(
              egpLabel(invoice['total']),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ],
    ),
    actions: [
      if (api != null && invoice['id'] != null)
        OutlinedButton(
          onPressed: () => printWifiReceipt(context, api, invoice),
          child: const Text('اطبع مع كود الواي فاي'),
        ),
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('تمام'),
      ),
    ],
  ),
);

String egpNumber(Object? value) {
  final number = value as num?;
  if (number == null) return '';
  return number % 1 == 0
      ? number.toInt().toString()
      : number.toStringAsFixed(2);
}
