import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';
import 'lan_link.dart';
import 'offline_queue.dart';
import 'pad_sample.dart';

typedef Row = Map<String,dynamic>;

class ShopWire {
  List<String> routes=[];
  DateTime? checked;
  Future<void> refresh({bool force=false})async{
    if(!force && checked!=null && DateTime.now().difference(checked!).inSeconds<20)return;
    routes=await LanLink.shopRoutes();
    checked=DateTime.now();
  }
  Future<String> call(Map link,{int? until})async{
    for(final r in routes){
      final src=LanLink.directSource(r,link['ip']?.toString()??'');
      if(src!=null)return LanLink.pairedLocal(link,src,unlockUntil:until);
    }
    throw const SocketException('الجهاز خارج شبكة المحل');
  }
  Future<void> require(List links,{bool fresh=false})async{
    await refresh(force:fresh);
    for(var i=0;i<links.length;i+=8){
      try{
        final running=links.skip(i).take(8).map((link)=>call(link).then((_)=>true)).toList();
        if(running.isNotEmpty && await Future.any(running.map((task)async{
          try{return await task;}catch(_){return false;}
        })))return;
        for(final f in running){try{if(await f)return;}catch(_){}}
      }catch(_){}
    }
    throw const ApiError(0,'اتصل براوتر المحل وشغّل جهاز PS4 مربوط عشان نتحقق من الشبكة.');
  }
}

