// Platform owner (seller) console: shops, subscriptions and activation codes.
part of '../../main.dart';

class PlatformAdminScreen extends StatefulWidget {
  const PlatformAdminScreen({
    required this.api,
    required this.onLogout,
    required this.toggleTheme,
    super.key,
  });
  final ShopApi api;
  final VoidCallback onLogout;
  final void Function(bool dark) toggleTheme;

  @override
  State<PlatformAdminScreen> createState() => _PlatformAdminScreenState();
}

class _PlatformAdminScreenState extends State<PlatformAdminScreen> {
  Map<String, dynamic>? summary;
  List<Map<String, dynamic>> shops = [];
  List<Map<String, dynamic>> plans = [];
  List<Map<String, dynamic>> codes = [];
  Map<String, dynamic> codeCounts = {};
  int tab = 0; // 0 shops, 1 codes
  String codeFilter = 'all';
  bool loading = true;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final results = await Future.wait([
        widget.api.request('/api/platform/summary'),
        widget.api.request('/api/platform/shops'),
        widget.api.request('/api/platform/plans'),
      ]);
      if (!mounted) return;
      setState(() {
        summary = results[0] as Map<String, dynamic>;
        shops = (results[1] as List).cast<Map<String, dynamic>>();
        plans = (results[2] as List).cast<Map<String, dynamic>>();
      });
      await loadCodes();
    } on Object catch (e) {
      if (mounted) {
        setState(() => error = e is ApiError ? e.message : 'مقدرناش نحمّل البيانات');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadCodes() async {
    try {
      final res =
          await widget.api.request('/api/platform/codes?state=$codeFilter')
              as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        codes = (res['items'] as List? ?? []).cast<Map<String, dynamic>>();
        codeCounts = (res['counts'] as Map?)?.cast<String, dynamic>() ?? {};
      });
    } on Object catch (_) {}
  }

  void snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // Publishes a new app version: every client checks /api/app/version on startup
  // and prompts the cashier to download it.
  Future<void> publishUpdate() async {
    var platform = 'android';
    final ver = TextEditingController();
    final build = TextEditingController();
    final url = TextEditingController();
    final notes = TextEditingController();
    final minBuild = TextEditingController();
    // Prefill with whatever is already published.
    try {
      final cur = await widget.api.request('/api/platform/app-releases')
          as Map<String, dynamic>;
      final a = (cur['android'] as Map?) ?? {};
      ver.text = a['version']?.toString() ?? '';
      build.text = (a['build'] as num?)?.toInt().toString() ?? '';
      url.text = a['url']?.toString() ?? '';
      notes.text = a['notes']?.toString() ?? '';
      final mb = (a['minBuild'] as num?)?.toInt() ?? 0;
      minBuild.text = mb > 0 ? mb.toString() : '';
    } catch (_) {}
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('نشر تحديث للبرنامج'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'android', label: Text('أندرويد')),
                    ButtonSegment(value: 'windows', label: Text('ويندوز')),
                  ],
                  selected: {platform},
                  onSelectionChanged: (s) => setD(() => platform = s.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ver,
                  decoration: const InputDecoration(
                    labelText: 'رقم النسخة', hintText: '1.7.0'),
                ),
                TextField(
                  controller: build,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'رقم البناء (build)', hintText: '17'),
                ),
                TextField(
                  controller: url,
                  decoration: const InputDecoration(
                    labelText: 'رابط التحميل', hintText: 'https://...'),
                ),
                TextField(
                  controller: notes,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'إيه الجديد (اختياري)'),
                ),
                TextField(
                  controller: minBuild,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'أقل build مسموح (اختياري — إجباري لو أكبر)',
                    hintText: '0'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('نشر')),
          ],
        ),
      ),
    );
    // Read values before disposing the controllers.
    final vVer = ver.text.trim();
    final vBuild = int.tryParse(build.text.trim());
    final vUrl = url.text.trim();
    final vNotes = notes.text.trim();
    final vMin = int.tryParse(minBuild.text.trim()) ?? 0;
    ver.dispose();
    build.dispose();
    url.dispose();
    notes.dispose();
    minBuild.dispose();
    if (save != true || !mounted) return;
    setState(() => busy = true);
    try {
      final res = await widget.api.request('/api/platform/app-releases', body: {
        'platform': platform,
        'version': vVer,
        'build': vBuild,
        'url': vUrl,
        'notes': vNotes,
        'minBuild': vMin,
      }) as Map<String, dynamic>;
      snack('اتنشر تحديث ${res['platform']} نسخة ${res['version']}');
    } on Object catch (e) {
      snack(e is ApiError ? e.message : 'مقدرناش ننشر التحديث');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setShopStatus(Map<String, dynamic> shop, String status) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.api.request(
        '/api/platform/shops/${shop['id']}/status',
        body: {'status': status},
      );
      snack(status == 'suspended' ? 'المحل اتعلّق' : 'المحل اشتغل');
      await load();
    } on Object catch (e) {
      snack(e is ApiError ? e.message : 'مقدرناش نغيّر الحالة');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> recordCodePayment(Map<String, dynamic> c) async {
    if (busy) return;
    final confirmed = await showDialog<bool>(context: context,builder:(ctx)=>AlertDialog(
      title: const Text('تأكيد التحصيل'),
      content: Text('هل تم استلام ${egpLabel(c['price'])} فعليًا؟'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تم التحصيل'))],
    ));
    if(confirmed!=true || !mounted) return;
    setState(()=>busy=true);
    try {
      await widget.api.request('/api/platform/codes/${c['id']}/payment',body:{});
      await loadCodes(); await _refreshSummary(); snack('تم تسجيل المبلغ');
    } catch(e) { snack(e is ApiError ? e.message : 'تعذر التحصيل'); }
    finally { if(mounted) setState(()=>busy=false); }
  }

  Future<void> revokeCode(Map<String, dynamic> c) async {
    if (busy) return;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title: const Text('إلغاء الكود'),
      content: Text(c['paid']==true ? 'لا تؤكد إلا بعد رد المبلغ للعميل فعليًا.' : 'هل تريد إلغاء الكود؟'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(c['paid']==true?'تم رد المبلغ وإلغاء الكود':'إلغاء الكود'))],
    ));
    if(confirmed!=true || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.api.request('/api/platform/codes/${c['id']}/revoke', body: {'refunded': c['paid']==true});
      snack('الكود اتلغى');
      await loadCodes();
      await _refreshSummary();
    } on Object catch (e) {
      snack(e is ApiError ? e.message : 'مقدرناش نلغي الكود');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _refreshSummary() async {
    try {
      final s = await widget.api.request('/api/platform/summary');
      if (mounted && s is Map<String, dynamic>) setState(() => summary = s);
    } on Object catch (_) {}
  }

  Future<void> openGenerate([Map<String, dynamic>? forShop]) async {
    if (shops.isEmpty) {
      snack('ضيف محل الأول');
      return;
    }
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => GenerateCodeSheet(
        api: widget.api,
        shops: shops,
        plans: plans,
        initialShopId: forShop?['id'] as int?,
      ),
    );
    if (created == true) {
      setState(() {
        tab = 1;
        codeFilter = 'all';
      });
      await loadCodes();
      await _refreshSummary();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(colors),
            Expanded(
              child: loading && summary == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                        children: [
                          if (error != null) _errorBox(colors, error!),
                          _summaryTiles(colors),
                          const SizedBox(height: 16),
                          _tabBar(colors),
                          const SizedBox(height: 14),
                          if (tab == 0) ..._shopsList(colors) else ..._codesList(colors),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: tab == 1
          ? FloatingActionButton.extended(
              onPressed: busy ? null : () => openGenerate(),
              icon: const Icon(Icons.add),
              label: const Text('توليد كود'),
            )
          : null,
    );
  }

  Widget _header(ColorScheme colors) {
    final dark = colors.brightness == Brightness.dark;
    final navy = dark ? const Color(0xff0c1322) : const Color(0xff141d33);
    return Container(
      color: navy,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xff9d5cff), Color(0xff4f7cff)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(Icons.shield_moon_outlined, color: Colors.white, size: 23),
          ),
          const SizedBox(width: 11),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'سيبر تايم · لوحة المالك',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
              ),
              Text(
                'إدارة المحلات والاشتراكات والتفعيلات',
                style: TextStyle(color: Color(0xffb8c9df), fontSize: 11),
              ),
            ],
          ),
          const Spacer(),
          IconButton(
            onPressed: busy ? null : publishUpdate,
            tooltip: 'نشر تحديث للبرنامج',
            icon: const Icon(Icons.system_update, color: Colors.white),
          ),
          IconButton(
            onPressed: () => widget.toggleTheme(
              Theme.of(context).brightness == Brightness.dark,
            ),
            tooltip: 'تبديل المظهر',
            icon: const Icon(Icons.contrast, color: Colors.white),
          ),
          IconButton(
            onPressed: widget.onLogout,
            tooltip: 'خروج',
            icon: const Icon(Icons.logout, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _summaryTiles(ColorScheme colors) {
    final s = summary ?? {};
    final tiles = [
      ('المحلات', '${s['shops'] ?? '—'}', Icons.storefront_outlined, 0),
      ('شغّالة', '${s['active'] ?? '—'}', Icons.check_circle_outline, 5),
      ('قرب تنتهي', '${s['expiringSoon'] ?? '—'}', Icons.timelapse_outlined, 2),
      ('منتهية', '${s['expired'] ?? '—'}', Icons.error_outline, 3),
      ('إيراد الشهر', '${egpLabel(s['subscriptionMonth'])}', Icons.payments_outlined, 1),
      ('أكواد متاحة', '${s['codesUnused'] ?? '—'}', Icons.vpn_key_outlined, 0),
    ];
    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = (c.maxWidth / 220).floor().clamp(1, 6);
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (label, value, icon, tone) in tiles)
              SizedBox(
                width: (c.maxWidth - (cols - 1) * 12) / cols,
                child: _statTile(colors, label, value, icon, tone),
              ),
          ],
        );
      },
    );
  }

  Widget _statTile(ColorScheme colors, String label, String value, IconData icon, int tone) {
    final dark = colors.brightness == Brightness.dark;
    final (ink, bg) = tints(colors, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ink.withValues(alpha: dark ? .32 : .22)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: ink, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ink),
                ),
                Text(label, style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabBar(ColorScheme colors) {
    Widget t(int i, String label, IconData icon) {
      final on = tab == i;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => tab = i),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: on ? colors.primary.withValues(alpha: .15) : null,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: on ? colors.primary : colors.outlineVariant.withValues(alpha: .4),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: on ? colors.primary : colors.onSurfaceVariant),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: on ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        t(0, 'المحلات', Icons.storefront_outlined),
        const SizedBox(width: 10),
        t(1, 'أكواد التفعيل', Icons.vpn_key_outlined),
      ],
    );
  }

  // ---- Shops ----
  List<Widget> _shopsList(ColorScheme colors) {
    if (shops.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Text('مفيش محلات لسه', style: TextStyle(color: colors.onSurfaceVariant)),
          ),
        ),
      ];
    }
    return [for (final shop in shops) _shopCard(colors, shop)];
  }

  Widget _shopCard(ColorScheme colors, Map<String, dynamic> shop) {
    final status = shop['status'] as String? ?? 'active';
    final days = (shop['daysLeft'] as num?)?.toInt();
    final expired = status == 'active' && days != null && days <= 0;
    final suspended = status == 'suspended';
    final archived = status == 'archived';
    final tone = suspended || archived || expired
        ? 3
        : (days != null && days <= 14)
        ? 2
        : 5;
    final (ink, _) = tints(colors, tone);
    final statusLabel = archived
        ? 'مؤرشف'
        : suspended
        ? 'معلّق'
        : expired
        ? 'منتهي'
        : (days == null ? 'مفتوح' : 'فاضل $days يوم');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant.withValues(alpha: .4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                iconChip(colors, Icons.storefront_outlined, tone: tone, size: 40),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shop['name']?.toString() ?? '—',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${shop['ownerName'] ?? shop['owner'] ?? '—'}'
                        '${shop['phone'] != null ? ' · ${shop['phone']}' : ''}',
                        style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if ((shop['address']?.toString().trim() ?? '').isNotEmpty)
                        Row(
                          children: [
                            Icon(Icons.location_on_outlined,
                                size: 11, color: colors.onSurfaceVariant),
                            const SizedBox(width: 3),
                            Expanded(
                              child: Text(
                                '${shop['address']}',
                                style: TextStyle(
                                    fontSize: 11, color: colors.onSurfaceVariant),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 11),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _chipInfo(colors, 'الخطة', _planName(shop['plan'])),
                _chipInfo(colors, 'الأجهزة', '${shop['deviceCount'] ?? shop['devices'] ?? 0}/${shop['deviceLimit'] ?? '—'}'),
                if (shop['expiresAt'] != null)
                  _chipInfo(
                    colors,
                    'بينتهي',
                    (shop['expiresAt'] as String).length >= 10
                        ? (shop['expiresAt'] as String).substring(0, 10)
                        : '${shop['expiresAt']}',
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: busy ? null : () => openGenerate(shop),
                    icon: const Icon(Icons.vpn_key_outlined, size: 18),
                    label: const Text('توليد كود تجديد'),
                  ),
                ),
                const SizedBox(width: 8),
                if (!archived)
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => setShopStatus(shop, suspended ? 'active' : 'suspended'),
                    child: Text(suspended ? 'تفعيل' : 'تعليق'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _chipInfo(ColorScheme colors, String label, String value) {
    final dark = colors.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff101728) : const Color(0xfff2f5fb),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  // ---- Codes ----
  List<Widget> _codesList(ColorScheme colors) {
    final filters = [
      ('all', 'الكل', codeCounts['all']),
      ('unused', 'متاحة', codeCounts['unused']),
      ('used', 'مستخدمة', codeCounts['used']),
      ('revoked', 'ملغية', codeCounts['revoked']),
    ];
    return [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (value, label, count) in filters)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  label: Text(count == null ? label : '$label ($count)'),
                  selected: codeFilter == value,
                  onSelected: (_) {
                    setState(() => codeFilter = value);
                    loadCodes();
                  },
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (codes.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Text('مفيش أكواد هنا', style: TextStyle(color: colors.onSurfaceVariant)),
          ),
        )
      else
        for (final c in codes) _codeCard(colors, c),
      const SizedBox(height: 70),
    ];
  }

  Widget _codeCard(ColorScheme colors, Map<String, dynamic> c) {
    final state = c['state'] as String? ?? 'unused';
    final tone = switch (state) {
      'unused' => 5,
      'used' => 0,
      'revoked' => 3,
      _ => 4,
    };
    final (ink, _) = tints(colors, tone);
    final stateLabel = switch (state) {
      'unused' => 'متاح',
      'used' => 'مستخدم',
      'revoked' => 'ملغي',
      'expired' => 'منتهي',
      _ => state,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant.withValues(alpha: .4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    c['code']?.toString() ?? '',
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'نسخ',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: c['code']?.toString() ?? ''));
                    snack('الكود اتنسخ');
                  },
                  icon: const Icon(Icons.copy, size: 18),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    stateLabel,
                    style: TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 11),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _chipInfo(colors, 'المحل', '${c['shop'] ?? '—'}'),
                _chipInfo(colors, 'الخطة', '${_planName(c['tier'])} · ${c['plan'] == 'yearly' ? 'سنوي' : 'شهري'}'),
                _chipInfo(colors, 'المدة', '${c['days'] ?? '—'} يوم'),
                _chipInfo(colors, 'السعر', egpLabel(c['price'])),
                _chipInfo(colors,'التحصيل',c['paid']==true?'مدفوع':(c['price'] as num? ?? 0)>0?'غير محصل':'مجاني'),
              ],
            ),
            if (state!='revoked' && c['paid']!=true && (c['price'] as num? ?? 0)>0)
              TextButton.icon(onPressed:busy?null:()=>recordCodePayment(c),icon:const Icon(Icons.payments_outlined),label:const Text('تسجيل التحصيل')),
            if (state == 'unused') ...[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: busy ? null : () => revokeCode(c),
                  icon: const Icon(Icons.block, size: 18),
                  label: const Text('إلغاء الكود'),
                  style: TextButton.styleFrom(foregroundColor: tints(colors, 3).$1),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorBox(ColorScheme colors, String msg) {
    final (ink, bg) = tints(colors, 3);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(msg, style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
    );
  }

  static String _planName(Object? tier) => switch (tier) {
    'trial' => 'تجربة',
    'basic' => 'أساسي',
    'pro' => 'برو',
    _ => tier?.toString() ?? '—',
  };
}

