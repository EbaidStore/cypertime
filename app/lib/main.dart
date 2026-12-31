import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import 'core/api.dart';
import 'core/router_drawer.dart' show RouterDrawer, ShopWire;
import 'core/live_session.dart';
import 'core/local_session.dart';
import 'core/lan_link.dart';
import 'core/sync_cache.dart';
import 'core/sync_controller.dart';
import 'core/shift_handover.dart';
import 'core/offline_queue.dart';
import 'core/offline_auth.dart';
import 'core/sync_banner.dart';
import 'features/customers/customers.dart';
import 'features/cafe/cafe.dart';
import 'features/shifts/shifts.dart';
import 'features/storefront/storefront.dart';
import 'features/wifi/wifi.dart';
import 'features/operations/operations.dart';

part 'core/server_locator.dart';
part 'app/shop_shell.dart';
part 'app/router_screen.dart';
part 'ui/common.dart';
part 'features/stock/stock_screens.dart';
part 'features/records/records_screen.dart';
part 'features/devices/devices_screens.dart';
part 'features/sessions/session_screens.dart';
part 'features/staff/staff_screens.dart';
part 'features/settings/settings_screens.dart';
part 'features/alarms/alarms_screen.dart';
part 'features/sessions/extend_dialog.dart';
part 'features/stock/stock_documents.dart';
part 'features/platform/platform_screen.dart';

// Plain http is only ever accepted for private LAN addresses (see ShopApi.parseOrigin).
const allowLocalHttp = bool.fromEnvironment(
  'ALLOW_LAN_HTTP',
  defaultValue: true,
);
const defaultServer = String.fromEnvironment('SHOP_SERVER');
const storageKey = 'cybercafe-client-v1';

// This build's version. Bump kAppBuild on every release so the update check can
// compare it against the latest build published on the server.
const kAppVersion = '1.8.5';
const kAppBuild = 26;

void main() => runApp(const CyberCafeApp());

typedef ShopApiFactory = ShopApi Function(Uri origin, {String? token});

// Brand accents — a gaming-lounge palette: electric blue + neon violet.
const ctBlue = Color(0xff4f7cff);
const ctViolet = Color(0xff9d5cff);
const ctBgDark = Color(0xff0a0e1a); // deep near-black navy
const ctCardDark = Color(0xff141b2e);
const ctBorderDark = Color(0xff26304b);

ThemeData cyberCafeTheme(Brightness mode) {
  final dark = mode == Brightness.dark;
  final cardColor = dark ? ctCardDark : Colors.white;
  final border = dark ? ctBorderDark : const Color(0xffd8e1ed);
  return ThemeData(
    fontFamily: 'Almarai',
    scaffoldBackgroundColor: dark ? ctBgDark : const Color(0xffeef2f9),
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: ctBlue,
          brightness: mode,
        ).copyWith(
          primary: dark ? const Color(0xff6b94ff) : const Color(0xff2a5cf0),
          onPrimary: dark ? const Color(0xff07122b) : Colors.white,
          secondary: ctViolet,
          surface: cardColor,
          onSurface: dark ? const Color(0xffe8edf7) : const Color(0xff101728),
          onSurfaceVariant: dark
              ? const Color(0xff93a0bd)
              : const Color(0xff5a6a82),
        ),
    cardTheme: CardThemeData(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: border,
      space: 1,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? const Color(0xff1b2338) : const Color(0xffeef2fb),
      selectedColor: dark ? const Color(0xff28407a) : const Color(0xffdbe6ff),
      side: BorderSide(color: border),
      labelStyle: TextStyle(
        color: dark ? const Color(0xffcdd7ec) : const Color(0xff2a3850),
        fontWeight: FontWeight.bold,
        fontFamily: 'Almarai',
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xff0c1322) : const Color(0xff141d33),
      foregroundColor: Colors.white,
      titleTextStyle: const TextStyle(
        fontFamily: 'Almarai',
        fontSize: 17,
        fontWeight: FontWeight.bold,
        color: Colors.white,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: dark ? const Color(0xff33405f) : border),
        foregroundColor: dark ? const Color(0xffb9c6e3) : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff101728) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: border),
      ),
    ),
  );
}

class CyberCafeApp extends StatefulWidget {
  const CyberCafeApp({this.apiFactory = ShopApi.new, super.key});
  final ShopApiFactory apiFactory;
  @override
  State<CyberCafeApp> createState() => _AppState();
}

class _AppState extends State<CyberCafeApp> {
  ThemeMode theme = ThemeMode.dark;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar', 'EG'),
    supportedLocales: const [Locale('ar', 'EG')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: cyberCafeTheme(Brightness.light),
    darkTheme: cyberCafeTheme(Brightness.dark),
    themeMode: theme,
    home: ShopScreen(
      apiFactory: widget.apiFactory,
      toggleTheme: (dark) =>
          setState(() => theme = dark ? ThemeMode.light : ThemeMode.dark),
    ),
  );
}
