# تطبيق سيبر تايم (Flutter): أندرويد، آيفون، ويندوز، ويب

تطبيق **واحد native** لكل المنصات. السيرفر (ASP.NET) هو مصدر البيانات، والتطبيق بيكلمه على شبكة المحل أو أونلاين بـ HTTPS.

## البنية
```
app/
  lib/
    main.dart                 نقطة البداية، والثيم، والـ App
    core/api.dart             الاتصال بالسيرفر (مهلة 10 ثواني، حد لحجم الرد، HTTPS إجباري برا شبكة المحل)
    app/shop_shell.dart       الدخول، والاتصال بالمحل، والتنقل، ولوحة الأجهزة
    ui/common.dart            مكونات وأدوات تنسيق مشتركة
    features/
      sessions/               بدء الجلسة، الجلسة الشغالة، الأصناف، الفاتورة، التمديد
      devices/                اكتشاف الأجهزة على الشبكة، والإضافة، والربط
      stock/                  المخزون، والموردين، والمشتريات، والمرتجعات، والجرد
      shifts/  customers/  cafe/  wifi/  operations/  storefront/
      staff/  settings/  alarms/  records/
  test/                       13 اختبار (Widget + Flow) بسيرفر وهمي
  android/  ios/  windows/    مشاريع المنصات (app.cybertime.shop)
```

## البناء
المتطلبات: Flutter stable فيه Dart 3.14.3 أو أحدث (`flutter --version`).

| المنصة | الأمر | ملاحظات |
|---|---|---|
| أندرويد | `flutter build appbundle` | ملف AAB لـ Google Play. للتجربة: `flutter build apk` |
| آيفون | `flutter build ipa` | محتاج ماك وXcode وحساب Apple Developer |
| ويندوز | `flutter build windows` | الناتج `CyberTime.exe`، وبيدخل في برنامج التثبيت |
| ويب | `flutter create --platforms=web .` مرة واحدة، وبعدين `flutter build web` | |

للاختبار على شبكة المحل بـ http:
```
flutter run --dart-define=ALLOW_LAN_HTTP=true --dart-define=SHOP_SERVER=http://192.168.1.10:5080
```

## الاختبارات
```
flutter test
```

## اللي اتعمل في الهيكلة (1.6)
- `main.dart` كان 5,811 سطر في ملف واحد. اتقسّم على 11 ملف حسب الميزة، والسكربت اتأكد إن كل سطر اتنقل بالترتيب ومن غير أي تغيير في السلوك.
- المكتبات المنفصلة اتنقلت لـ `features/` و`core/`، والـ imports في الكود والاختبارات اتعدلت.
- الهوية بقت واحدة على كل المنصات: الحزمة `cybertime_app`، والمعرّف `app.cybertime.shop`، وملف ويندوز `CyberTime.exe`، والأيقونة على الكل.
- تطبيق iOS اللي كان منفصل (`shop-app-ios`) بقى جوه `app/ios`.

## المرحلة الجاية (محتاجة Flutter SDK عشان تتبني وتتجرب)
1. تحويل الـ `part` files لـ libraries مستقلة، وإضافة State management (Riverpod) وRepository لكل ميزة.
2. `core/api.dart` يتحول لـ `package:http`، عشان النسخة الويب تشتغل (`dart:io` مش متاحة على الويب).
3. نقل لوحة مالك المنصة (`admin-flutter`) جوه نفس التطبيق كدور «مالك النظام».
4. ربط الموبايل بالمحل بمسح QR، واكتشاف السيرفر تلقائيًا على الشبكة.
5. بلجن أندرويد بـ Kotlin يقرا إشعارات InstaPay ويطابق الدفع.
