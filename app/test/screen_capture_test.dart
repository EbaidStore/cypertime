import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

void main() {
  final folder = Platform.environment['CYBERCAFE_CAPTURE_DIR'];
  final font = Platform.environment['CYBERCAFE_ICON_FONT'];
  for (final dark in [false, true]) {
    testWidgets('Capture existing screens (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      FakeApi.sharedFakeState = FakeState();
      FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'});
      tester.view.physicalSize = Size(
        double.tryParse(Platform.environment['CYBERCAFE_WIDTH'] ?? '') ?? 390,
        844,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadTestFonts(tester);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: CyberCafeApp(
            apiFactory: (origin, {token}) => FakeApi(origin, token: token),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (dark) {
        await tester.tap(find.byTooltip('تبديل المظهر'));
        await tester.pumpAndSettle();
      }
      Future<void> tap(String label) async {
        final item = find.text(label);
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> save(String name) async {
        expect(tester.takeException(), isNull);
        if (folder == null) return;
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          await File('$folder/$name-${dark ? 'dark' : 'light'}.png')
              .writeAsBytes(bytes.buffer.asUint8List());
          image.dispose();
        });
      }

      await save('01-login');
      await tap('صاحب محل جديد');
      expect(find.text('اسم المحل'), findsOneWidget);
      await save('02-owner-registration');
      await tap('رجوع لتسجيل الدخول');
      await tap('انضم كاستاف');
      expect(find.text('كود انضمام الاستاف'), findsOneWidget);
      await save('03-staff-join');
      await tap('رجوع لتسجيل الدخول');
      await tester.enterText(find.byType(TextField).at(0), 'demo-owner');
      await tester.enterText(
        find.byType(TextField).at(1),
        'not-a-real-password',
      );
      await tap('دخول');
      expect(find.text('PS4-01'), findsOneWidget);
      await save('04-devices');
      await tap('تفاصيل الجلسة');
      await save('05-session-drawer');
      await tester.tap(find.byTooltip('إغلاق'));
      await tester.pumpAndSettle();
      await tap('المشروبات');
      expect(find.text('بيبسي'), findsOneWidget);
      await save('06-drinks-and-stock');
      Navigator.of(tester.element(find.text('المخزون'))).pop();
      await tester.pumpAndSettle();
      await tap('الفواتير');
      await tap('INV-001');
      expect(find.text('وقت لعب · 30 دقيقة'), findsOneWidget);
      await save('07-invoices');
      Navigator.of(tester.element(find.text('آخر الفواتير'))).pop();
      await tester.pumpAndSettle();
      await tap('الإعدادات');
      await save('08-settings');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
