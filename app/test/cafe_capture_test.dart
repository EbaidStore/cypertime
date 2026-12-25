import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/features/cafe/cafe.dart';
import 'package:cybertime_app/features/wifi/wifi.dart';
import 'package:cybertime_app/features/storefront/storefront.dart';
import 'package:cybertime_app/main.dart' show cyberCafeTheme;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

class CafeFixture extends ShopApi {
  CafeFixture() : super(Uri.parse('https://fixture.invalid'));
  bool accepted = false;
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (path == '/api/shop/storefront')
      return {'url': 'https://example.invalid/'};
    if (path == '/api/wifi-vouchers') return {'available': 7, 'issued': 4};
    if (path == '/api/cafe/passes/1')
      return {'pass': '000000000000000000000000000000000000000000000000'};
    if (path == '/api/cafe/orders')
      return accepted
          ? []
          : [
              {
                'id': 1,
                'device': 'PS4-01',
                'name': 'بيبسي',
                'price': 15,
                'qty': 2,
              },
            ];
    if (path == '/api/cafe/orders/1/decision') {
      expect(body!['accept'], true);
      accepted = true;
      return {'state': 'accepted'};
    }
    throw const ApiError(404, 'مش موجود');
  }
}

void main() {
  for (final width in [320, 390]) {
    for (final dark in [false, true]) {
      testWidgets('cafe flow and captures $width $dark', (tester) async {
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
                builder: (context) {
                  final api = CafeFixture();
                  return Scaffold(
                    body: SafeArea(
                      child: Column(
                        children: [
                          StorefrontCard(api: api),
                          TextButton(
                            onPressed: () => showCafeCode(context, api, 1),
                            child: const Text('اعرض الرمز'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => CafeOrdersScreen(api: api),
                              ),
                            ),
                            child: const Text('الطلبات'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => WifiPoolScreen(api: api),
                              ),
                            ),
                            child: const Text('أكواد'),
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
          final dir = Platform.environment['CAFE_CAPTURE_DIR'];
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

        expect(find.text('افتح المتجر'), findsOneWidget);
        expect(find.text('اطلب على واتساب'), findsNothing);
        await snap('01-store');
        await tap(find.text('اعرض الرمز'));
        await snap('02-qr');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('الطلبات'));
        await snap('03-orders');
        await tap(find.text('ضيف للفاتورة'));
        expect(find.text('مفيش طلبات معلقة.'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('أكواد'));
        await snap('04-wifi');
        final folder = Platform.environment['CAFE_CAPTURE_DIR'];
        if (folder != null && width == 390 && !dark) {
          await tester.runAsync(() async {
            for (final w in [58, 80]) {
              final bytes = await buildWifiReceipt(
                {
                  'number': 'INV-0001',
                  'total': 30,
                  'lines': [
                    {'description': 'مشروب بيبسي', 'qty': 2, 'total': 30},
                  ],
                },
                'SAMPLE-ONLY-01',
                w,
              );
              await File('$folder/receipt-$w.pdf').writeAsBytes(bytes);
            }
          });
        }
      });
    }
  }
}
