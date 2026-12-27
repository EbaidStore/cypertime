import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('cached board is plainly read-only and not presented as live', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      storageKey: jsonEncode({
        'savedAt': DateTime.now()
            .subtract(const Duration(minutes: 2))
            .toIso8601String(),
        'origin': 'https://shop.invalid',
        'token': 'fixture',
        'profile': {
          'shop': {
            'name': 'محل اختبار',
            'expiresAt': DateTime.now()
                .add(const Duration(days: 1))
                .toIso8601String(),
          },
        },
        'devices': [
          {
            'id': 1,
            'name': 'PS4-01',
            'online': true,
            'session': {'state': 'running', 'remainingSeconds': 90},
          },
        ],
      }),
    });
    await tester.pumpWidget(const CyberCafeApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text('عرض نسخة محفوظة، مش حالة الأجهزة دلوقتي'),
      findsOneWidget,
    );
    expect(find.text('آخر حالة: قرب يخلص'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CountdownTiles),
        matching: find.text('01'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(CountdownTiles),
        matching: find.text('30'),
      ),
      findsOneWidget,
    );
    expect(find.text('ابدأ جلسة'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('owner and staff registration use different fields', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'});
    await tester.pumpWidget(const CyberCafeApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('صاحب محل جديد'));
    await tester.tap(find.text('صاحب محل جديد'));
    await tester.pumpAndSettle();
    expect(find.text('اسم المحل'), findsOneWidget);
    expect(find.text('كود انضمام الاستاف'), findsNothing);
    await tester.ensureVisible(find.text('رجوع لتسجيل الدخول'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('رجوع لتسجيل الدخول'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('انضم كاستاف'));
    await tester.tap(find.text('انضم كاستاف'));
    await tester.pumpAndSettle();
    expect(find.text('كود انضمام الاستاف'), findsOneWidget);
    expect(find.text('اسم المحل'), findsNothing);
  });

  testWidgets('Arabic login opens in RTL and can switch to dark', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'});
    if (Platform.environment['CYBERCAFE_CAPTURE_DIR'] != null) {
      await tester.runAsync(() async {
        final font = FontLoader('Almarai')
          ..addFont(rootBundle.load('assets/fonts/Almarai-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Almarai-Bold.ttf'));
        await font.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            File(Platform.environment['CYBERCAFE_ICON_FONT']!)
                .readAsBytes()
                .then(ByteData.sublistView),
          );
        await icons.load();
      });
    }
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(key: key, child: const CyberCafeApp()),
    );
    await tester.pumpAndSettle();
    final heading = find.text('تسجيل الدخول');
    expect(heading, findsOneWidget);
    expect(Directionality.of(tester.element(heading)), TextDirection.rtl);
    // No server address box: the app found the shop server by itself.
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('عنوان السيرفر'), findsNothing);
    expect(find.text('متصل بسيرفر المحل'), findsOneWidget);
    expect(tester.takeException(), isNull);

    Future<void> save(String theme) async {
      final folder = Platform.environment['CYBERCAFE_CAPTURE_DIR'];
      if (folder == null) return;
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$folder/flutter-login-$theme.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    // The app defaults to dark; verify the toggle flips the brightness either way.
    final before = Theme.of(tester.element(heading)).brightness;
    await save(before == Brightness.dark ? 'dark' : 'light');
    await tester.tap(find.byTooltip('تبديل المظهر'));
    await tester.pumpAndSettle();
    final after = Theme.of(tester.element(heading)).brightness;
    expect(after, isNot(before));
    await save(after == Brightness.dark ? 'dark' : 'light');
  });
}
