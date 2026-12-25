import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

Future<void> openStock(WidgetTester tester, FakeState state) async {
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
  await tester.tap(find.text('دخول'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('المشروبات'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({'cybertime-server': 'https://fixture.invalid'}));

  testWidgets('adding an item saves to the server and survives reopening', (
    tester,
  ) async {
    final state = FakeState();
    await openStock(tester, state);
    await tester.tap(find.text('إضافة صنف'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'عصير مانجا');
    await tester.enterText(find.byType(TextField).at(1), '12.5');
    await tester.enterText(find.byType(TextField).at(2), '18');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(state.menu.any((m) => m['name'] == 'عصير مانجا'), isTrue);
    expect(find.text('عصير مانجا'), findsOneWidget);

    Navigator.of(tester.element(find.text('المخزون'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('المشروبات'));
    await tester.pumpAndSettle();
    expect(find.text('عصير مانجا'), findsOneWidget);
  });

  testWidgets('empty name is refused with an Arabic message', (tester) async {
    final state = FakeState();
    await openStock(tester, state);
    await tester.tap(find.text('إضافة صنف'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '9');
    await tester.enterText(find.byType(TextField).at(2), '3');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('اكتب اسم الصنف'), findsOneWidget);
    expect(state.menu.length, 4);
  });

  testWidgets('non numeric price and quantity are refused', (tester) async {
    final state = FakeState();
    await openStock(tester, state);
    await tester.tap(find.text('إضافة صنف'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'عصير');
    await tester.enterText(find.byType(TextField).at(1), 'مجانًا');
    await tester.enterText(find.byType(TextField).at(2), '5');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('السعر لازم يكون رقم أكبر من صفر'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '7');
    await tester.enterText(find.byType(TextField).at(2), 'خمسة');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('الكمية لازم تكون رقم صحيح صفر أو أكتر'), findsOneWidget);
    expect(state.menu.length, 4);
  });

  testWidgets('editing a row sends the new price and quantity', (tester) async {
    final state = FakeState();
    await openStock(tester, state);
    await tester.tap(find.byTooltip('خيارات').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعديل السعر والكمية'));
    await tester.pumpAndSettle();
    expect(find.text('تعديل الصنف'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), '17.5');
    await tester.enterText(find.byType(TextField).at(2), '6');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    final item = state.menu.firstWhere((m) => m['name'] == 'بيبسي');
    expect(item['price'], 17.5);
    expect(item['stock'], 6);
    expect(find.text('المخزون: 6'), findsOneWidget);
  });

  testWidgets('arabic digits are accepted', (tester) async {
    final state = FakeState();
    await openStock(tester, state);
    await tester.tap(find.text('إضافة صنف'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'نسكافيه');
    await tester.enterText(find.byType(TextField).at(1), '٢٠');
    await tester.enterText(find.byType(TextField).at(2), '٧');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    final item = state.menu.firstWhere((m) => m['name'] == 'نسكافيه');
    expect(item['price'], 20);
    expect(item['stock'], 7);
  });
}
