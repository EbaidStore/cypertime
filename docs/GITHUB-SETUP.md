# رفع CyberTime على مستودع GitHub خاص + بناء نسخة ويندوز

> **مهم:** أنا (Claude) مش هرفع أي حاجة من غير موافقتك الصريحة، ومش عندي بيانات دخول حسابك،
> فالأوامر دي بتنفّذها إنت (أو تأكّدلي إني أنفّذها لو ربطت الحساب). الرفع نفسه مفيهوش أسرار —
> اتعمل فحص كامل (شوف `SECRETS-SCAN.md`).

## اللي جاهز
فرع نضيف اسمه **`release-main`** (تاريخ جديد، ٥٢٤ ملف، ٩MB، **من غير بايناريهات بناء ولا أسرار**)،
متعلّم عليه tag **`v1.7-rc2`**. ده اللي بيترفع — مش الفرع القديم المليان مخرجات بناء.

## الخطوات

### 1) اعمل مستودع Private على GitHub
- من الموقع: New repository → الاسم `cybertime` → **Private** → من غير README/gitignore (عندنا بتوعنا).
- أو بالـCLI: `gh repo create <حسابك>/cybertime --private --source . --disable-wiki`

### 2) اربط الريبو وارفع الفرع النضيف باسم main
من داخل مجلد المشروع:
```bash
git remote add origin https://github.com/<حسابك>/cybertime.git
# ارفع الفرع النضيف باعتباره main (مش master القديم المليان بايناري):
git push -u origin release-main:main
git push origin v1.7-rc2        # ارفع تاج نقطة التجميد
```
> لو عايز تاريخ كامل بنقاط الرجوع (phase tags): `git push origin master --tags` —
> بس ده بيرفع ~٤٠٠MB بايناريهات قديمة، مش منصوح بيه لريبو تجاري.

### 3) شغّل البناء (GitHub Actions)
- بمجرد الرفع، الـworkflow `.github/workflows/release.yml` ممكن يتشغّل يدوي:
  Actions → «Build CyberTime 1.7» → Run workflow → على فرع `main`.
- أو تلقائيًا لما ترفع تاج يبدأ بـ`v1.7`.

### 4) تأكد إن CyberTime-Setup.exe اتبنى فعلًا
- بعد ما الـworkflow يخلّص (أخضر)، افتح الـrun → قسم **Artifacts**.
- لازم تلاقي **`CyberTime-Windows`** جواه:
  - `CyberTime-Setup.exe` ← الإنستولر الكامل (تطبيق + خدمة + فايروول + payload + ربط تلقائي)
  - `CyberTime-Windows.zip` ← النسخة المحمولة
- نزّلهم. لو الـjob الخاص بويندوز فشل، ابعتلي لوج الـrun وأصلّح الـworkflow.

> ليه مش ببنيه هنا؟ لينكس مايقدرش يبني exe ويندوز؛ البناء لازم يحصل على سيرفر ويندوز بتاع GitHub.

## ملاحظة أمان
- الـworkflow بيحط عنوان السيرفر العام فقط (`cybertime.runasp.net`) — ده مش سر.
- مفيش أي باسورد/مفتاح/connection string في الريبو (متحقّق). بيانات الاتصال الحقيقية بتتحط
  كـ**GitHub Secrets** أو متغيرات بيئة على السيرفر، مش في الكود.
