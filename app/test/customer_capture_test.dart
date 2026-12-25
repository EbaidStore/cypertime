import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/features/customers/customers.dart';
import 'package:cybertime_app/main.dart' show cyberCafeTheme;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

class CustomerFixture extends ShopApi {
  CustomerFixture() : super(Uri.parse('https://fixture.invalid'));
  bool created = false;
  num debt = 30;
  Map<String, dynamic> get person => {
    'id': 1,
    'name': 'عميل تجريبي',
    'phone': '010 0000 0000',
    'points': 12,
    'balance': 80,
    'debt': debt,
    'creditLimit': 100,
    'prepaidMinutes': 120,
  };
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (path.startsWith('/api/customers?')) return created ? [person] : [];
    if (path == '/api/customers') {
      created = true;
      return person;
    }
    if (path == '/api/customers/1')
      return {
        'customer': person,
        'moves': [
          {'kind': 'topup', 'amount': 80, 'by': 'كاشير الوردية'},
        ],
        'deferred': [
          {'id': 1, 'number': 'INV-0001', 'remaining': debt},
        ],
      };
    if (path == '/api/customers/1/moves') {
      expect(body!['kind'], 'settle');
      expect(body['amount'], 10);
      debt -= 10;
      return person;
    }
    throw const ApiError(404, 'مش موجود');
  }
}

void main() {
  for (final width in [320, 390]) {
    for (final dark in [false, true]) {
      testWidgets('customer flow and captures $width $dark', (tester) async {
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
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: CustomersScreen(api: CustomerFixture(), owner: true),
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
          final dir = Platform.environment['CUSTOMER_CAPTURE_DIR'];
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

        await tap(find.text('ضيف عميل'));
        await snap('01-add');
        await tester.enterText(find.byType(TextField).at(1), 'عميل تجريبي');
        await tap(find.text('احفظ'));
        await snap('02-list');
        await tap(find.text('عميل تجريبي'));
        await snap('03-account');
        await tap(find.text('اشحن الرصيد'));
        await snap('04-topup');
        await tap(find.text('رجوع'));
        await tap(find.text('ضيف باقة وقت'));
        await snap('05-hours');
        await tap(find.text('رجوع'));
        await tap(find.text('حصّل'));
        await snap('06-partial');
        await tester.enterText(find.byType(TextField), '١٠');
        await tap(find.text('احفظ'));
        expect(find.textContaining('20.00'), findsAtLeastNWidgets(1));
        await snap('07-after-partial');
      });
    }
  }
}
