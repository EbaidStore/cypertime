import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

/// Captures the stock screens (items, low stock, purchases, moves, suppliers,
/// a received purchase, the stocktake and a return) at whatever width the
/// CYBERCAFE_WIDTH variable asks for, in light and dark.
void main() {
  final folder = Platform.environment['STOCK_CAPTURE_DIR'];
  for (final dark in [false, true]) {
    testWidgets('Capture stock screens (${dark ? 'dark' : 'light'})', (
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

      await tapText('المشروبات');
      await save('20-stock-items');
      await tap(find.text('إضافة صنف'));
      await save('20a-add-stock-item');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();
      await tap(find.text('بيبسي'));
      await save('20b-edit-stock-item');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();


      await tap(find.text('النواقص'));
      await save('21-stock-low');

      await tap(find.text('التوريدات'));
      await save('22-stock-purchases');

      await tap(find.text('الحركة'));
      await save('23-stock-moves');

      await tap(find.text('التوريدات'));
      await tap(find.text('استلام توريد'));
      await save('24-purchase-sheet');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.text('الأصناف'));
      await tester.tap(find.byTooltip('خيارات').first);
      await tester.pumpAndSettle();
      await tap(find.text('مرتجع للمورد'));
      await save('25-return-sheet');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.byTooltip('جرد'));
      await save('26-stocktake');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.byTooltip('الموردين'));
      await save('27-suppliers');
      await tap(find.text('مورد جديد'));
      await save('27a-new-supplier');
      await tester.binding.handlePopRoute(); await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
    });
  }
}