class RouterDrawer {
  static const key='ct-router-drawer-1';
  static const vault=FlutterSecureStorage();
  final ShopWire wire;
  ShopApi api;
  Row data;
  RouterDrawer(this.api,this.data,this.wire);
  bool _busy=false, unlocked=false;
  final Map<int,String> signals={};
  final Map<int,String> previous={};
  final Set<int> locked={};
  bool reachable=false;
  bool get busy=>_busy;
  bool get frozen=>data['sending']==true;
  int get now=>DateTime.now().millisecondsSinceEpoch~/1000+(data['offset'] as int);
  Row get grant=>data['grant'];
  List get links=>data['links'];
  List<Row> get sales=>(data['sales'] as List).cast<Row>();
  List<Row> get devices=>(grant['devices'] as List).cast<Row>();
  List<Row> get menu=>(grant['menu'] as List).cast<Row>();
  Row? active(int id)=>sales.where((s)=>s['deviceId']==id && s['paidAt']==null).singleOrNull;
  Row device(int id)=>devices.firstWhere((d)=>d['id']==id);
  Row? link(int id)=>links.cast<Row>().where((l)=>l['id']==id).singleOrNull;
  int get collected=>sales.where((s)=>s['paidAt']!=null).fold<int>(0,(v,s)=>v+(s['total'] as int));
  static Future<RouterDrawer?> load({ShopWire? wire})async{
    final raw=await vault.read(key:key);
    if(raw==null)return null;
    final d=jsonDecode(raw) as Row;
    final api=ShopApi(ShopApi.parseOrigin(d['origin'],allowLocalHttp:true),token:d['token']);
    if(d['grant']?['ticket']==null || d['sales'] is! List || d['links'] is! List || d['pin'] is! String)throw const FormatException('راجع بيانات الوردية');
    return RouterDrawer(api,d,wire??ShopWire());
  }
  static Future<RouterDrawer> prepare(ShopApi api,Map profile,String pin,{ShopWire? transport})async{
    if(await vault.read(key:key)!=null)throw const ApiError(409,'فيه وردية محفوظة على الجهاز.');
    if(!RegExp(r'^[0-9]{6,10}$').hasMatch(pin))throw const ApiError(400,'اكتب رمز من ٦ لـ ١٠ أرقام');
    final wire=transport??ShopWire();
    final paired=await api.request('/api/relay/devices') as List;
    await wire.require(paired,fresh:true);
    final shop=profile['shop']['id'],user=profile['user']['id'];
    final recovery='ct-router-prep:${api.origin}:$shop:$user';
    final ticket=await vault.read(key:recovery)??OfflineQueue().newRequestId();
    await vault.write(key:recovery,value:ticket);
    final res=await api.request('/api/router/begin',body:{'ticket':ticket});
    if(res['shopId']!=shop || res['grant']['userId']!=user || res['grant']['ticket']!=ticket)
      throw const ApiError(409,'الحساب أو المحل مختلف');
    final d=RouterDrawer(api,{'token':api.token,'origin':api.origin.toString(),
      'pin':pin,'shopId':shop,'shop':profile['shop']['name'],'username':profile['user']['username'],
      'grant':res['grant'],'links':res['links'],'sales':[],
      'offset':(res['now'] as int)-DateTime.now().millisecondsSinceEpoch~/1000,
      'last':res['now'],'recovery':recovery},wire);
    await d._save(d.data);
    return d;
  }
  Future<void> _save(Row d)async{
    await vault.write(key:key,value:jsonEncode(d));
    data=d;
  }
  Future<void> _one(Future<void> Function() fn)async{
    if(_busy)throw const ApiError(409,'استنى العملية الحالية');
    _busy=true;
    try{await fn();}finally{_busy=false;}
  }
  Future<void> unlock(String pin)=>_one(()async{
    unlocked=false;
    if(now<(data['retry']??0))throw const ApiError(403,'استنى دقيقة قبل إعادة المحاولة');
    if(pin!=data['pin']){
      final bad=(data['bad']??0)+1;
      await _save({...data,'bad':bad,'retry':bad>=5?now+60:0});
      throw const ApiError(403,'رمز الوردية غير صحيح');
    }
    await wire.require(links,fresh:true);
    await _save({...data,'bad':0,'retry':0});
    unlocked=reachable=true;
  });
  Future<void> recover(String password,String pin)=>_one(()async{
    if(password.isEmpty || !RegExp(r'^[0-9]{6,10}$').hasMatch(pin))throw const ApiError(400,'راجع كلمة السر والرمز');
    await wire.require(links,fresh:true);
    final res=await ShopApi(api.origin).request('/api/auth/login',body:{
      'username':data['username'],'password':password});
    if(res['shop']?['id']!=data['shopId'] || res['user']?['id']!=grant['userId'] || res['token'] is! String)
      throw const ApiError(403,'راجع حساب الوردية');
    await _save({...data,'pin':pin,'token':res['token'],'bad':0,'retry':0});
    api=ShopApi(api.origin,token:res['token']);
    unlocked=reachable=true;
  });
  Future<void> _check(int? id,{bool settle=false})async{
    if(!unlocked || frozen)throw const ApiError(409,'افتح الوردية أو راجع المزامنة');
    if(now<data['last'] || (!settle && now>=grant['until']))throw const ApiError(409,'راجع ساعة الجهاز أو زامن الوردية');
    final l=id==null?null:link(id);
    try{await wire.require(l==null?links:[l]);reachable=true;}
    catch(_){reachable=false;rethrow;}
  }
  int rate(Row d,String label)=>switch(label){
    'عادي'=>d['single'],'زوجي'=>d['double']??0,'مالتي'=>d['multi']??0,_=>0};
  int remaining(Row s,int at)=>math.max(0,(s['minutes'] as int)*60+(s['start'] as int)-at);
  int cost(Row s,int at){
    final d=device(s['deviceId']);
    final start=s['start'] as int;
    final end=math.min(grant['until'] as int,math.min((s['paidAt']??at) as int,start+60*(s['minutes'] as int)));
    final change=math.min((s['multiAt']??end) as int,end);
    int charge(int secs,int price)=>(math.max(0,secs)*price+1800)~/3600;
    var total=charge(change-start,rate(d,s['label']))+charge(end-change,rate(d,'مالتي'));
    for(final item in menu){
      total+=(item['price'] as int)*((s['items']['${item['id']}']??0) as int);
    }
    return total;
  }
  int left(Row item)=> (item['stock'] as int)-sales.fold<int>(0,(n,s)=>n+((s['items']['${item['id']}']??0) as int));
  Future<void> _replace(Row? old,Row value)async{
    final rows=[...sales];
    if(old==null){rows.add(value);}else{rows[rows.indexOf(old)]=value;}
    await _save({...data,'sales':rows,'last':now});
  }
  Future<void> start(int id,Row choice)=>_one(()async{
    await _check(id);
    final d=device(id);
    final open=choice['openTime']==true;
    final minutes=open?1440:choice['minutes'] as int;
    final label=choice['playLabel'] as String;
    if(active(id)!=null || sales.length>=1000 || now>=grant['until'] ||
      (d['type']!='cafe' && rate(d,label)<=0) || minutes<1 || (!open && minutes>600))
      throw const ApiError(409,'راجع الوقت والسعر أو زامن الوردية');
    locked.remove(id);
    final sale=<String,dynamic>{'deviceId':id,'start':now,'minutes':minutes,'open':open,
      'label':label,'items':<String,dynamic>{},'total':0};
    await _replace(null,sale);
    await _drive(sale);
  });
  Future<void> add(int id,Row item)=>_one(()async{
    await _check(id);
    final s=active(id)!;
    if(left(item)<=0)throw const ApiError(409,'المخزون خلص');
    final k='${item['id']}';
    await _replace(s,{...s,'items':{...s['items'],k:(s['items'][k]??0)+1}});
  });
  Future<void> upgrade(int id)=>_one(()async{
    await _check(id);
    await _multi(active(id)!);
  });
  Future<void> _multi(Row s)async{
    final d=device(s['deviceId']);
    if(s['multiAt']==null && rate(d,'مالتي')>rate(d,s['label']) && remaining(s,now)>0 && now>=data['last'] && now<grant['until']){
      await _replace(s,{...s,'multiAt':now});
    }
  }
  Future<void> _drive(Row s,{List<Row>? upgrades})async{
    final id=s['deviceId'] as int,l=link(id);
    if(l==null)return;
    final at=now;
    final stop=remaining(s,at)==0 || at>=grant['until'] || at<data['last'];
    if(stop && locked.contains(id))return;
    try{
      final ttl=math.min(15,math.min(remaining(s,at),(grant['until'] as int)-at));
      final state=await wire.call(l,until:stop?0:DateTime.now().millisecondsSinceEpoch~/1000+ttl);
      final before=previous[id];previous[id]=state;
      final good=before!=null && state.isNotEmpty && state!=before && state.contains(stop?'locked=1':'locked=0');
      signals[id]=good?(stop?'القفل مؤكّد':'اللعب مؤكّد'):'بانتظار تأكيد البلجن';
      if(stop && good)locked.add(id);
      if(!stop && PadSample.read(before,state)?.ready==true)upgrades?.add(s);
    }catch(_){signals[id]='الاتصال بالجهاز غير مؤكّد';previous.remove(id);}
  }
  Future<void> pulse()=>_one(()async{
    if(frozen || !unlocked)return;
    try{await wire.require(links);reachable=true;}catch(_){
      reachable=false;signals.clear();previous.clear();return;
    }
    final upgrades=<Row>[];
    final active=sales.where((s)=>s['paidAt']==null).toList();
    for(var i=0;i<active.length;i+=8){
      await Future.wait(active.skip(i).take(8).map((s)=>_drive(s,upgrades:upgrades)));
    }
    for(final s in upgrades){await _multi(s);}
  });
  Future<void> pay(int id,int quotedAt,int amount)=>_one(()async{
    await _check(id,settle:true);
    final s=active(id)!;
    if(quotedAt<s['start'] || now<quotedAt || now-quotedAt>60 || cost(s,quotedAt)!=amount)
      throw const ApiError(409,'راجع المبلغ من جديد');
    final l=link(id);
    if(l!=null)await wire.call(l,until:0);
    await _replace(s,{...s,'paidAt':math.min(grant['until'] as int,quotedAt),'total':amount});
    signals.remove(id);previous.remove(id);locked.remove(id);
  });
  Future<void> finish()=>_one(()async{
    if(!unlocked)throw const ApiError(403,'افتح الوردية الأول');
    await wire.require(links,fresh:true);
    if(!frozen){
      if(!await api.health())throw const ApiError(0,'السيرفر غير متاح. كمّل على الراوتر لحد رجوع الاتصال.');
      if(sales.any((s)=>s['paidAt']==null && (remaining(s,now)<30 || now>=grant['until'])))
        throw const ApiError(409,'حصّل الجلسات المنتهية أو اللي فاضل لها أقل من نص دقيقة');
      await _save({...data,'sending':true});
    }
    try{
      final result=await api.request('/api/router/finish',body:{
        'ticket':grant['ticket'],'shiftId':grant['shiftId'],'sales':sales,
      },timeout:const Duration(seconds:30));
      if(result['ok']!=true || result['ticket']!=grant['ticket'])throw const ApiError(0,'التسليم غير مؤكد. أعد المزامنة.');
    }on ApiError catch(e){
      if(e.status==409 && e.code!='request_conflict')await _save({...data,'sending':false});
      rethrow;
    }
    await vault.delete(key:data['recovery']);
    await vault.delete(key:key);
    unlocked=false;
  });
}
