part of '../main.dart';

class RouterScreen extends StatefulWidget {
  const RouterScreen({super.key,required this.drawer,required this.done});
  final RouterDrawer drawer;
  final VoidCallback done;
  @override
  State<RouterScreen> createState()=>_RouterScreenState();
}

class _RouterScreenState extends State<RouterScreen> {
  RouterDrawer get d=>widget.drawer;
  final pin=TextEditingController();
  Timer? clock;
  bool waiting=false, mask=false;
  String? issue;
  int ticks=0;
  @override
  void initState(){
    super.initState();
    clock=Timer.periodic(const Duration(seconds:1),(_)async{
      if(!mounted || !d.unlocked || waiting)return;
      if(ticks++%4==0 && !d.busy){
        try{await d.pulse();}catch(_){issue='راجع اتصال الأجهزة وحفظ الوردية';}
      }
      if(mounted)setState((){});
    });
  }
  @override
  void dispose(){clock?.cancel();pin.dispose();super.dispose();}
  Future<void> run(Future<void> Function() f)async{
    if(waiting)return;
    setState((){waiting=true;issue=null;});
    try{
      while(d.busy){await Future<void>.delayed(const Duration(milliseconds:100));}
      if(mounted)await f();
    }catch(e){issue=e is ApiError?e.message:'تعذّر تأكيد العملية. راجع شبكة المحل والجهاز والبيانات المحفوظة.';}
    finally{if(mounted)setState(()=>waiting=false);}
  }
  String money(int n)=>'${(n/100).toStringAsFixed(2)} ج.م';
  Future<void> choose(Map<String,dynamic> row)async{
    final id=row['id'] as int;
    final sale=d.active(id);
    if(sale==null){
      final req=await showModalBottomSheet<Map<String,dynamic>>(context:context,isScrollControlled:true,
        builder:(_)=>StartSessionSheet(canSetRate:false,device:{
          ...row,'hourlyRate':row['single']/100,
          'doubleRate':(row['double']??0)/100,'multiRate':(row['multi']??0)/100,
        }));
      if(mounted && req!=null)await run(()=>d.start(id,req));
      return;
    }
    final at=d.now;
    final total=d.cost(sale,at);
    final action=await showDialog<Object>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text("${row['name']} · ${money(total)}"),
      children:[
        if(d.link(id)!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:22),
          child:Text(d.signals[id]??'تأكد من حالة اللعب على الجهاز')),
        for(final m in d.menu.where((m)=>sale['items']['${m['id']}']!=null))
          ListTile(title:Text("${m['name']} × ${sale['items']['${m['id']}']}")),
        if(d.menu.isNotEmpty)
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'add'),child:const Text('إضافة مشروب')),
        if(row['type']=='ps4' && sale['multiAt']==null && d.rate(row,'مالتي')>d.rate(row,sale['label']) && d.remaining(sale,at)>0)
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'multi'),child:Text("مالتي من دلوقتي · ${money(row['multi'])} / ساعة")),
        Padding(padding:const EdgeInsets.all(16),child:FilledButton(
          onPressed:()=>Navigator.pop(ctx,'cash'),child:Text('تحصيل نقدي · ${money(total)}'))),
      ]));
    if(!mounted)return;
    if(action=='add'){
      final item=await showModalBottomSheet<Map<String,dynamic>>(context:context,builder:(ctx)=>SafeArea(
        child:ListView(shrinkWrap:true,children:[
          for(final m in d.menu)ListTile(enabled:d.left(m)>0,title:Text(m['name']),
            subtitle:Text('المتاح ${d.left(m)}'),trailing:Text(money(m['price'])),onTap:()=>Navigator.pop(ctx,m)),
        ])));
      if(mounted && item!=null)await run(()=>d.add(id,item));
    }
    if(action=='multi')await run(()=>d.upgrade(id));
    if(action=='cash'){
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('تأكيد التحصيل'),
        content:Text('استلمت ${money(total)}؟ اتأكد إن اللعب وقف فعلاً على الجهاز.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('استلمت'))]));
      if(mounted && yes==true)await run(()=>d.pay(id,at,total));
    }
  }
  Future<void> recover()async{
    String password='',replacement='';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,
      title:const Text('استعادة الدخول بالإنترنت'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text("${d.data['username']} · ${d.api.origin.host}"),
        const SizedBox(height:12),
        TextField(obscureText:true,onChanged:(v)=>password=v,decoration:const InputDecoration(labelText:'كلمة سر الحساب')),
        const SizedBox(height:12),
        TextField(obscureText:true,keyboardType:TextInputType.number,onChanged:(v)=>replacement=asciiDigits(v),decoration:const InputDecoration(labelText:'رمز وردية جديد من ٦ لـ ١٠ أرقام')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحقق'))]));
    if(mounted && ok==true)await run(()async{await d.recover(password,replacement);mask=false;});
  }

  Future<void> finish()async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إنهاء وضع الراوتر'),
      content:const Text('رجّع النت على شبكة المحل. هنبعت الحسابات والجلسات المفتوحة للسيرفر. لو الرد اتأخر ما تكررش التحصيل. اقفل الوردية من الورديات بعد تأكيد المزامنة.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('رجوع')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('مزامنة'))]));
    if(mounted && ok==true)await run(()async{
      await d.finish();
      if(mounted)widget.done();
    });
  }
  @override
  Widget build(BuildContext context){
    final wide=MediaQuery.sizeOf(context).width>=900;
    final colors=Theme.of(context).colorScheme;
    final locked=!d.unlocked || mask;
    return PopScope(canPop:false,child:Scaffold(appBar:AppBar(
      title:Text(locked?'دخول بدون إنترنت':'${d.data['shop']} · شبكة المحل'),
      actions:[if(!locked)TextButton(onPressed:waiting?null:()=>setState((){mask=true;issue=null;}),
          child:const Text('قفل الشاشة'))]),
      body:SafeArea(child:locked?Center(child:Padding(padding:const EdgeInsets.all(16),child:FittedBox(fit:BoxFit.scaleDown,child:SizedBox(
        width:330,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text("${d.data['shop']} · ${d.data['username']}",textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleLarge),
          const SizedBox(height:12),const Text('اتصل براوتر المحل وافتح جهاز بلايستيشن مربوط.',textAlign:TextAlign.center),
          const SizedBox(height:14),TextField(controller:pin,obscureText:true,keyboardType:TextInputType.number,
            decoration:const InputDecoration(labelText:'رمز الوردية')),
          if(issue!=null)Text(issue!,style:TextStyle(color:colors.error)),
          const SizedBox(height:16),FilledButton(onPressed:waiting?null:()=>run(()async{
            final code=asciiDigits(pin.text.trim());pin.clear();
            await d.unlock(code); mask=false;
          }),child:Text(waiting?'فحص الشبكة…':'دخول أوفلاين')),
          TextButton(onPressed:waiting?null:recover,child:const Text('استعادة الدخول بالإنترنت')),
        ]))))):Column(children:[
        Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Wrap(spacing:20,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
          Text(d.frozen?'مزامنة غير مؤكدة · أعد المحاولة':!d.reachable?'شبكة المحل غير مؤكّدة':d.now>=d.grant['until']?'انتهى وقت التشغيل المحلي':'محلي · بدون سيرفر'),
          Text('المحصّل ${money(d.collected)}'),
          OutlinedButton(onPressed:waiting?null:finish,child:const Text('مزامنة ورجوع')),
        ])),
        if(waiting)const LinearProgressIndicator(),
        if(issue!=null)Padding(padding:const EdgeInsets.all(8),child:Text(issue!,style:TextStyle(color:colors.error))),
        Expanded(child:GridView.builder(padding:const EdgeInsets.all(10),
          gridDelegate:SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:wide?250:210,mainAxisExtent:198,mainAxisSpacing:8,crossAxisSpacing:8),
          itemCount:d.devices.length,itemBuilder:(ctx,i){
            final row=d.devices[i];final id=row['id'] as int;final s=d.active(id);final t=d.now;
            final left=s==null || t>=d.grant['until']?0:d.remaining(s,t);
            final label=s==null?'متاح':left==0?'بانتظار التحصيل':s['multiAt']!=null?'مالتي':s['label']=='عادي'?'سنجل':s['label'];
            final time=s==null?'':hms(s['open']?math.max(0,t-(s['start'] as int)):left);
            return Card(margin:EdgeInsets.zero,child:InkWell(onTap:waiting || d.frozen || !d.reachable || (s==null && t>=d.grant['until'])?null:()=>choose(row),
              child:Padding(padding:const EdgeInsets.symmetric(horizontal:6,vertical:8),child:Column(children:[
                Text(row['name'],maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.bold)),
                Expanded(child:Center(child:DeviceArtwork(type:row['type'],height:68))),
                Text(label,style:TextStyle(color:colors.primary)),
                if(s!=null)FittedBox(child:Text('$time · ${money(d.cost(s,t))}',style:const TextStyle(fontWeight:FontWeight.bold))),
                if(s==null)Text(row['type']=='cafe'?'طلبات':'${money(row['single'])} / ساعة'),
                if(s!=null && d.link(id)!=null)Text(d.signals[id]??'راجع الجهاز',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11)),
              ]))));
          })),
      ]))));
  }
}
