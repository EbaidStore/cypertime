import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybercafe_admin/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_admin_api.dart';

void main() {
  for (final width in [390, 320]) {
    for (final dark in [false, true]) {
      testWidgets('platform admin flow and captures $width $dark', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width.toDouble(), 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadTestFonts(tester);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: AdminApp(
              apiFactory: (origin, {token}) =>
                  FakeAdminApi(origin, token: token),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (dark) {
          await tester.tap(find.byTooltip('تبديل المظهر'));
          await tester.pumpAndSettle();
        }

        Future<void> snap(String name) async {
          expect(tester.takeException(), isNull);
          final dir = Platform.environment['ADMIN_CAPTURE_DIR'];
          if (dir == null) return;
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File('$dir/$width-${dark ? 'dark' : 'light'}-$name.png')
                .writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }

        Future<void> tap(Finder finder) async {
          final target = finder.first;
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await snap('01-login');

        await tester.enterText(
          find.byType(TextField).at(0),
          'https://fixture.invalid',
        );
        await tester.enterText(find.byType(TextField).at(1), 'platform');
        await tester.enterText(find.byType(TextField).at(2), 'wrong-password');
        await tap(find.text('دخول'));
        expect(find.text('اسم الدخول أو كلمة السر غلط'), findsOneWidget);
        await snap('02-login-error');

        await tester.enterText(find.byType(TextField).at(2), 'platform-secret');
        await tap(find.text('دخول'));
        expect(find.text('الاشتراكات'), findsOneWidget);
        await snap('03-overview');

        await tap(find.text('المحلات'));
        expect(find.text('محل تجريبي'), findsOneWidget);
        await snap('04-shops');

        await tester.enterText(find.byType(TextField).first, 'جيم');
        await tester.pumpAndSettle();
        expect(find.text('جيم زون'), findsOneWidget);
        expect(find.text('محل تجريبي'), findsNothing);
        await snap('05-shops-search');

        await tester.enterText(find.byType(TextField).first, '');
        await tester.pumpAndSettle();
        await tap(find.text('محل تجريبي'));
        expect(find.text('CC-TEST-0001'), findsOneWidget);
        await snap('06-shop');

        await tap(find.text('تجديد الاشتراك'));
        await snap('07-renew');
        await tap(find.text('جدّد'));
        expect(find.textContaining('الاشتراك اتجدد'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await snap('08-shop-renewed');

        await tap(find.text('تصحيح تاريخ الانتهاء'));
        await snap('09-fix-expiry');
        await tester.enterText(find.byType(TextField).last, '2027-03-31');
        await tap(find.text('احفظ'));
        expect(find.textContaining('2027'), findsWidgets);

        await tap(find.text('كلمة سر المالك'));
        await snap('10-owner-password');
        await tap(find.text('غيّر كلمة السر'));
        expect(find.textContaining('Temp-Pass-9931'), findsOneWidget);
        await snap('11-password-shown');
        await tap(find.text('تمام'));

        await tap(find.text('تعديل البيانات'));
        await snap('12-edit-shop');
        await tester.enterText(find.byType(TextField).at(3), '12');
        await tap(find.text('احفظ'));
        expect(find.textContaining('بيانات المحل اتحدثت'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        await tap(find.text('حالة المحل'));
        await snap('13-status-menu');
        await tap(find.text('إيقاف مؤقت'));
        expect(find.textContaining('حالة المحل اتغيرت'), findsOneWidget);
        await snap('14-shop-suspended');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('محل جديد'));
        await snap('15-new-shop');
        await tester.enterText(find.byType(TextField).at(0), 'محل جديد');
        await tester.enterText(find.byType(TextField).at(3), 'owner_new');
        await tester.enterText(find.byType(TextField).at(4), 'Test-only-999');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tap(find.text('الأكواد'));
        expect(find.text('CYB-AAAA-BBBB-CCCC-DDDD'), findsOneWidget);
        await snap('16-codes');
        await tap(find.text('كود جديد'));
        await snap('17-issue-code');
        await tap(find.text('أصدر الكود'));
        expect(find.textContaining('CYB-NEW1'), findsOneWidget);
        await snap('18-code-issued');
        await tap(find.text('تمام'));
        await tap(find.text('إلغاء الكود').first);
        await snap('19-revoke-code');
        await tap(find.text('الغي الكود'));
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        await tap(find.text('المدفوعات'));
        expect(find.textContaining('800.00'), findsWidgets);
        await snap('20-payments');

        await tap(find.text('الإعدادات'));
        await snap('21-settings');
        await tester.enterText(find.byType(TextField).at(0), 'old-password');
        await tester.enterText(
          find.byType(TextField).at(1),
          'brand-new-pass-1',
        );
        await tap(find.text('غيّر كلمة السر'));
        expect(find.textContaining('اتغيرت'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await snap('22-password-changed');
      });
    }
  }
}