/// Bottom sheet to generate one activation code for a shop.
class GenerateCodeSheet extends StatefulWidget {
  const GenerateCodeSheet({
    required this.api,
    required this.shops,
    required this.plans,
    this.initialShopId,
    super.key,
  });
  final ShopApi api;
  final List<Map<String, dynamic>> shops;
  final List<Map<String, dynamic>> plans;
  final int? initialShopId;

  @override
  State<GenerateCodeSheet> createState() => _GenerateCodeSheetState();
}

class _GenerateCodeSheetState extends State<GenerateCodeSheet> {
  late int shopId;
  String tier = 'basic';
  String billing = 'monthly';
  final price = TextEditingController();
  final note = TextEditingController();
  bool busy = false;
  String? error;
  String? generated;
  bool paid = false;

  @override
  void initState() {
    super.initState();
    shopId = widget.initialShopId ??
        (widget.shops.isNotEmpty ? widget.shops.first['id'] as int : 0);
    syncPrice();
  }

  @override
  void dispose() {
    price.dispose();
    note.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get plan =>
      widget.plans.firstWhere((p) => p['id'] == tier, orElse: () => {});

  void syncPrice() {
    final p = plan ?? const <String, dynamic>{};
    final value = billing == 'yearly' ? p['yearly'] : p['monthly'];
    price.text = value is num ? value.toStringAsFixed(2) : '';
  }

  Future<void> generate() async {
    if (busy) return;
    final amount = parseMoneyInput(price.text);
    if (amount == null || (paid && amount == 0)) {
      setState(() => error = 'راجع سعر الاشتراك. الكود المجاني لا يُسجل كمدفوع.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.api.request(
        '/api/platform/codes',
        body: {
          'shopId': shopId,
          'tier': tier,
          'plan': billing,
          'paid': paid,
          'price': amount,
          if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
        },
      ) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => generated = res['code']?.toString());
    } on Object catch (e) {
      if (mounted) {
        setState(() => error = e is ApiError ? e.message : 'مقدرناش نولّد الكود');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: generated != null
              ? _result(colors)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        iconChip(colors, Icons.vpn_key_outlined, size: 38),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'توليد كود تفعيل',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context, false),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text('المحل', style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int>(
                      initialValue: shopId,
                      decoration: const InputDecoration(border: OutlineInputBorder()),
                      items: [
                        for (final s in widget.shops)
                          DropdownMenuItem(
                            value: s['id'] as int,
                            child: Text(s['name']?.toString() ?? '—'),
                          ),
                      ],
                      onChanged: (v) => setState(() => shopId = v ?? shopId),
                    ),
                    const SizedBox(height: 14),
                    Text('الخطة', style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'basic', label: Text('أساسي')),
                        ButtonSegment(value: 'pro', label: Text('برو')),
                      ],
                      selected: {tier},
                      onSelectionChanged: (v) => setState(() {
                        tier = v.first;
                        syncPrice();
                      }),
                    ),
                    const SizedBox(height: 12),
                    Text('المدة', style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'monthly', label: Text('شهري')),
                        ButtonSegment(value: 'yearly', label: Text('سنوي')),
                      ],
                      selected: {billing},
                      onSelectionChanged: (v) => setState(() {
                        billing = v.first;
                        syncPrice();
                      }),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: price,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'السعر (ج.م)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    CheckboxListTile(value:paid,onChanged:busy?null:(v)=>setState(()=>paid=v==true),
                      title:const Text('تم تحصيل المبلغ فعليًا'),contentPadding:EdgeInsets.zero),
                    const SizedBox(height: 12),
                    TextField(
                      controller: note,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظة (اختياري)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(error!, style: TextStyle(color: tints(colors, 3).$1, fontWeight: FontWeight.bold)),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: busy ? null : generate,
                        icon: const Icon(Icons.vpn_key),
                        label: Text(busy ? 'لحظة…' : 'ولّد الكود'),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _result(ColorScheme colors) {
    final (ink, bg) = tints(colors, 5);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        Icon(Icons.check_circle, color: ink, size: 54),
        const SizedBox(height: 10),
        const Center(
          child: Text(
            'الكود اتولّد',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(height: 4),
        Center(
          child: Text(
            'ابعته للعميل يفعّله من صفحة الاشتراك عنده',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ink.withValues(alpha: .4)),
          ),
          child: Center(
            child: SelectableText(
              generated!,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 22,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: generated!));
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(const SnackBar(content: Text('الكود اتنسخ')));
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('نسخ'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('تمام'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
