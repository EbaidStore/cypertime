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

Future<void> signIn(WidgetTester tester, FakeState state, {String user = 'demo-owner'}) async {
  FakeApi.sharedFakeState = state;
  await loadTestFonts(tester);
  tester.view.physicalSize = const Size(390, 844);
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

    await tapText(tester, 'ابدأ جلسة');
    expect(find.text('بداية جلسة · PS4-02'), findsOneWidget);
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
