from PIL import Image, ImageDraw, ImageFont
from pathlib import Path
base=Path(__file__).parent
navy='#162238'; blue='#2864e6'; bg='#ecf1f8'; ink='#162338'; muted='#67788d'; line='#d8e1ed'; green='#0f9f73'; red='#dc4b4f'; amber='#b77914'; white='#ffffff'
font_path='/usr/share/fonts/truetype/dejavu/DejaVuSans{}.ttf'
def font(n=17,b=False,mono=False):
 return ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf' if mono else font_path.format('-Bold' if b else ''),n)
def canvas(w,h):
 global im,d
 im=Image.new('RGB',(w,h),bg);d=ImageDraw.Draw(im)
def rect(x,y,w,h,fill=white,r=10,outline=None,width=1):
 d.rounded_rectangle((x,y,x+w,y+h),radius=r,fill=fill,outline=outline,width=width)
def tx(x,y,s,size=16,color=ink,b=False,a='rm',mono=False):
 ar=any('\u0600'<=c<='\u06ff' for c in s)
 d.text((x,y),s,font=font(size,b,mono),fill=color,anchor=a,direction='rtl' if ar else 'ltr')
def btn(x,y,w,h,s,primary=False,dark=False):
 rect(x,y,w,h,blue if primary else '#263953' if dark else white,8,None if primary else '#36506a' if dark else line)
 tx(x+w/2,y+h/2,s,14,white if primary or dark else ink,True,'mm')
def chip(x,y,w,s,color,fill):
 rect(x,y,w,27,fill,13);d.ellipse((x+9,y+10,x+16,y+17),fill=color);tx(x+w-8,y+13,s,12,color,True)
def header(w,title,subtitle,buttons):
 rect(12,12,w-24,64,navy,10)
 rect(w-63,24,38,38,blue,10);tx(w-44,43,'CT',18,white,True,'mm')
 tx(w-75,32,title,21,white,True);tx(w-75,54,subtitle,12,'#b8c9df')
 x=24
 for label,width,primary in buttons:
  btn(x,25,width,37,label,primary,not primary);x+=width+8
def stat(x,y,w,label,n,color):
 rect(x,y,w,67,white,10,line);tx(x+w-16,y+33,label,15,muted,True);tx(x+22,y+33,n,27,color,True,'lm')
