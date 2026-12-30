import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

Future<void> tapText(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> signIn(WidgetTester tester, FakeState state, {String user = 'demo-owner', Size viewport = const Size(390, 844)}) async {
  FakeApi.sharedFakeState = state;
  await loadTestFonts(tester);
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    CyberCafeApp(
      apiFactory: (origin, {token}) => FakeApi(origin, token: token),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).at(0), user);
  await tester.enterText(find.byType(TextField).at(1), 'not-a-real-password');
  await tester.tap(find.text('دخول'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'}));

  testWidgets('starting a session posts to the device session endpoint', (
    tester,
  ) async {
    final state = FakeState();
    await signIn(tester, state);
    final free = state.devices.firstWhere((d) => d['id'] == 2);
    expect(free['session'], isNull);

    final idleCard = find.byKey(const ValueKey('device-card-2'));
    await tester.ensureVisible(idleCard);
    await tester.tap(idleCard);
    await tester.pumpAndSettle();
    expect(find.text('بداية جلسة · PS4-02'), findsOneWidget);
    expect(free['session'], isNull); // A card tap must not start billing before confirmation.
    await tapText(tester, 'ابدأ الجلسة');

    expect(free['session'], isNotNull);
    expect(free['session']['plannedMinutes'], 60);
    expect(state.calls, contains('POST /api/devices/2/session'));
  });

  testWidgets('pause, resume, extend and drink all hit the session', (
    tester,
  ) async {
    final state = FakeState();
    await signIn(tester, state);
    await tapText(tester, 'تفاصيل الجلسة');

    await tapText(tester, 'إيقاف مؤقت');
    expect(state.findSession(11)!['state'], 'paused');

    await tapText(tester, 'استكمال');
    expect(state.findSession(11)!['state'], 'running');

    await tapText(tester, '+15 د');
    expect(state.findSession(11)!['plannedMinutes'], 45);

    await tapText(tester, 'أضف مشروب');
    await tapText(tester, 'مياه معدنية');
    final items = (state.findSession(11)!['items'] as List).cast<Map>();
    expect(items.any((i) => i['name'] == 'مياه معدنية'), isTrue);
  });

  testWidgets('closing a session shows the invoice and frees the device', (
    tester,
  ) async {
    final state = FakeState();
    await signIn(tester, state);
    await tapText(tester, 'تفاصيل الجلسة');
    // The close button shows the live total, e.g. "إغلاق وتحصيل · 27.50 ج.م".
    await tester.ensureVisible(find.textContaining('إغلاق وتحصيل'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('إغلاق وتحصيل'));
    await tester.pumpAndSettle();
    await tapText(tester, 'نقدي');
    expect(find.textContaining('فاتورة INV-'), findsOneWidget);
    await tapText(tester, 'تمام');
    expect(state.devices.firstWhere((d) => d['id'] == 1)['session'], isNull);
    expect(state.invoices.length, 2);
  });

  for (final viewport in [const Size(390, 844), const Size(1366, 768)]) {
    testWidgets('card opens the same session tools at ${viewport.width}', (tester) async {
      final state = FakeState();
      await signIn(tester, state, viewport: viewport);
      final card = find.byKey(const ValueKey('device-card-1'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(find.byType(SessionSheet), findsOneWidget);
      expect(find.text('تغيير السنجل / المالتي').hitTestable(), findsOneWidget);
      expect(find.text('أضف مشروب').hitTestable(), findsOneWidget);
      expect(find.text('نقل لجهاز تاني').hitTestable(), findsOneWidget);
      expect(find.textContaining('إغلاق وتحصيل').hitTestable(), findsOneWidget);
      expect(state.findSession(11)!['deviceId'], 1);
      expect(state.calls, isNot(contains('POST /api/sessions/11/close')));
      expect(state.calls, isNot(contains('POST /api/devices/1/session')));

      await tapText(tester, 'تغيير السنجل / المالتي');
      await tapText(tester, 'مالتي');
      expect(state.findSession(11)!['rate'], 50.0);
      expect(state.findSession(11)!['playLabel'], 'مالتي');
      await tapText(tester, 'تغيير السنجل / المالتي');
      await tapText(tester, 'سنجل');
      expect(state.findSession(11)!['rate'], 25.0);
      expect(state.findSession(11)!['playLabel'], 'عادي');
      expect(state.calls.where((call) => call == 'POST /api/sessions/11/rate').length, 2);

      await tapText(tester, 'أضف مشروب');
      await tapText(tester, 'مياه معدنية');
      expect((state.findSession(11)!['items'] as List).length, 2);

      await tapText(tester, 'نقل لجهاز تاني');
      final destination = find.descendant(
        of: find.byType(SimpleDialog), matching: find.text('PS4-02'));
      await tester.ensureVisible(destination);
      await tester.tap(destination);
      await tester.pumpAndSettle();
      expect(state.findSession(11)!['deviceId'], 2);
      expect(state.devices.firstWhere((d) => d['id'] == 1)['session'], isNull);
      expect((state.findSession(11)!['items'] as List).length, 2);
      expect(state.calls, contains('POST /api/sessions/11/transfer'));

      final close = find.descendant(
        of: find.byType(SessionSheet), matching: find.byTooltip('إغلاق'));
      await tester.ensureVisible(close);
      await tester.pumpAndSettle();
      await tester.tap(close.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(SessionSheet), findsNothing);
      final movedCard = find.byKey(const ValueKey('device-card-2'));
      await tester.ensureVisible(movedCard);
      await tester.tap(movedCard.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(SessionSheet), findsOneWidget);
      expect(find.text('تغيير السنجل / المالتي'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('staff cannot pause a session', (tester) async {
    final state = FakeState();
    state.user = {
      'id': 2,
      'username': 'ahmed',
      'fullName': 'أحمد',
      'role': 'cashier',
      'active': true,
    };
    await signIn(tester, state, user: 'ahmed');
    await tapText(tester, 'تفاصيل الجلسة');
    // Staff never sees the pause control (owner-only, enforced by the server too).
    expect(find.text('إيقاف مؤقت'), findsNothing);
  });
}
