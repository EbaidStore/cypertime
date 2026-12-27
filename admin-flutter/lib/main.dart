import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api.dart';
import 'codes.dart';
import 'overview.dart';
import 'settings.dart';
import 'shops.dart';
import 'theme.dart';

const allowLocalHttp = bool.fromEnvironment('ALLOW_LAN_HTTP');
const defaultServer = String.fromEnvironment('ADMIN_SERVER');

typedef AdminApiFactory = ShopApi Function(Uri origin, {String? token});

void main() => runApp(const AdminApp());

class AdminApp extends StatefulWidget {
  const AdminApp({this.apiFactory = ShopApi.new, super.key});
  final AdminApiFactory apiFactory;
  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  ThemeMode mode = ThemeMode.light;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar', 'EG'),
    supportedLocales: const [Locale('ar', 'EG')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: adminTheme(Brightness.light),
    darkTheme: adminTheme(Brightness.dark),
    themeMode: mode,
    home: AdminGate(
      apiFactory: widget.apiFactory,
      toggleTheme: () => setState(
        () => mode = mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark,
      ),
      dark: () => mode == ThemeMode.dark,
    ),
  );
}

/// Holds the platform session. The token lives in memory only: closing the
/// program signs the owner out, which is what an admin console should do.
class AdminGate extends StatefulWidget {
  const AdminGate({
    required this.apiFactory,
    required this.toggleTheme,
    required this.dark,
    super.key,
  });
  final AdminApiFactory apiFactory;
  final VoidCallback toggleTheme;
  final bool Function() dark;
  @override
  State<AdminGate> createState() => _AdminGateState();
}

class _AdminGateState extends State<AdminGate> {
  Uri? origin;
  String? token;
  Map<String, dynamic>? user;

  void signIn(Uri origin, String token, Map<String, dynamic> user) =>
      setState(() {
        this.origin = origin;
        this.token = token;
        this.user = user;
      });

  void signOut() => setState(() {
    token = null;
    user = null;
  });

  @override
  Widget build(BuildContext context) {
    final currentOrigin = origin;
    final currentToken = token;
    if (currentOrigin == null || currentToken == null) {
      return LoginScreen(
        apiFactory: widget.apiFactory,
        onSignedIn: signIn,
        toggleTheme: widget.toggleTheme,
        dark: widget.dark,
      );
    }
    return ShellScreen(
      api: widget.apiFactory(currentOrigin, token: currentToken),
      user: user ?? const {},
      onSignOut: signOut,
      toggleTheme: widget.toggleTheme,
      dark: widget.dark,
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    required this.apiFactory,
    required this.onSignedIn,
    required this.toggleTheme,
    required this.dark,
    super.key,
  });
  final AdminApiFactory apiFactory;
  final void Function(Uri origin, String token, Map<String, dynamic> user)
  onSignedIn;
  final VoidCallback toggleTheme;
  final bool Function() dark;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final server = TextEditingController(text: defaultServer);
  final username = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    server.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final raw = server.text.trim();
    final user = username.text.trim();
    final pass = password.text;
    if (raw.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() => error = 'اكتب عنوان السيرفر واسم الدخول وكلمة السر.');
      return;
    }
    Uri origin;
    try {
      origin = ShopApi.parseOrigin(raw, allowLocalHttp: allowLocalHttp);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = widget.apiFactory(origin);
      final res = await api.request(
        '/api/auth/login',
        body: {'username': user, 'password': pass},
      ) as Map<String, dynamic>;
      final profile = (res['user'] as Map?)?.cast<String, dynamic>() ?? {};
      if (profile['role'] != 'platform') {
        if (mounted) {
          setState(() {
            busy = false;
            error = 'الحساب ده مش مالك نظام. سجل دخول بحساب المالك.';
          });
        }
        return;
      }
      final token = res['token']?.toString() ?? '';
      if (token.isEmpty) throw const ApiError(500, 'السيرفر مش راجع توكن صالح');
      if (!mounted) return;
      widget.onSignedIn(origin, token, profile);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'مش قادرين نوصل للسيرفر. راجع العنوان والاتصال.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (errorInk, errorBg) = tints(colors, 3);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(
                              'ت',
                              style: TextStyle(
                                color: colors.onPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'سيبر تايم',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 17,
                                ),
                              ),
                              Text('لوحة مالك النظام'),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'تبديل المظهر',
                          onPressed: widget.toggleTheme,
                          icon: const Icon(Icons.dark_mode_outlined),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: server,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'عنوان السيرفر',
                        hintText: 'https://admin.example.com',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: username,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'اسم الدخول',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: password,
                      obscureText: true,
                      textDirection: TextDirection.ltr,
                      onSubmitted: (_) => busy ? null : submit(),
                      decoration: const InputDecoration(labelText: 'كلمة السر'),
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
                        child: Text(error!, style: TextStyle(color: errorInk)),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: busy ? null : submit,
                      child: Text(busy ? 'بيدخل…' : 'دخول'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShellScreen extends StatefulWidget {
  const ShellScreen({
    required this.api,
    required this.user,
    required this.onSignOut,
    required this.toggleTheme,
    required this.dark,
    super.key,
  });
  final ShopApi api;
  final Map<String, dynamic> user;
  final VoidCallback onSignOut;
  final VoidCallback toggleTheme;
  final bool Function() dark;
  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  int index = 0;

  static const destinations = [
    (icon: Icons.grid_view_outlined, label: 'نظرة عامة'),
    (icon: Icons.storefront_outlined, label: 'المحلات'),
    (icon: Icons.confirmation_number_outlined, label: 'الأكواد'),
    (icon: Icons.payments_outlined, label: 'المدفوعات'),
    (icon: Icons.settings_outlined, label: 'الإعدادات'),
  ];

  @override
  Widget build(BuildContext context) {
    final body = switch (index) {
      0 => OverviewScreen(api: widget.api),
      1 => ShopsScreen(api: widget.api),
      2 => CodesScreen(api: widget.api),
      3 => PaymentsScreen(api: widget.api),
      _ => SettingsScreen(api: widget.api, user: widget.user),
    };
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final actions = <Widget>[
      IconButton(
        tooltip: 'تبديل المظهر',
        onPressed: widget.toggleTheme,
        icon: Icon(
          widget.dark() ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        ),
      ),
      IconButton(
        tooltip: 'خروج',
        onPressed: widget.onSignOut,
        icon: const Icon(Icons.logout),
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(destinations[index].label), actions: actions),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: index,
                  onDestinationSelected: (i) => setState(() => index = i),
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final d in destinations)
                      NavigationRailDestination(
                        icon: Icon(d.icon),
                        label: Text(d.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            )
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => index = i),
              destinations: [
                for (final d in destinations)
                  NavigationDestination(icon: Icon(d.icon), label: d.label),
              ],
            ),
    );
  }
}