def footer(w,h,label):tx(w-14,h-14,label,12,muted);tx(14,h-14,'CyberTime | معاينة تصميمية · بيانات افتراضية',12,muted,a='lm')
def cashier():
 w,h=1366,768;canvas(w,h)
 header(w,'CyberTime','إدارة الصالة · مدير المحل',[('السيرفر',87,False),('خروج',74,False),('الفواتير',91,False),('مصروف',83,False),('إنهاء الوردية',128,True)])
 tx(660,43,'● متصل بالسيرفر',14,'#80e2b7',True,'mm');tx(855,43,'وردية #12 · كاشير',15,'#bed0e8',False,'mm')
 gap=10;sw=(w-24-gap*3)//4
 for i,(label,n,col) in enumerate([('غير متصل','2',red),('جلسات مفتوحة','3',blue),('متاح الآن','3',green),('كل الأجهزة','8',navy)]):stat(12+i*(sw+gap),86,sw,label,n,col)
 tx(w-16,182,'أجهزة المحل (8)',18,ink,True)
 for x,ww,t in [(1039,160,'بحث بالاسم أو النوع'),(905,124,'كل الأنواع ▾'),(776,119,'كل الحالات ▾')]:
  rect(x,163,ww,39,white,8,line);tx(x+ww-11,182,t,13,muted)
 btn(12,163,110,39,'تحديث F5');btn(130,163,110,39,'الإدارة');btn(248,163,137,39,'ربط الأجهزة',True)
 # Left detail panel with timer and actions
 x,y,pw=12,214,366;rect(x,y,pw,514,white,13,line)
 tx(x+pw-16,y+22,'الجهاز المحدد',12,muted)
 tx(x+pw-16,y+52,'PS4-01',24,navy,True);tx(x+pw-16,y+80,'بلايستيشن 4  ·  25 ج.م / ساعة',14,muted)
 rect(x+16,y+98,pw-32,86,'#ecf4ff',11,'#dce9ff');tx(x+pw/2,y+117,'الوقت المتبقي',12,muted,a='mm');tx(x+pw/2,y+155,'00:38:24',35,blue,True,'mm',True)
 rect(x+16,y+194,pw-32,45,'#f6f8fc',8);tx(x+pw-28,y+216,'إجمالي الحساب',15,ink,True);tx(x+28,y+216,'19.50 ج.م',18,blue,True,'lm')
 btn(x+16,y+250,pw-32,36,'إعداد اتصال الجهاز');btn(x+16,y+294,pw-32,38,'إنهاء وتحصيل F8',True)
 tx(x+pw-16,y+355,'تمديد سريع',15,ink,True)
 for i,t in enumerate(['+60 د','+30 د','+15 د']):btn(x+16+i*113,y+373,108,34,t)
 btn(x+16,y+415,164,35,'استكمال');btn(x+186,y+415,164,35,'إيقاف مؤقت')
 for i,t in enumerate(['نمط اللعب','دمج','نقل']):btn(x+16+i*113,y+457,108,35,t)
 # Device board
 cards=[('PS4-01','بلايستيشن 4','شغال','00:38:24','19.50 ج.م',blue,'#e1ecff',True),('PS4-02','بلايستيشن 4','متاح','جاهز للبدء','25 ج.م / ساعة',green,'#e4f7ee',False),('PS4-03','بلايستيشن 4','متاح','جاهز للبدء','25 ج.م / ساعة',green,'#e4f7ee',False),('PS4-04','بلايستيشن 4','غير متصل','ربط الجهاز','25 ج.م / ساعة',red,'#fce8eb',False),('PS5-01','بلايستيشن 5','شغال','01:12:09','68.00 ج.م',blue,'#e1ecff',False),('PS5-02','بلايستيشن 5','متوقف','00:24:15','36.00 ج.م',amber,'#fff1d7',False),('PC-01','كمبيوتر','متاح','جاهز للبدء','20 ج.م / ساعة',green,'#e4f7ee',False),('PC-02','كمبيوتر','غير متصل','ربط الجهاز','20 ج.م / ساعة',red,'#fce8eb',False)]
 cw=229;ch=176;start=390
 for i,(name,kind,state,timer,price,col,fill,sel) in enumerate(cards):
  xx=w-13-cw-(i%4)*(cw+12);yy=214+(i//4)*(ch+12)
  rect(xx+1,yy+3,cw-2,ch,'#dce4ef',12);rect(xx,yy,cw,ch,'#f0f6ff' if sel else white,12,blue if sel else line,2 if sel else 1)
  chip(xx+13,yy+13,105,state,col,fill);tx(xx+cw-13,yy+26,'يدوي' if name.startswith('PC') else 'غير مربوط' if col==red else 'مربوط',12,muted)
  tx(xx+cw-14,yy+63,name,20,ink,True);tx(xx+cw-14,yy+91,kind,13,muted)
  tx(xx+cw/2,yy+123,timer,26 if ':' in timer else 15,col if ':' not in timer else ink,True,'mm',':' in timer)
  tx(xx+cw-14,yy+157,price,14,col,True)
 # Helpful actual state legend and Cafe list under cards
 rect(390,600,963,128,white,12,line);tx(1336,623,'طلبات الجلسة المحددة',16,ink,True);tx(407,623,'F4 اختيار صنف',12,muted,a='lm')
 rect(405,640,933,32,'#f2f6fb',6);tx(1320,655,'الصنف',13,muted,True);tx(920,655,'الكمية',13,muted,True);tx(710,655,'الإجمالي',13,muted,True)
 tx(1320,695,'بيبسي',15,ink,True);tx(920,695,'1',15,ink);tx(710,695,'10.00 ج.م',15,blue,True);btn(405,678,110,35,'إضافة صنف',True)
 footer(w,h,'تم تحديث حالة الأجهزة الآن')
 im.save(base/'cashier.png')
def link():
 w,h=1366,830;canvas(w,h);header(w,'مركز ربط الأجهزة','تهيئة الجهاز واختبار الاتصال',[('رجوع للكاشير',142,False),('تحديث',90,False),('بحث في الشبكة',146,False),('إضافة جهاز +',140,True)])
 rect(889,88,465,699,white,12,line);tx(1338,114,'أجهزة البلايستيشن',19,ink,True);rect(902,139,438,39,'#f2f6fb',6)
 for xx,t in [(1328,'الجهاز'),(1193,'حالة الربط'),(1037,'عنوان الشبكة')]:tx(xx,158,t,14,muted,True)
 for i,(n,st,ip,col) in enumerate([('PS4-01','انتظار نبضة','192.168.1.21',amber),('PS4-02','نبضة متاحة','192.168.1.22',green),('PS4-03','غير مربوط','—',red),('PS4-04','يدوي','—',muted),('PS5-01','غير مربوط','—',red)]):
  yy=186+i*62;rect(902,yy,438,53,'#e9f1ff' if i==0 else white,6);tx(1327,yy+26,n,15,ink,True);tx(1195,yy+26,st,14,col,True);tx(1037,yy+26,ip,13,muted)
 x,y,pw=12,88,865;rect(x,y,pw,699,white,12,line);tx(858,115,'PS4-01 | PS4',23,navy,True);chip(28,104,130,'انتظار نبضة',amber,'#fff1d7');tx(858,143,'السيرفر: http://192.168.1.10:5082',13,muted)
 def section(y,text):d.line((29,y,860,y),fill=line,width=1);tx(858,y+19,text,15,blue,True)
 section(160,'بيانات الاتصال')
 for xx,ww,t in [(638,216,'192.168.1.21'),(521,105,'34288'),(280,229,'••••••••••••••••')]:rect(xx,192,ww,40,'#fafbfd',7,line);tx(xx+ww-10,212,t,15,ink)
 btn(29,192,238,40,'حفظ بيانات الربط',True)
 section(246,'ملف البايلود الخاص بك')
 rect(414,279,440,55,'#f4f8ff',8,line);rect(801,290,42,33,'#e2ecff',6);tx(822,307,'ELF',14,blue,True,'mm');tx(785,296,'playtime_guard.elf',16,ink,True);tx(785,318,'ملف يختاره المدير • تحقق SHA-256',12,muted)
 btn(242,286,160,39,'اختيار ELF');btn(29,286,200,39,'رفع وفحص الملف',True);tx(858,351,'رفع الملف لا يعني تشغيله على الجهاز.',12,muted)
 section(367,'إعداد الاتصال وفحص الحالة')
 btn(580,400,274,38,'تهيئة الربط',True);btn(303,400,265,38,'فحص شامل');btn(29,400,262,38,'فك الربط')
 checks=[('FTP · 2121','✓ خدمة النقل متاحة',green,'#e9f8ef'),('البايلود HTTP','✓ بروتوكول متوافق',green,'#e9f8ef'),('التوكن','✓ رد محمي مؤكد',green,'#e9f8ef'),('نبضات الاتصال','● في انتظار رد الجهاز',amber,'#fff3df')]
 for i,(name,msg,col,fill) in enumerate(checks):
  yy=448+i*44;rect(29,yy,825,38,fill,7);tx(840,yy+19,name,14,ink,True);tx(43,yy+19,msg,13,col,True,'lm')
 rect(29,630,825,142,'#f2f5f9',8);tx(837,651,'سجل الاختبار — مثال توضيحي',15,ink,True)
 for i,t in enumerate(['10:02:05  —  تم تأكيد تطابق SHA-256','10:02:09  —  تم قبول إعداد الربط','10:02:10  —  انتظار وصول نبضة حقيقية']):tx(837,680+i*30,t,13,muted)
 footer(w,h,'الرفع والتشغيل والاتصال مراحل منفصلة');im.save(base/'link.png')
def mobile():
 w,h=1040,850;canvas(w,h)
 for x,owner in [(565,True),(103,False)]:
  yy=22;pw=372;ph=757;rect(x,yy,pw,ph,navy,34);rect(x+6,yy+6,pw-12,ph-12,bg,29)
  rect(x+6,yy+6,pw-12,118,navy,25);tx(x+25,yy+23,'10:02',13,white,a='lm');tx(x+pw-26,yy+23,'● ▰',13,white)
  tx(x+pw-24,yy+63,'CyberTime',23,white,True);tx(x+pw-24,yy+94,'مدير المحل · متصل' if owner else 'إدارة المنصة والاشتراكات',14,'#9cdcc7' if owner else '#c3d3e9')
  stats=[('متاح','3 / 8',green),('جلسات','3',blue),('إيراد اليوم','470 ج.م',navy),('التنبيهات','2',red)] if owner else [('محلات نشطة','12',green),('قرب الانتهاء','3',amber),('المحلات','15',navy),('أكواد تفعيل','8',blue)]
  for i,(label,num,col) in enumerate(stats):
   xx=x+18+(1-i%2)*173;yyy=yy+137+i//2*85;rect(xx,yyy,163,76,white,11,line);tx(xx+151,yyy+20,label,13,muted);tx(xx+151,yyy+52,num,22,col,True)
  tx(x+pw-24,yy+327,'أجهزة المحل' if owner else 'المحلات',18,ink,True)
  entries=[('PS4-01','شغال','00:38:24',blue,'#e1ecff'),('PS4-02','متاح','25 ج.م/س',green,'#e4f7ee'),('PS5-01','غير متصل','فحص الربط',red,'#fce8eb')] if owner else [('Play Zone','نشط','12 جهاز',green,'#e4f7ee'),('Game Station','قرب الانتهاء','8 أجهزة',amber,'#fff1d7'),('Cyber Club','نشط','10 أجهزة',green,'#e4f7ee')]
  for i,(n,st,val,col,tint) in enumerate(entries):
   yyy=yy+352+i*98;rect(x+18,yyy,pw-36,86,white,12,line);tx(x+pw-31,yyy+24,n,18,ink,True);chip(x+pw-150,yyy+45,120,st,col,tint);tx(x+29,yyy+44,val,17,col,True,'lm',':' in val)
  if not owner:btn(x+18,yy+649,pw-36,38,'إضافة محل',True)
  rect(x+6,yy+ph-58,pw-12,52,white,17)
  for i,n in enumerate(['الرئيسية','الأجهزة','التقارير','الإدارة'] if owner else ['نظرة عامة','المحلات','الأكواد','الإعدادات']):tx(x+pw-49-i*91,yy+ph-31,n,12,blue if i==0 else muted,True,'mm')
  tx(x+pw/2,810,'تطبيق مدير المحل' if owner else 'تطبيق إدارة المنصة',19,navy,True,'mm')
 tx(w/2,835,'معاينة اتجاه الهوية الجديدة — بيانات افتراضية، ليست لقطة تشغيل Flutter',12,muted,a='mm')
 im.save(base/'mobile.png')
cashier();link();mobile()
