import 'dart:async';

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:cybertime_app/core/sync_cache.dart';
import 'package:cybertime_app/core/offline_queue.dart';
import 'package:cybertime_app/core/shift_handover.dart';
import 'package:cybertime_app/features/shifts/shifts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const itemPath = '/api/sessions/9/items';
final cash = <String, dynamic>{
  'actualCash': 10,
  'expectedCashPiastres': 1000,
  'note': '',
  'counts': [],
};

class Shop extends ShopApi {
  Shop() : super(Uri.parse('https://fixture.invalid'));
  bool closed = false,
      outage = false,
      badSync = false,
      lost = false,
      refuse = false;
  int code = 0, shop = 1;
  final hits = <String>[];
  final ids = <String>[];
  Completer<void>? stall;
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    hits.add(path);
    if (outage) throw const ApiError(0, 'offline');
    if (path == '/api/auth/me')
      return {
        'shop': {'id': shop},
        'user': {
          'id': 2,
          'role': 'cashier',
          'permissions': ['sessions', 'invoices', 'items'],
        },
      };
    if (path == itemPath) {
      ids.add(body!['requestId']);
      await stall?.future;
      if (code != 0) throw ApiError(code, 'item failed');
      return {'id': 9};
    }
    if (path.startsWith('/api/sync/pull?')) {
      if (badSync) return {'ok': false};
      return {
        'ok': true,
        'nextAfterId': null,
        'until': 500,
        'cursor': 500,
        'devices': [
          {
            'id': 2,
            'session': {'id': 9},
          },
        ],
        'settings': [],
        'menu': [],
        'customers': [],
      };
    }
    final row = <String, dynamic>{
      'id': 4,
      'cashier': 'Test',
      'openedAt': '2026-12-30T09:00:00Z',
      'closedAt': closed ? '2026-12-30T18:00:00Z' : null,
      'counts': [],
      'expenses': [],
      'expectedCashPiastres': 1000,
      'actualCash': 10,
    };
    if (path == '/api/shifts') return [row];
    if (path == '/api/shifts/4') return row;
    if (path == '/api/shifts/open') return {'id': 5};
    if (path == '/api/shifts/4/close') {
      if (refuse) throw const ApiError(409, 'راجع الجرد');
      closed = true;
      if (lost) throw const ApiError(0, 'timeout');
      return {'ok': true};
    }
    throw StateError(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Shop api;
  late SyncController controller;
  late ShiftHandover gate;
  late int commits;
  late bool current;
  const storage = FlutterSecureStorage();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    api = Shop();
    current = true;
    commits = 0;
    controller = SyncController();
    gate = ShiftHandover(
      api: api,
      sync: controller,
      cache: SyncCache(storage),
      shopId: 1,
      userId: 2,
      isCurrent: () => current,
      onCommitted: () {
        commits++;
      },
    );
  });
  tearDown(() => controller.dispose());
  test(
    'a prior successful sync cannot authorize a disconnected close',
    () async {
      await gate.synchronize(4);
      api.outage = true;
      await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
      expect(api.closed, false);
      expect(commits, 0);
    },
  );
  test('last drink after manual sync is sent before close', () async {
    await gate.synchronize(4);
    controller.markOffline();
    final op = await controller.mutate(api, itemPath, body: {'qty': 1});
    await gate.close(4, cash);
    expect(api.ids, [op['requestId']]);
    expect(api.hits.last, '/api/shifts/4/close');
    expect(api.hits.where((h) => h.startsWith('/api/sync/pull')).length, 2);
    expect(commits, 1);
  });
  for (final status in [401, 409, 503]) {
    test('unconfirmed drink blocks close ($status)', () async {
      await controller.queue.enqueue(itemPath);
      api.code = status;
      await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
      expect(api.closed, false);
      expect(controller.pending.value + controller.failed.value, 1);
    });
  }
  test('wrong shop never receives queued data', () async {
    await controller.queue.enqueue(itemPath);
    api.shop = 33;
    await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
    expect(api.ids, isEmpty);
    expect(await controller.queue.pending(), 1);
  });
  test('incomplete pull stops incoming cashier', () async {
    api.badSync = true;
    await expectLater(gate.open(10), throwsA(isA<ApiError>()));
    expect(api.hits, isNot(contains('/api/shifts/open')));
  });
  test('next shift receives the open session before start', () async {
    expect(await gate.open(10), 5);
    expect(gate.activeSessions, 1);
    expect(gate.cache.deviceList.single['session']['id'], 9);
    expect(api.hits.last, '/api/shifts/open');
  });
  test('server conflict does not show success', () async {
    api.refuse = true;
    await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
    expect(commits, 0);
  });
  test('lost response resolved via readback, never second POST', () async {
    api.lost = true;
    await gate.close(4, cash);
    expect(commits, 1);
    expect(api.hits.last, '/api/shifts/4');
    expect(api.hits.where((h) => h.endsWith('/close')).length, 1);
  });
  test(
    'ambiguous receipt with different counted inventory is not success',
    () async {
      api.lost = true;
      await expectLater(
        gate.close(4, {
          ...cash,
          'counts': [
            {'id': 1, 'expected': 2, 'actual': 2},
          ],
        }),
        throwsA(isA<ApiError>()),
      );
      expect(commits, 0);
    },
  );
  test('parallel close and in-flight sale protected', () async {
    api.stall = Completer<void>();
    final order = controller.mutate(api, itemPath, body: {'qty': 1});
    await Future<void>.delayed(Duration.zero);
    expect(await controller.queue.pending(), 1);
    await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
    api.stall!.complete();
    await order;
    final first = gate.close(4, cash);
    await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
    await first;
    expect(commits, 1);
  });
  test('damaged local queue blocks closing', () async {
    await storage.write(key: OfflineQueue.queueKey, value: 'invalid');
    await expectLater(gate.close(4, cash), throwsA(isA<ApiError>()));
    expect(api.closed, false);
  });
  testWidgets('cashier sees confirmation only after the sync and close', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: ShiftsScreen(api: api, owner: false, handover: gate),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('وردية Test'));
    await t.pumpAndSettle();
    await t.tap(find.text('مزامنة الآن'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('إقفال وتسليم'));
    await t.tap(find.text('إقفال وتسليم'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, '10');
    await t.tap(find.text('مزامنة وإقفال'));
    await t.pumpAndSettle();
    expect(api.closed, true);
    expect(commits, 1);
    expect(find.text('الوردية اتقفلت والتسليم اتسجّل.'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
