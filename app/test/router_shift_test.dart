import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/router_drawer.dart';
import 'package:cybertime_app/core/lan_link.dart';
import 'package:cybertime_app/main.dart';
import 'package:flutter/material.dart' hide Row;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class TestWire extends ShopWire{
  bool ok=true;
  final sent=<int>[];
  @override Future<void> refresh({bool force=false})async{}
  @override Future<String> call(Map link,{int? until})async{
    if(!ok)throw const ApiError(0,'wrong wifi');
    if(until!=null)sent.add(until);
    return 'cmd=0 locked=0 panel_on=0 t=20';
  }
}
class TestShop extends ShopApi{
  TestShop():super(Uri.parse('https://fixture.invalid'),token:'test');
  final calls=<String>[];
  final links=[{'id':7,'ip':'192.168.1.3'}];
  bool fail=true;
  @override Future<dynamic> request(String path,{Row? body,String? method,Duration timeout=const Duration(seconds:10)})async{
    calls.add(path);
    final now=DateTime.now().millisecondsSinceEpoch~/1000;
    if(path=='/api/health')return {'ok':true,'service':'cybercafe','dbOk':true};
    if(path=='/api/relay/devices')return links;
    if(path=='/api/router/begin')return {'grant':{'userId':2,'ticket':body!['ticket'],'shiftId':4,'since':now,'until':now+43200,
        'menu':[{'id':3,'stock':1,'price':1500,'name':'مياه'}],
        'devices':[{'id':7,'type':'ps4','single':5000,'multi':9000,'name':'PS'}]},
        'now':now,'links':links,'shopId':1};
    if(path=='/api/router/finish'){
      if(fail)throw const ApiError(0,'lost');
      return {'ticket':body!['ticket'],'ok':true};
    }
    throw Exception(path);
  }
}
void main(){
  const me={'shop':{'id':1,'name':'Shop'},'user':{'id':2,'username':'a'}};
  setUp(()=>FlutterSecureStorage.setMockInitialValues({'cybertime-server':'https://fixture.invalid'}));
  test('route must be physical local subnet, not cellular, loopback or a public target',(){
    const r='192.168.1.40|24|192.168.1.1';
    expect(LanLink.directSource(r,'192.168.1.31'),'192.168.1.40');
    for(final bad in ['10.0.0.7','127.0.0.1','192.168.1.40','192.168.1.1','8.8.8.8','192.168.2.8']){
      expect(LanLink.directSource(r,bad),isNull);
    }
  });
  test('no internet calls during offline unlock, sale, cash and restart',()async{
    final w=TestWire(),a=TestShop();
    final d=await RouterDrawer.prepare(a,me,'123456',transport:w);
    a.calls.clear();
    await expectLater(d.unlock('111111'),throwsA(isA<ApiError>()));
    w.ok=false;
    await expectLater(d.unlock('123456'),throwsA(isA<ApiError>()));
    w.ok=true;await d.unlock('123456');
    await d.start(7,{'minutes':60,'playLabel':'عادي'});
    await expectLater(d.start(7,{'minutes':60,'playLabel':'عادي'}),throwsA(isA<ApiError>()));
    expect(w.sent.single,greaterThan(0));
    w.ok=false;
    await expectLater(d.add(7,d.menu.first),throwsA(isA<ApiError>()));
    expect(d.left(d.menu.first),1);
    w.ok=true;await d.add(7,d.menu.first);
    await expectLater(d.add(7,d.menu.first),throwsA(isA<ApiError>()));
    final s=d.active(7)!;
    expect(d.cost({...s,'multiAt':s['start']+1800},s['start']+3600),8500);
    final time=d.now;
    await d.pay(7,time,d.cost(s,time));
    expect(w.sent.last,0);expect(a.calls,isEmpty);
    final restored=(await RouterDrawer.load(wire:w))!;
    expect(restored.unlocked,false);
    await restored.unlock('123456');expect(restored.collected,greaterThanOrEqualTo(1500));
    expect(restored.active(7),isNull);
    await expectLater(d.finish(),throwsA(isA<ApiError>()));
    expect(d.frozen,isTrue);
    await expectLater(d.start(7,{'minutes':60,'playLabel':'عادي'}),throwsA(isA<ApiError>()));
    a.fail=false;await d.finish();
    expect(await RouterDrawer.load(),isNull);
  });
  test('wrong shop network prevents preparation',()async{
    final a=TestShop();
    await expectLater(RouterDrawer.prepare(a,me,'654321',transport:TestWire()..ok=false),throwsA(isA<ApiError>()));
    expect(a.calls,['/api/relay/devices']);
    expect(await RouterDrawer.load(),isNull);
  });
  for(final size in [const Size(320,568),const Size(390,844),const Size(1366,768)]){
    testWidgets('compact login, connection choices hidden at $size',(t)async{
      t.view.physicalSize=size;t.view.devicePixelRatio=1;
      addTearDown(t.view.resetPhysicalSize);addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(const CyberCafeApp());await t.pumpAndSettle();
      expect(find.text('دخول').hitTestable(),findsOneWidget);
      expect(find.byType(SingleChildScrollView),findsNothing);
      expect(find.byType(ChoiceChip),findsNothing);
      await t.tap(find.text('إعداد الاتصال'));await t.pumpAndSettle();
      expect(find.text('شبكة المحل'),findsOneWidget);
      expect(t.takeException(),isNull);
    });
  }
}
