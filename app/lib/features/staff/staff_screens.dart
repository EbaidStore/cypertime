// Staff accounts and permissions.
part of '../../main.dart';

class StaffScreen extends StatefulWidget {
  const StaffScreen({required this.api, super.key});
  final ShopApi api;
  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  List<Map<String, dynamic>>? users;
  String? code;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final list = (await widget.api.request('/api/users') as List)
          .cast<Map<String, dynamic>>();
      Map<String, dynamic>? codeRes;
      try {
        codeRes =
            await widget.api.request('/api/shop/code') as Map<String, dynamic>;
      } catch (_) {
        /* The code is optional if the server does not expose it yet. */
      }
      if (!mounted) return;
      setState(() {
        users = {for (final user in list) user['id']: user}.values.toList();
        code = codeRes?['code']?.toString();
        error = null;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiError ? e.message : 'مقدرناش نحمّل الموظفين',
        );
      }
    }
  }

  Future<void> edit(Map<String, dynamic>? user) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => UserFormSheet(api: widget.api, user: user),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> regenerate() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تغيير كود الانضمام'),
        content: const Text(
          'الكود القديم هيبطل شغل. أي استاف لسه ما انضمش هيحتاج الكود الجديد.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('غيّر الكود'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => busy = true);
    try {
      final res = await widget.api.request(
        '/api/shop/code/regenerate',
        body: {},
      ) as Map<String, dynamic>;
      if (mounted) setState(() => code = res['code']?.toString());
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is ApiError ? e.message : 'مقدرناش نغيّر الكود'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = users ?? <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(title: const Text('الموظفين وكود الانضمام')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => edit(null),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('موظف جديد'),
      ),
      body: SafeArea(
        child: error != null
            ? Center(child: Text(error!))
            : users == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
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
                              iconChip(colors, Icons.key_outlined),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'كود انضمام الاستاف',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              IconButton(
                                onPressed: code == null
                                    ? null
                                    : () async {
                                        await Clipboard.setData(
                                          ClipboardData(text: code!),
                                        );
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                                const SnackBar(
                                                  content: Text('اتنسخ الكود'),
                                                ),
                                              );
                                        }
                                      },
                                icon: const Icon(Icons.copy),
                                tooltip: 'انسخ الكود',
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            code ?? '—',
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'ادّيه للاستاف عشان ينضم من شاشة "انضم كاستاف".',
                            style: TextStyle(fontSize: 11),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: busy ? null : regenerate,
                            icon: const Icon(Icons.refresh),
                            label: const Text('تغيير الكود'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'الموظفين',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 8),
                  if (rows.where((u)=>u['active']==true).any((u)=>rows.where((v)=>v['active']==true && v['id']!=u['id'] && '${v['fullName']}'.trim().toLowerCase()=='${u['fullName']}'.trim().toLowerCase()).isNotEmpty))
                    const Padding(padding: EdgeInsets.only(bottom:8), child: Text('توجد حسابات نشطة بنفس الاسم. راجع اسم المستخدم ورقم الحساب وأوقف الحساب الزائد بعد التأكد؛ لم نحذف أي سجل وردية.')),
                  for (final user in rows)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        onTap: () => edit(user),
                        leading: iconChip(
                          colors,
                          user['role'] == 'owner'
                              ? Icons.shield_outlined
                              : Icons.person_outline,
                          tone: user['active'] == true ? 0 : 3,
                        ),
                        title: Text(
                          user['fullName']?.toString() ??
                              user['username'].toString(),
                        ),
                        subtitle: Text(
                          '${user['username']} · #${user['id']} · '
                          '${user['role'] == 'owner' ? 'صاحب المحل' : 'استاف'}'
                          '${user['active'] == true ? '' : ' · موقوف'}',
                        ),
                        trailing: const Icon(Icons.chevron_left),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class UserFormSheet extends StatefulWidget {
  const UserFormSheet({required this.api, this.user, super.key});
  final ShopApi api;
  final Map<String, dynamic>? user;
  @override
  State<UserFormSheet> createState() => _UserFormSheetState();
}

class _UserFormSheetState extends State<UserFormSheet> {
  late final TextEditingController fullName;
  late final TextEditingController username;
  final password = TextEditingController();
  late bool active;
  String role = 'cashier';
  String? error;
  bool busy = false;
  bool get editing => widget.user != null;

  @override
  void initState() {
    super.initState();
    final user = widget.user;
    fullName = TextEditingController(text: user?['fullName']?.toString() ?? '');
    username = TextEditingController(text: user?['username']?.toString() ?? '');
    active = user?['active'] != false;
    role = user?['role']?.toString() ?? 'cashier';
  }

  @override
  void dispose() {
    fullName.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final name = fullName.text.trim();
    final user = username.text.trim();
    String? problem;
    if (name.isEmpty) problem = 'اكتب اسم الموظف';
    if (problem == null && !editing && user.isEmpty) {
      problem = 'اكتب اسم المستخدم';
    }
    if (problem == null && !editing && password.text.length < 4) {
      problem = 'كلمة السر ٤ حروف على الأقل';
    }
    if (problem == null &&
        editing &&
        password.text.isNotEmpty &&
        password.text.length < 4) {
      problem = 'كلمة السر ٤ حروف على الأقل';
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
          '/api/users/${widget.user!['id']}',
          body: {
            'fullName': name,
            'active': active,
            if (password.text.isNotEmpty) 'password': password.text,
          },
          method: 'PUT',
        );
      } else {
        await widget.api.request(
          '/api/users',
          body: {
            'fullName': name,
            'username': user,
            'password': password.text,
            'role': role,
          },
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiError ? e.message : 'مقدرناش نحفظ الموظف';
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
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  iconChip(
                    colors,
                    editing ? Icons.person_outline : Icons.person_add_alt,
                    size: 34,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      editing ? 'تعديل الموظف' : 'موظف جديد',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close),
                    tooltip: 'إغلاق',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: fullName,
                decoration: const InputDecoration(
                  labelText: 'اسم الموظف',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (!editing) ...[
                TextField(
                  controller: username,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'اسم المستخدم',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: password,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: editing ? 'كلمة سر جديدة (اختياري)' : 'كلمة السر',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (!editing) ...[
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cashier', label: Text('استاف')),
                    ButtonSegment(value: 'owner', label: Text('صاحب المحل')),
                  ],
                  selected: {role},
                  onSelectionChanged: (value) =>
                      setState(() => role = value.first),
                ),
              ],
              if (editing)
                SwitchListTile(
                  value: active,
                  onChanged: (value) => setState(() => active = value),
                  title: const Text('الحساب شغال'),
                  subtitle: const Text('اقفله بدل ما تحذف الموظف'),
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
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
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
