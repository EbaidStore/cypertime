import 'package:flutter/material.dart';

ThemeData adminTheme(Brightness mode) => ThemeData(
  fontFamily: 'Almarai',
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: const Color(0xff2864e6),
        brightness: mode,
      ).copyWith(
        primary: mode == Brightness.light
            ? const Color(0xff2864e6)
            : const Color(0xff83aaff),
        onPrimary: mode == Brightness.light
            ? Colors.white
            : const Color(0xff0b0f16),
      ),
  scaffoldBackgroundColor: mode == Brightness.light
      ? const Color(0xffecf1f8)
      : const Color(0xff0d1117),
  cardTheme: CardThemeData(
    margin: const EdgeInsets.only(bottom: 10),
    elevation: 1,
    color: mode == Brightness.light ? Colors.white : const Color(0xff161c26),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: mode == Brightness.light
            ? const Color(0xffd8e1ed)
            : const Color(0xff252d3a),
      ),
    ),
  ),
  appBarTheme: AppBarTheme(
    backgroundColor: mode == Brightness.light
        ? const Color(0xff162238)
        : const Color(0xff11161f),
    foregroundColor: Colors.white,
    titleTextStyle: TextStyle(
      fontFamily: 'Almarai',
      fontSize: 16,
      fontWeight: FontWeight.bold,
      color: mode == Brightness.light
          ? Colors.white
          : const Color(0xffe9eef6),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: mode == Brightness.light
        ? Colors.white
        : const Color(0xff161c26),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: mode == Brightness.light
            ? const Color(0xffd8e1ed)
            : const Color(0xff252d3a),
      ),
    ),
  ),
  navigationBarTheme: NavigationBarThemeData(
    backgroundColor: mode == Brightness.light
        ? Colors.white
        : const Color(0xff11161f),
    indicatorColor: mode == Brightness.light
        ? const Color(0xffe0ebff)
        : const Color(0xff232a3a),
    labelTextStyle: WidgetStatePropertyAll(
      TextStyle(
        fontFamily: 'Almarai',
        fontSize: 11,
        color: mode == Brightness.light
            ? const Color(0xff0f172a)
            : const Color(0xffe9eef6),
      ),
    ),
  ),
  dividerTheme: DividerThemeData(
    color: mode == Brightness.light
        ? const Color(0xffd8e1ed)
        : const Color(0xff252d3a),
    space: 1,
  ),
);

/// Converts Arabic-Indic and Persian digits to ASCII so number fields accept both.
String asciiDigits(String input) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  const fa = '۰۱۲۳۴۵۶۷۸۹';
  final out = StringBuffer();
  for (final ch in input.split('')) {
    final a = ar.indexOf(ch);
    final f = fa.indexOf(ch);
    out.write(a >= 0 ? '$a' : (f >= 0 ? '$f' : ch));
  }
  return out.toString();
}

String money(Object? value) =>
    '${(value as num?)?.toStringAsFixed(2) ?? '0.00'} ج.م';

String shortDate(Object? iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '—';
  return '${d.day}/${d.month}/${d.year}';
}

/// Status label and tone for a shop row, matching the web console's wording.
(String, int) shopState(Map<String, dynamic> row, DateTime now) {
  final status = row['status']?.toString() ?? '';
  final daysLeft = (row['daysLeft'] as num?)?.toInt();
  final expired = row['expired'] == true;
  if (status == 'archived') return ('مؤرشف', 4);
  if (status == 'suspended') return ('موقوف', 3);
  if (expired) return ('منتهي', 3);
  if (daysLeft != null && daysLeft <= 14) return ('قرب ينتهي', 2);
  if (status == 'active') return ('شغال', 0);
  return (status.isEmpty ? 'غير معروف' : status, 4);
}

(Color, Color) tints(ColorScheme colors, int tone) {
  final dark = colors.brightness == Brightness.dark;
  return switch (tone) {
    0 =>
      dark
          ? (const Color(0xffb9f6d0), const Color(0xff12321f))
          : (const Color(0xff0f7a3d), const Color(0xffe6f7ee)),
    1 =>
      dark
          ? (const Color(0xffc9d4ff), const Color(0xff1a2140))
          : (const Color(0xff3f36d6), const Color(0xffe0ebff)),
    2 =>
      dark
          ? (const Color(0xffffe1a8), const Color(0xff33260c))
          : (const Color(0xff8a5a00), const Color(0xfffff5e3)),
    3 =>
      dark
          ? (const Color(0xffffc2c2), const Color(0xff3a1414))
          : (const Color(0xffb42318), const Color(0xfffdecec)),
    _ =>
      dark
          ? (const Color(0xffc9cfdb), const Color(0xff1b2230))
          : (const Color(0xff475467), const Color(0xffeff1f5)),
  };
}
