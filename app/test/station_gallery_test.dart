import 'dart:io';
import 'dart:ui' as ui;
import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fake_api.dart';

class _GalleryState extends FakeState {
  @override
  Map<String, dynamic> summary() => {...super.summary(), 'outstandingSessions':57.5,'todayTotal':1460.0};
}
void main(){
  for (final width in [390,1180,1366]) {
    testWidgets('Activity gallery at $width', (tester) async {
      final state=_GalleryState();
      state.alarms.clear();
      state.shop['name']='CyberTime  •  صالة الألعاب';
      final running = state.devices.first['session'] as Map;
      final kinds=['ps5','ps4','billiard','pingpong','racing','pc','cafe','foosball'];
      final titles=['غرفة 01','غرفة 02','بلياردو 01','بينج بونج','سباق 01','كمبيوتر 01','ترابيزة 01','بيبي فوت'];
      state.devices=[for (var i=0;i<kinds.length;i++) <String,dynamic>{
        'name':titles[i], 'type':kinds[i], 'id':i+1, 'online':true, 'isVirtual':i>1,
        'hourlyRate':[80,50,45,40,90,50,0,30][i], 'defaultMinutes':60,
        if (i==0) 'controllers':3,
        'session': i==0 ? <String,dynamic>{...running, 'playLabel':'مالتي','rate':100,'timeCharge':20.0,'remainingSeconds':1080,'total':35.0} :
          i==2 ? <String,dynamic>{...running,'id':14,'deviceId':3,'rate':45,'timeCharge':7.5,'remainingSeconds':1200,'total':22.5} : null,
      }];
      FakeApi.sharedFakeState=state;
      FlutterSecureStorage.setMockInitialValues({'cybertime-server':'https://fixture.invalid'});
      tester.view.physicalSize=Size(width.toDouble(),width==390 ? 1640 : width==1366 ? 768 : 940);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadTestFonts(tester);
      final key=GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key:key,child:CyberCafeApp(apiFactory:(origin,{token})=>FakeApi(origin,token:token))));
      await tester.pumpAndSettle();
      final context=tester.element(find.byType(ShopScreen));
      await tester.runAsync(() async {
        for(final kind in kinds) {
          await precacheImage(AssetImage('assets/stations/$kind.webp'),context).timeout(const Duration(seconds:5));
        }
      });
      await tester.enterText(find.byType(TextField).at(0),'demo-owner');
      await tester.enterText(find.byType(TextField).at(1),'not-a-real-password');
      await tester.tap(find.text('دخول'));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
      expect(find.byType(DeviceArtwork),findsNWidgets(8));
      final dest=Platform.environment['CT_PREVIEW'];
      if(dest!=null) {
        final boundary=key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(()async{
          final im=await boundary.toImage(pixelRatio:width==390?2:1.5);
          final bytes=(await im.toByteData(format:ui.ImageByteFormat.png))!;
          await File('$dest/Board-$width.png').writeAsBytes(bytes.buffer.asUint8List());
          im.dispose();
        });
      }
      final table=find.byKey(const ValueKey('device-card-7'));
      await tester.ensureVisible(table);
      await tester.tap(table);
      await tester.pumpAndSettle();
      expect(find.byType(StartSessionSheet),findsOneWidget);
      expect(find.text('بالوقت'),findsNothing);
      expect(find.text('فتح الترابيزة'),findsOneWidget);
      expect(state.calls.contains('POST /api/devices/7/session'),isFalse);
    });
  }
}
