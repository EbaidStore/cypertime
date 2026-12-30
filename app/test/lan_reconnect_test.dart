import 'dart:async';
import 'dart:convert';

import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:cybertime_app/core/offline_queue.dart';
import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

const host = 'http://192.168.1.40:5080';

class ShopNetwork extends FakeApi {
  ShopNetwork(super.origin, {super.token, required super.state});
  static bool available = true;
  static Completer<void>? report;
  static final addresses = <String>{};
  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    addresses.add(origin.origin);
    if (!available) throw const ApiError(0, 'LAN unavailable');
    if (path == '/api/health')
      return {'ok': true, 'service': 'cybercafe', 'dbOk': true};
    if (path == '/api/reports/summary') await report?.future;
    return super.request(path, body: body, method: method, timeout: timeout);
  }
}

void main() {
  const storage = FlutterSecureStorage();
  setUp(() {
    ShopNetwork.available = true;
    ShopNetwork.report = null;
    ShopNetwork.addresses.clear();
    FlutterSecureStorage.setMockInitialValues({serverStorageKey: host});
  });
  test('LAN, cloud and loopback remain different targets', () async {
    expect(ShopApi(Uri.parse(host)).local, true);
    expect(ShopApi(Uri.parse('http://127.0.0.1:5080')).local, true);
    expect(ShopApi(Uri.parse('https://cybertime.runasp.net')).local, false);
    final locator = ServerLocator(storage);
    await locator.remember('https://cybertime.runasp.net');
    await locator.remember(host);
    expect(await locator.find(), host);
    expect(await locator.previous(false), 'https://cybertime.runasp.net');
    expect(await locator.previous(true), host);
  });
  testWidgets(
    'staff joins on LAN, board does not wait for reports, reconnect stays on LAN',
    (tester) async {
      await loadTestFonts(tester);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = FakeState();
      state.user['role'] = 'cashier';
      state.shop['expiresAt'] = DateTime.now()
          .add(const Duration(days: 5))
          .toIso8601String();
      ShopNetwork.report = Completer<void>();
      Widget app() => CyberCafeApp(
        apiFactory: (origin, {token}) =>
            ShopNetwork(origin, token: token, state: state),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('انضم كاستاف');
      for (final e in ['TEST12', 'staff1', 'fixture-pass-123'].indexed) {
        await tester.enterText(find.byType(TextField).at(e.$1), e.$2);
      }
      await tap('انضم للمحل');
      expect(state.calls, contains('POST /api/auth/register/staff'));
      expect(find.text('محلي · متصل'), findsOneWidget);
      expect(find.text('PS4-01'), findsWidgets);
      ShopNetwork.report!.complete();
      await tester.pumpAndSettle();
      final data = jsonDecode((await storage.read(key: storageKey))!);
      expect(data['origin'], host);
      await tester.pumpWidget(const SizedBox());
      final local = OfflineQueue(scope: '$host:1:1');
      final other = OfflineQueue(scope: 'https://cybertime.runasp.net:1:1');
      for (final q in [local, other]) {
        await q.enqueue(
          '/api/sessions/11/items',
          body: {'menuItemId': 2, 'qty': 1},
        );
      }
      ShopNetwork.available = false;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('محلي · غير متصل'), findsOneWidget);
      expect(find.textContaining('1 عملية في انتظار المزامنة'), findsOneWidget);
      expect(await local.pending(), 1);
      await tester.tap(find.byTooltip('خروج').first);
      await tester.pumpAndSettle();
      expect(find.text('التسليم لسه مش مؤكّد'), findsOneWidget);
      await tap('الرجوع للمزامنة');
      expect(await local.pending(), 1);
      expect(state.calls, isNot(contains('POST /api/auth/logout')));
      ShopNetwork.available = true;
      await tap('مزامنة الآن');
      expect(find.text('محلي · متصل'), findsOneWidget);
      expect(await local.pending(), 0);
      expect(await other.pending(), 1);
      expect(ShopNetwork.addresses, {host});
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'known outage saves drinks immediately, no duplicate on reconnect',
    () async {
      final state = FakeState();
      final api = ShopNetwork(Uri.parse(host), state: state);
      final controller = SyncController(queue: OfflineQueue(scope: '$host:1:1'))
        ..markOffline();
      addTearDown(controller.dispose);
      final queued = await controller.mutate(
        api,
        '/api/sessions/11/items',
        body: {'menuItemId': 2, 'qty': 1},
      );
      expect(queued['queued'], true);
      expect(ShopNetwork.addresses, isEmpty);
      expect(controller.pending.value, 1);
      await controller.markOnline(api);
      await controller.markOnline(api);
      expect(controller.pending.value, 0);
      expect(
        state.calls.where((v) => v == 'POST /api/sessions/11/items').length,
        1,
      );
    },
  );
}
