import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/features/operations/operations.dart';
import 'package:cybertime_app/main.dart' show cyberCafeTheme;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

class OpsFixture extends ShopApi {
  OpsFixture() : super(Uri.parse('https://fixture.invalid'));
  bool paid = false;
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (path.startsWith('/api/reports'))
      return {
        'sales': 1200,
        'postedExpenses': 80,
        'accruedPay': 200,
        'stockPurchases': 300,
        'operatingEstimate': 620,
        'openDebt': 50,
        'shortages': 2,
        'devices': [
          {'name': 'PS4-01', 'seconds': 7200, 'total': 100},
        ],
        'hour': [
          {'hour': 21, 'invoices': 7},
        ],
      };
    if (path == '/api/payroll')
      return [
        {'id': 1, 'fullName': 'كاشير تجريبي', 'balance': 150},
      ];
    if (path == '/api/payroll/1' && body != null) {
      expect(body['amount'], 25);
      paid = true;
      return {'ok': true};
    }
    if (path == '/api/payroll/1')
      return {
        'fullName': 'كاشير تجريبي',
        'balance': paid ? 125 : 150,
        'rows': [
          {
            'kind': 'salary',
            'month': '2026-12',
            'amount': 150,
            'by': 'صاحب المحل',
          },
          if (paid) {'kind': 'advance', 'amount': 25, 'by': 'صاحب المحل'},
        ],
      };
    throw const ApiError(404, 'مش موجود');
  }
}

void main() {
  for (final width in [320, 390]) {
    for (final dark in [false, true]) {
      testWidgets('operations flow and captures $width $dark', (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadTestFonts(tester);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: const Locale('ar', 'EG'),
              supportedLocales: const [Locale('ar', 'EG')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: cyberCafeTheme(dark ? Brightness.dark : Brightness.light),
              home: Builder(
                builder: (ctx) {
                  final api = OpsFixture();
                  return Scaffold(
                    body: SafeArea(
                      child: Column(
                        children: [
                          TextButton(
                            onPressed: () => Navigator.push(
                              ctx,
                              MaterialPageRoute<void>(
                                builder: (_) => OperationsScreen(api: api),
                              ),
                            ),
                            child: const Text('التقارير'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.push(
                              ctx,
                              MaterialPageRoute<void>(
                                builder: (_) => PayrollScreen(api: api),
                              ),
                            ),
                            child: const Text('المرتبات'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        Future<void> snap(String name) async {
          expect(tester.takeException(), isNull);
          final dir = Platform.environment['OPS_CAPTURE_DIR'];
          if (dir == null) return;
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final im = await boundary.toImage();
            final bytes = (await im.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File('$dir/$width-${dark ? 'dark' : 'light'}-$name.png')
                .writeAsBytes(bytes.buffer.asUint8List());
            im.dispose();
          });
        }

        await tap(find.text('التقارير'));
        await snap('01-report');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('المرتبات'));
        await snap('02-payroll-list');
        await tap(find.text('كاشير تجريبي'));
        await snap('03-wallet');
        await tap(find.text('سجّل سلفة'));
        await snap('04-advance');
        await tester.enterText(find.byType(TextField).first, '٢٥');
        await tap(find.text('احفظ'));
        expect(find.text('سلفة'), findsOneWidget);
        await snap('05-wallet-after');
      });
    }
  }
}
