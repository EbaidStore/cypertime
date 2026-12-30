import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final open in [false, true]) {
    testWidgets('cashier selects priced multi, open=$open', (tester) async {
      tester.view.physicalSize = const Size(320, 620);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Map? result;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Scaffold(
          body: TextButton(onPressed: () async {
            result = await showModalBottomSheet<Map>(context: ctx,
                isScrollControlled: true, builder: (_) => const StartSessionSheet(
                    canSetRate: false, device: {'name':'PS','type':'ps5',
                      'online': true,'hourlyRate':50,'multiRate':80}));
          }, child: const Text('start'))))));
      Future<void> tap(String text) async {
        final f = find.text(text);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }
      await tap('start');
      if (open) await tap('وقت مفتوح');
      await tap('مالتي · 80');
      await tap(open ? 'ابدأ وقت مفتوح' : 'ابدأ الجلسة');
      expect(result, {'playLabel': 'مالتي', if(open) 'openTime':true else 'minutes':60});
    });
  }
  testWidgets('owner sees missing price and offline console separately', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: StartSessionSheet(
      device: {'name':'Room 4','type':'ps4','hourlyRate':50,'online':false}))));
    expect(find.text('سنجل · 50'), findsOneWidget);
    expect(find.textContaining('مش مؤكّد'), findsOneWidget);
    final disabled = find.widgetWithText(ActionChip, 'مالتي · غير مسعّر');
    expect(tester.widget<ActionChip>(disabled).onPressed, isNull);
    expect(tester.getTopLeft(find.byType(TextField).last).dy,
        greaterThan(tester.getBottomLeft(disabled).dy + 10));
  });
}
