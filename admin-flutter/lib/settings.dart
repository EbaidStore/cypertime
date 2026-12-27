import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

typedef JRow = Map<String, dynamic>;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api, required this.user});
  final ShopApi api;
  final JRow user;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final current = TextEditingController();
  final next = TextEditingController();
  final storeUrl = TextEditingController();
  final whatsapp = TextEditingController();
  bool busy = false;
  String? passwordError;
  String? storeError;
  bool storeLoaded = false;

  @override
  void initState() {
    super.initState();
    loadStore();
  }

  Future<void> loadStore() async {
    try {
      final res = await widget.api.request('/api/platform/storefront') as Map;
      if (!mounted) return;
      setState(() {
        storeUrl.text = '${res['url'] ?? ''}';
        whatsapp.text = '${res['whatsAppUrl'] ?? ''}';
        storeLoaded = true;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => storeError = e.message);
    }
  }

  @override
  void dispose() {
    current.dispose();
    next.dispose();
    storeUrl.dispose();
    whatsapp.dispose();
    super.dispose();
  }

  Future<void> changePassword() async {
    setState(() {
      busy = true;
      passwordError = null;
    });
    try {
      await widget.api.request(
        '/api/platform/password',
        body: {'currentPassword': current.text, 'newPassword': next.text},
      );
      if (!mounted) return;
      current.clear();
      next.clear();
      setState(() => busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('كلمة سر مالك النظام اتغيرت')),
      );
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          passwordError = e.message;
        });
      }
    }
  }

  Future<void> saveStore() async {
    setState(() {
      busy = true;
      storeError = null;
    });
    try {
      await widget.api.request(
        '/api/platform/storefront',
        method: 'PUT',
        body: {
          'url': storeUrl.text.trim(),
          'whatsAppUrl': whatsapp.text.trim(),
        },
      );
      if (!mounted) return;
      setState(() => busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('إعدادات المتجر اتحفظت')));
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          storeError = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'حساب مالك النظام',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '${widget.user['fullName'] ?? ''} · ${widget.user['username'] ?? ''}',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: current,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'كلمة السر الحالية',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: next,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'كلمة السر الجديدة (10 حروف على الأقل)',
                ),
              ),
              if (passwordError != null) ...[
                const SizedBox(height: 8),
                Text(
                  passwordError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: busy ? null : changePassword,
                child: const Text('غيّر كلمة السر'),
              ),
            ],
          ),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'متجري في تطبيق المحل',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              const Text(
                'الرابط ده بيظهر لصاحب المحل بس في التطبيق. سيبه فاضي لو عايز تخفي الزر.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: storeUrl,
                enabled: storeLoaded,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(labelText: 'رابط المتجر'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: whatsapp,
                enabled: storeLoaded,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'رابط واتساب جاهز (اختياري)',
                  hintText: 'https://wa.me/2010…',
                ),
              ),
              if (storeError != null) ...[
                const SizedBox(height: 8),
                Text(
                  storeError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: busy || !storeLoaded ? null : saveStore,
                child: const Text('احفظ إعدادات المتجر'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class NewShopScreen extends StatefulWidget {
  const NewShopScreen({super.key, required this.api, required this.plans});
  final ShopApi api;
  final List<JRow> plans;
  @override
  State<NewShopScreen> createState() => _NewShopScreenState();
}

class _NewShopScreenState extends State<NewShopScreen> {
  final name = TextEditingController();
  final owner = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  final phone = TextEditingController();
  final months = TextEditingController(text: '1');
  final price = TextEditingController();
  final notes = TextEditingController();
  String plan = 'basic';
  String billing = 'monthly';
  bool busy = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    owner.dispose();
    username.dispose();
    password.dispose();
    phone.dispose();
    months.dispose();
    price.dispose();
    notes.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final shop = name.text.trim();
    final user = username.text.trim();
    final pass = password.text;
    final m = int.tryParse(asciiDigits(months.text).trim());
    if (shop.isEmpty) {
      setState(() => error = 'اكتب اسم المحل.');
      return;
    }
    if (user.isEmpty || pass.length < 6) {
      setState(() => error = 'اسم الدخول وكلمة سر 6 حروف على الأقل مطلوبين.');
      return;
    }
    if (m == null || m < 1 || m > 120) {
      setState(() => error = 'عدد الشهور من 1 لـ 120.');
      return;
    }
    final amount = price.text.trim().isEmpty
        ? null
        : double.tryParse(asciiDigits(price.text).replaceAll(',', '.'));
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.api.request(
        '/api/platform/shops',
        body: {
          'name': shop,
          'ownerName': owner.text.trim(),
          'phone': phone.text.trim(),
          'plan': plan,
          'billing': billing,
          'months': m,
          'username': user,
          'password': pass,
          if (amount != null) 'price': amount,
          if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
        },
      );
      if (!mounted) return;
      Navigator.pop(context, res);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('محل جديد')),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'اسم المحل'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: owner,
          decoration: const InputDecoration(labelText: 'اسم صاحب المحل'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: phone,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'التليفون'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: username,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'اسم دخول صاحب المحل'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: password,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'كلمة السر (6 حروف على الأقل)',
          ),
        ),
        const SizedBox(height: 8),
        if (widget.plans.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: widget.plans.any((p) => p['id'] == plan)
                ? plan
                : null,
            decoration: const InputDecoration(labelText: 'الخطة'),
            items: [
              for (final p in widget.plans)
                DropdownMenuItem(
                  value: '${p['id']}',
                  child: Text('${p['name']} · حد ${p['deviceLimit']} جهاز'),
                ),
            ],
            onChanged: (v) => setState(() => plan = v ?? plan),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: billing,
          decoration: const InputDecoration(labelText: 'طريقة الفاتورة'),
          items: const [
            DropdownMenuItem(value: 'monthly', child: Text('شهري')),
            DropdownMenuItem(value: 'quarterly', child: Text('ربع سنوي')),
            DropdownMenuItem(value: 'yearly', child: Text('سنوي')),
          ],
          onChanged: (v) => setState(() => billing = v ?? billing),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: months,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'عدد الشهور'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'المبلغ المدفوع (ج.م، اختياري)',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: notes,
          minLines: 1,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'ملاحظات'),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(busy ? 'بيتحفظ…' : 'أنشئ المحل'),
        ),
      ],
    ),
  );
}
