import 'dart:io';
import 'dart:ui' as ui;

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/features/shifts/shifts.dart';
import 'package:cybertime_app/main.dart' show cyberCafeTheme;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cybertime_app/core/shift_handover.dart';
import 'package:cybertime_app/core/sync_cache.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'fake_api.dart';

class ShiftFixture extends ShopApi {
  ShiftFixture() : super(Uri.parse('https://fixture.invalid'));
  bool opened = false, closed = false;
  num expenses = 0;
  final items = <Map<String, dynamic>>[
    {
      'id': 1,
      'name': 'درعات البلايستيشن',
      'kind': 'controller',
      'expected': 6,
      'active': true,
    },
    {
      'id': 2,
      'name': 'بيبسي',
      'kind': 'fridge',
      'menuItemId': 1,
      'expected': 12,
      'active': true,
    },
  ];
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (path == '/api/auth/me')
      return {
        'shop': {'id': 1},
        'user': {'id': 1, 'role': 'owner'},
      };
    if (path.startsWith('/api/sync/pull?'))
      return {
        'ok': true,
        'until': 10,
        'cursor': 10,
        'devices': [],
        'menu': [],
        'settings': [],
        'customers': [],
        'nextAfterId': null,
      };
    if (path == '/api/menu')
      return [
        {'id': 1, 'name': 'بيبسي'},
      ];
    if (path == '/api/shifts/count-items') return items;
    final row = {
      'id': 1,
      'cashier': 'كاشير الوردية',
      'openedAt': '2026-12-12T10:00:00Z',
      'closedAt': closed ? '2026-12-12T13:00:00Z' : null,
    };
    if (path == '/api/shifts') return opened ? [row] : [];
    if (path == '/api/shifts/open') {
      opened = true;
      return {'id': 1};
    }
    if (path == '/api/shifts/1/expenses') {
      expenses = body!['amount'];
      return {'ok': true};
    }
    if (path == '/api/shifts/1/close') {
      expect(body!['counts'], hasLength(2));
      expect(body['actualCash'], 105);
      closed = true;
      return {'ok': true};
    }
    if (path == '/api/shifts/1')
      return {
        ...row,
        'openingCash': 50,
        'cashSales': 60,
        'otherSales': 20,
        'expenseTotal': expenses,
        'expectedCash': 110 - expenses,
        'expectedCashPiastres': (110 - expenses) * 100,
        'actualCash': 105,
        'cashVariance': -2,
        'closedBy': 'كاشير الوردية',
        'counts': [
          for (final item in items)
            {
              ...item,
              if (closed) 'actual': (item['expected'] as int) - 1,
              if (closed) 'variance': -1,
            },
        ],
        'expenses': [
          if (expenses > 0)
            {
              'description': 'ثلج',
              'by': 'كاشير الوردية',
              'amount': expenses,
              'at': '2026-12-12T12:00:00Z',
            },
        ],
      };
    throw ApiError(404, 'غير موجود');
  }
}

void main() {
  for (final width in [320, 390]) {
    for (final dark in [false, true]) {
      testWidgets('shift flow and captures $width $dark', (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadTestFonts(tester);
        FlutterSecureStorage.setMockInitialValues({});
        final client = ShiftFixture();
        final sync = SyncController();
        addTearDown(sync.dispose);
        final handover = ShiftHandover(
          api: client,
          sync: sync,
          cache: SyncCache(const FlutterSecureStorage()),
          shopId: 1,
          userId: 1,
          isCurrent: () => true,
          onCommitted: () {},
        );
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
                child: ShiftsScreen(
                  api: client,
                  owner: true,
                  handover: handover,
                ),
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
          final dir = Platform.environment['SHIFT_CAPTURE_DIR'];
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

        await tap(find.byTooltip('إعدادات جرد الإقفال'));
        await snap('01-checklist');
        await tap(find.text('ضيف بند جرد'));
        await snap('02-count-editor');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('افتح وردية'));
        await snap('03-open');
        await tester.enterText(find.byType(TextField), '50');
        await tap(find.text('احفظ'));
        await snap('04-list');
        await tap(find.text('وردية كاشير الوردية'));
        await snap('05-detail');
        await tap(find.text('سجّل مصروف'));
        await snap('06-expense');
        await tester.enterText(find.byType(TextField).at(0), '3');
        await tester.enterText(find.byType(TextField).at(1), 'ثلج');
        await tap(find.text('احفظ'));
        await tap(find.text('إقفال وتسليم'));
        await snap('07-close');
        await tap(find.text('مزامنة وإقفال'));
        expect(
          find.text('عدّ واكتب النقدية وعدد كل بند، حتى لو صفر.'),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextField).at(0), '105');
        await tester.enterText(find.byType(TextField).at(1), '5');
        await tester.enterText(find.byType(TextField).at(2), '11');
        await tap(find.text('مزامنة وإقفال'));
        expect(find.text('فرق الخزنة'), findsOneWidget);
        await snap('08-closed');
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
