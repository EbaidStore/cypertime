import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

Future<void> tapText(WidgetTester tester, String label) async {
  final finder = find.text(label);
  // Lazy lists only build visible rows: scroll until the row exists before tapping.
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).last);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> openSettings(WidgetTester tester, FakeState state) async {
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
  await tester.enterText(find.byType(TextField).at(0), 'demo-owner');
  await tester.enterText(find.byType(TextField).at(1), 'not-a-real-password');
  await tapText(tester, 'دخول');
  await tapText(tester, 'الإعدادات');
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'}));

  testWidgets('adding a staff user posts to the server', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'الموظفين وكود الانضمام');
    expect(find.text('K7QP24'), findsOneWidget);
    await tapText(tester, 'موظف جديد');
    await tester.enterText(find.byType(TextField).at(0), 'محمد');
    await tester.enterText(find.byType(TextField).at(1), 'mohamed');
    await tester.enterText(find.byType(TextField).at(2), 'pass1234');
    await tapText(tester, 'حفظ');
    expect(state.users.any((u) => u['username'] == 'mohamed'), isTrue);
    expect(find.text('محمد'), findsOneWidget);
  });

  testWidgets('regenerating the join code changes it', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'الموظفين وكود الانضمام');
    await tapText(tester, 'تغيير الكود');
    await tapText(tester, 'غيّر الكود');
    expect(state.code, isNot('K7QP24'));
    expect(find.text(state.code), findsOneWidget);
  });

  testWidgets('shop settings are saved', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'إعدادات المحل');
    await tester.enterText(find.byType(TextField).at(0), 'سيبر تايم ٢');
    await tester.enterText(find.byType(TextField).at(1), '45');
    await tapText(tester, 'حفظ الإعدادات');
    expect(state.settings['shopName'], 'سيبر تايم ٢');
    expect(state.settings['defaultMinutes'], 45);
  });

  testWidgets('adding a device from the management screen', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'إدارة الأجهزة');
    await tapText(tester, 'إضافة جهاز يدوي');
    await tester.enterText(find.byType(TextField).at(0), 'PS5-01');
    await tester.enterText(find.byType(TextField).at(1), '40');
    await tapText(tester, 'حفظ');
    expect(state.devices.any((d) => d['name'] == 'PS5-01'), isTrue);
  });

  testWidgets('alarms can be acknowledged', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'الإنذارات');
    expect(find.text('الجهاز مش بيرد على الشبكة'), findsOneWidget);
    await tapText(tester, 'تم الاطلاع');
    expect(state.alarms, isEmpty);
    expect(find.text('مفيش إنذارات مفتوحة'), findsOneWidget);
  });

  testWidgets('a code renews the subscription', (tester) async {
    final state = FakeState();
    await openSettings(tester, state);
    await tapText(tester, 'الاشتراك');
    await tester.enterText(find.byType(TextField).first, 'CYB-AAAA-BBBB-CCCC-DDDD');
    await tapText(tester, 'فعّل الكود');
    expect(state.shop['daysLeft'], 90);
  });

  testWidgets('staff cannot open the owner screens', (tester) async {
    final state = FakeState();
    state.user = {
      'id': 2,
      'username': 'ahmed',
      'fullName': 'أحمد',
      'role': 'cashier',
      'active': true,
    };
    FakeApi.sharedFakeState = state;
    await loadTestFonts(tester);
    await tester.pumpWidget(
      CyberCafeApp(
        apiFactory: (origin, {token}) => FakeApi(origin, token: token),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'ahmed');
    await tester.enterText(find.byType(TextField).at(1), 'not-a-real-password');
    await tapText(tester, 'دخول');
    await tapText(tester, 'الإعدادات');
    expect(find.text('الموظفين وكود الانضمام'), findsNothing);
    expect(find.text('إدارة الأجهزة'), findsNothing);
    expect(find.text('الاشتراك'), findsOneWidget);
  });
}
