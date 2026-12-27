import 'dart:convert';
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
  final folder = Platform.environment['ADMIN_CAPTURE_DIR'];
  final font = Platform.environment['CYBERCAFE_ICON_FONT'];
  for (final dark in [false, true]) {
    testWidgets('Capture admin screens (${dark ? 'dark' : 'light'})', (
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

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> tapText(String label) async {
        final finder = find.text(label);
        for (var i = 0; i < 8 && finder.evaluate().isEmpty; i++) {
          await tester.dragFrom(const Offset(195, 600), const Offset(0, -300));
          await tester.pumpAndSettle();
        }
        await tap(finder);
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

      await tester.enterText(find.byType(TextField).at(0), 'demo-owner');
      await tester.enterText(
        find.byType(TextField).at(1),
        'not-a-real-password',
      );
      await tapText('دخول');

      await tapText('ابدأ جلسة');
      await save('10-start-session');
      await tap(find.byTooltip('إغلاق'));

      await tapText('تفاصيل الجلسة');
      await save('11-session-actions');
      await tapText('تمديد مخصص');
      await save('11b-extend-session');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();
      await tapText('أضف مشروب');
      await save('11c-add-session-drink');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();

      await tap(find.byTooltip('إغلاق'));

      await tester.runAsync(() async {
        final beacon = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        beacon.send(
          utf8.encode(
            jsonEncode({
              'service': 'playtime-guard',
              'port': 34288,
              'name': 'PS4-01',
            }),
          ),
          InternetAddress.loopbackIPv4,
          34290,
        );
        await Future<void>.delayed(const Duration(milliseconds: 400));
        beacon.close();
      });
      await tapText('إضافة جهاز أو اكتشافه على الواي فاي');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pumpAndSettle();
      await save('12-device-add');
      await tapText('إضافة جهاز يدوي');
      await save('12b-device-form');
      await tap(find.byTooltip('إغلاق').last);
      await tap(find.byTooltip('إغلاق').last);
      for (var i = 0; i < 8 && find.text('PS4-01').evaluate().isEmpty; i++) {
        await tester.dragFrom(const Offset(195, 600), const Offset(0, 300));
        await tester.pumpAndSettle();
      }

      await tapText('المزيد');
      await save('13-settings-hub');
      await tapText('إدارة الأجهزة');
      await save('14-devices-manage');
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tapText('الموظفين وكود الانضمام');
      await save('15-staff');
      await tapText('موظف جديد');
      await save('15b-new-staff');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();

      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tapText('إعدادات المحل');
      await save('16-shop-settings');
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tapText('الاشتراك');
      await save('17-subscription');
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tapText('الإنذارات');
      await save('18-alarms');
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton).first);
      await tester.pumpAndSettle();

      await tapText('تفاصيل الجلسة');
      await tap(find.textContaining('إغلاق وتحصيل'));
      await save('19a-checkout-method');
      await tapText('نقدي');
      await save('19-invoice');
      await tapText('تمام');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
