# سيبر تايم · لوحة مالك النظام (Flutter)

تطبيق سطح مكتب لمالك النظام، Dart بالكامل، بيكلم نفس الـ API اللي لوحة الويب بتستخدمه.
الشاشات: تسجيل الدخول، نظرة عامة، المحلات، حركات المحل (تجديد، تصحيح تاريخ، كلمة سر المالك،
تعديل، حالة)، محل جديد، أكواد التفعيل، المدفوعات، والإعدادات (كلمة سر المالك ورابط المتجر).

## التشغيل على ويندوز (خطوة خطوة)

1. ثبّت Git for Windows.
2. ثبّت Flutter 3.50.3 (stable) في `C:\src\flutter` وضيف `C:\src\flutter\bin` للـ PATH.
3. ثبّت Visual Studio 2022 Community مع "Desktop development with C++"
   (MSVC v143 + Windows SDK + CMake tools).
4. افتح Command Prompt جديد وشغّل: `flutter doctor -v`
   لازم Windows و Visual Studio يكونوا أخضر قبل أي خطوة تانية.
5. افتح المجلد اللي فيه `pubspec.yaml` وشغّل: `flutter pub get`
6. للتجربة: `flutter run -d windows`
   للنسخة النهائية: `flutter build windows --release`
7. البرنامج بيطلع في: `build\windows\x64\runner\Release\cybercafe_admin.exe`
   لازم تنقل مجلد `Release` كله، مش الـ exe لوحده.
8. لو بتجرب على سيرفر محلي بـ HTTP: ضيف `--dart-define=ALLOW_LAN_HTTP=true` في خطوة 6.
   للإنتاج استخدم HTTPS.

## الاختبارات

```
flutter test
```

اختبار الشاشات والحركات بيشتغل على API وهمي في `test/fake_admin_api.dart`،
ومكتوب فيه نفس أشكال الردود اللي السيرفر بيرجعها. الاختبار بيتأكد كمان إن كل الحركات
بتبعت نفس الحقول اللي الـ API مستنيها.

## ملاحظات

- التوكن في الذاكرة بس: قفل البرنامج بيسجل خروج. لو عايز «افتكرني» ده تغيير صغير.
- كل الشاشات RTL وبالعربي، وبتدعم الوضع الليلي.
