// Shop settings and subscription.
part of '../../main.dart';

class ShopSettingsScreen extends StatefulWidget {
  const ShopSettingsScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<ShopSettingsScreen> createState() => _ShopSettingsScreenState();
}

class _ShopSettingsScreenState extends State<ShopSettingsScreen> {
  Map<String, dynamic>? settings;
  late final TextEditingController shopName;
  late final TextEditingController defaultMinutes;
  String powerAction = 'rest_mode';
  bool autoLock = true;
  bool closeGame = true;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    shopName = TextEditingController();
    defaultMinutes = TextEditingController();
    load();
  }

  @override
  void dispose() {
    shopName.dispose();
    defaultMinutes.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final res =
          await widget.api.request('/api/settings') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        settings = res;
        shopName.text = res['shopName']?.toString() ?? '';
        defaultMinutes.text = '${res['defaultMinutes'] ?? 60}';
        powerAction = res['powerAction']?.toString() ?? 'rest_mode';
        autoLock = res['autoLock'] == true;
        closeGame = res['closeGame'] == true;
        error = null;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الإعدادات',
        );
      }
    }
  }

  Future<void> save() async {
    if (busy) return;
    final name = shopName.text.trim();
    final minutes = int.tryParse(asciiDigits(defaultMinutes.text).trim());
    String? problem;
    if (name.isEmpty) problem = 'اكتب اسم المحل';
    if (problem == null && (minutes == null || minutes < 1 || minutes > 600)) {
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
      await widget.api.request(
        '/api/settings',
        body: {
          'shopName': name,
          'defaultMinutes': minutes,
          'powerAction': powerAction,
          'autoLock': autoLock,
          'closeGame': closeGame,
        },
        method: 'PUT',
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('اتحفظت الإعدادات')));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحفظ الإعدادات',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (errorInk, errorBg) = tints(Theme.of(context).colorScheme, 3);
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات المحل')),
      body: SafeArea(
        child: settings == null && error == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: shopName,
                    decoration: const InputDecoration(
                      labelText: 'اسم المحل',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: defaultMinutes,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'المدة الافتراضية للجلسة (دقيقة)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: powerAction,
                    decoration: const InputDecoration(
                      labelText: 'بعد إغلاق الجلسة',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'rest_mode',
                        child: Text('وضع السكون (Rest Mode)'),
                      ),
                      DropdownMenuItem(
                        value: 'turn_off',
                        child: Text('إطفاء الجهاز'),
                      ),
                      DropdownMenuItem(
                        value: 'none',
                        child: Text('سيب الجهاز زي ما هو'),
                      ),
                    ],
                    onChanged: (value) =>
                        setState(() => powerAction = value ?? 'rest_mode'),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    value: autoLock,
                    onChanged: (value) => setState(() => autoLock = value),
                    title: const Text('قفل الدراع بعد الإغلاق'),
                  ),
                  SwitchListTile(
                    value: closeGame,
                    onChanged: (value) => setState(() => closeGame = value),
                    title: const Text('إغلاق اللعبة عند إغلاق الجلسة'),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'سعر الساعة بيتظبط لكل جهاز من إدارة الأجهزة، وأسعار المشروبات من شاشة المشروبات.',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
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
                    onPressed: busy ? null : save,
                    child: Text(busy ? 'بنحفظ…' : 'حفظ الإعدادات'),
                  ),
                ],
              ),
      ),
    );
  }
}

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({required this.api, this.onChanged, super.key});
  final ShopApi api;
  final Future<void> Function()? onChanged;
  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  Map<String, dynamic>? shop;
  Map<String, dynamic>?
  license; // signed license on this shop computer (installed servers)
  final code = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final res =
          await widget.api.request('/api/auth/me') as Map<String, dynamic>;
      if (mounted) setState(() => shop = res['shop'] as Map<String, dynamic>?);
      try {
        final lic = await widget.api.request('/api/license/status');
        if (mounted && lic is Map<String, dynamic>)
          setState(() => license = lic);
      } on Object catch (_) {}
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نقرأ الاشتراك',
        );
      }
    }
  }

  Future<void> startTrial() => redeem(trial: true);

  Future<void> redeem({bool trial = false}) async {
    if (busy) return;
    final value = trial ? 'TRIAL' : code.text.trim();
    if (!trial && value.length < 8) {
      setState(() => error = 'الكود مش صحيح');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.api.request(
        trial ? '/api/license/local/activate' : '/api/license/redeem',
        body: {'code': value},
      ) as Map<String, dynamic>;
      if (!mounted) return;
      code.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            trial
                ? 'التجربة المجانية اتفعّلت · ${res['daysLeft'] ?? 14} يوم'
                : 'تم التجديد · ${res['plan'] ?? ''} · ${res['days'] ?? ''} يوم',
          ),
        ),
      );
      await load();
      await widget.onChanged?.call();
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نستخدم الكود',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static String planName(Object? plan) => switch (plan) {
    'trial' => 'تجربة مجانية',
    'basic' => 'أساسي',
    'pro' => 'برو',
    null => '—',
    _ => plan.toString(),
  };

  /// This computer's license: state, offline window, fingerprint (support needs it to move a license).
  Widget licenseCard(ColorScheme colors) {
    final lic = license!;
    final ok = lic['canStartSessions'] == true;
    final status = lic['status'] as String? ?? '';
    final (ink, bg) = tints(colors, ok ? 0 : 3);
    return Card(
      margin: EdgeInsets.zero,
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  ok ? Icons.verified_outlined : Icons.lock_clock_outlined,
                  color: ink,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    (lic['message'] as String?)?.isNotEmpty == true
                        ? lic['message'] as String
                        : 'مفعّل',
                    style: TextStyle(color: ink, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (lic['offlineUntil'] != null) ...[
              const SizedBox(height: 6),
              Text(
                'يشتغل من غير نت لحد: ${(lic['offlineUntil'] as String).substring(0, 10)}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                const Text('بصمة الكمبيوتر: ', style: TextStyle(fontSize: 12)),
                SelectableText(
                  '${lic['machineId'] ?? '—'}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: .5,
                  ),
                ),
              ],
            ),
            if (status == 'unlicensed') ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: busy ? null : startTrial,
                icon: const Icon(Icons.rocket_launch_outlined),
                label: const Text('ابدأ التجربة المجانية (14 يوم)'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lic = license?['required'] == true ? license : null;
    final data = lic == null
        ? shop
        : <String, dynamic>{
            'name': lic['shopName'] ?? shop?['name'],
            'plan': lic['plan'] ?? '—',
            'expiresAt': lic['expiresAt'],
            'daysLeft': lic['daysLeft'],
            'expired': lic['canStartSessions'] != true,
          };
    final expired = data?['expired'] == true;
    final days = (data?['daysLeft'] as num?)?.toInt();
    final (errorInk, errorBg) = tints(colors, 3);
    final (toneInk, toneBg) = tints(colors, expired ? 3 : 0);
    return Scaffold(
      appBar: AppBar(title: const Text('الاشتراك')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        iconChip(
                          colors,
                          Icons.workspace_premium_outlined,
                          tone: expired ? 3 : 0,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            data?['name']?.toString() ?? '—',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: toneBg,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            expired
                                ? 'منتهي'
                                : (days == null ? 'مفتوح' : 'فاضل $days يوم'),
                            style: TextStyle(
                              color: toneInk,
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('الخطة: ${planName(data?['plan'])}'),
                    Text(
                      'بينتهي: ${(data?['expiresAt'] as String?)?.substring(0, 10) ?? '—'}',
                      textDirection: TextDirection.ltr,
                    ),
                  ],
                ),
              ),
            ),
            if (license?['required'] == true) ...[
              const SizedBox(height: 12),
              licenseCard(colors),
            ],
            const SizedBox(height: 14),
            const Text(
              'تجديد بكود',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: code,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'كود التفعيل',
                border: OutlineInputBorder(),
              ),
            ),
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
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : redeem,
              child: Text(busy ? 'لحظة…' : 'فعّل الكود'),
            ),
          ],
        ),
      ),
    );
  }
}
