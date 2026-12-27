# نسخة Debug منفصلة عن Release (عند الحاجة للتشخيص)

النسخة اللي بتشتغل في المحل هي **Release** (مُحسّنة وسريعة). لو ظهرت مشكلة صعبة أثناء الاختبار
ومحتاجين تفاصيل أكتر، نبني نسخة **Debug** مؤقتة على نفس الكود — من غير أي تغيير في المميزات.

الفرق الوحيد: Debug فيها تفاصيل أخطاء أكتر وبطيئة شوية؛ Release هي التجارية. الاتنين نفس الكود.

## الخادم (.NET)
```bash
# Release (التجاري — الافتراضي)
dotnet publish -c Release -o publish-release

# Debug (للتشخيص فقط)
dotnet publish -c Debug -o publish-debug
# شغّلها بلوج أوسع:
set Logging__LogLevel__Default=Debug   &  CyberCafe.Api.exe
```
في الحالتين الأخطاء بتتسجّل في `{CYBERCAFE_HOME}\logs\cybertime-*.log` (نظام التسجيل الملفّي الجديد).
نسخة Debug بتكتب تفاصيل stack أطول.

## تطبيق الكاشير (Flutter)
```bash
# Release (التجاري)
flutter build windows --release
flutter build apk --release

# Debug (للتشخيص — بيطبع تفاصيل وقت التشغيل)
flutter build windows --debug
flutter run -d windows            # للتشغيل المباشر مع console logs
```

## القاعدة
- متنصّبش نسخة Debug كخدمة دائمة في المحل — هي للتشخيص اللحظي بس.
- بعد ما نلاقي المشكلة ونصلّحها، نرجع لـRelease ونكمّل الاختبار.
- النسختين بتقرا نفس البيانات في `C:\ProgramData\CyberTime`، فالتبديل بينهم مابيأثرش على البيانات.
