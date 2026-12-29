// Shared widgets and formatting helpers.
part of '../main.dart';

class CountdownTiles extends StatelessWidget {
  const CountdownTiles({
    required this.seconds,
    this.size = 56,
    this.tone,
    super.key,
  });
  final int? seconds;
  final double size;
  final int? tone;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (accent, surface) = tints(c, tone ?? (seconds == null ? 4 : 0));
    final total = seconds;
    String digits(int value) => value.toString().padLeft(2, '0');
    Widget tile(String value, String label) => Semantics(
      label: '$value $label',
      excludeSemantics: true,
      child: Container(
        height: size,
        width: size,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: accent.withValues(alpha: .25)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    value,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      color: c.onSurface,
                      fontSize: size * .50,
                      height: 1.05,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
            Text(
              label,
              textDirection: TextDirection.rtl,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
    // Scales down on narrow phone cards instead of overflowing when hours are shown.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        textDirection: TextDirection.ltr,
        children: [
          // An hour or more shows hours too: 1:21:20 reads as 1 ساعة 21 دقيقة, never "81 دقيقة".
          if (total != null && total >= 3600) ...[
            tile('${total ~/ 3600}', 'ساعة'),
            const SizedBox(width: 6),
          ],
          tile(
            total == null
                ? '–'
                : digits(total >= 3600 ? (total % 3600) ~/ 60 : total ~/ 60),
            'دقيقة',
          ),
          const SizedBox(width: 6),
          tile(total == null ? '–' : digits(total % 60), 'ثانية'),
        ],
      ),
    );
  }
}

String egpLabel(Object? value) =>
    '${(value as num?)?.toStringAsFixed(2) ?? "—"} ج.م';

String deviceTypeLabel(Object? type) => switch (type) {
  'ps5' => 'بلايستيشن 5',
  'pc' => 'كمبيوتر',
  'billiard' => 'بلياردو',
  _ => 'بلايستيشن 4',
};

IconData deviceIcon(Object? type) => switch (type) {
  'pc' => Icons.computer_outlined,
  'billiard' => Icons.adjust,
  _ => Icons.sports_esports_outlined,
};

/// A product thumbnail: the item's photo (base64) when set, else its emoji.
Widget itemThumb(ColorScheme c, Object? image, Object? emoji, {double size = 46}) {
  Widget fallback() {
    final dark = c.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: dark ? const Color(0xff1b2338) : const Color(0xffeef2fb),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Text(
        (emoji is String && emoji.isNotEmpty) ? emoji : '🥤',
        style: TextStyle(fontSize: size * .5),
      ),
    );
  }

  final img = image as String?;
  if (img != null && img.isNotEmpty) {
    try {
      final b64 = img.contains(',') ? img.split(',').last : img;
      final bytes = base64Decode(b64);
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => fallback(),
        ),
      );
    } catch (_) {}
  }
  return fallback();
}

/// HH:MM:SS for the live clocks (board cards and the session screen).
String hms(int s) {
  String d(int v) => v.toString().padLeft(2, '0');
  return '${d(s ~/ 3600)}:${d((s % 3600) ~/ 60)}:${d(s % 60)}';
}

/// A glowing circular time ring — the signature element of the console.
class RingClock extends StatelessWidget {
  const RingClock({
    required this.seconds,
    required this.fraction, // 0..1 of time REMAINING
    this.tone = 0,
    this.diameter = 190,
    this.label,
    this.sub,
    this.centerText,
    super.key,
  });
  final int? seconds;
  final double fraction;
  final int tone;
  final double diameter;
  final String? label;
  final String? sub;
  final String? centerText; // replaces the clock in the middle (idle / offline)

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final (accent, _) = tints(c, tone);
    final stroke = diameter * .07;
    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(diameter),
            painter: _RingPainter(
              fraction: fraction.clamp(0.0, 1.0),
              color: accent,
              track: dark
                  ? Colors.white.withValues(alpha: .06)
                  : accent.withValues(alpha: .12),
              stroke: stroke,
              glow: dark,
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (label != null)
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: diameter * .07,
                    color: c.onSurfaceVariant,
                  ),
                ),
              SizedBox(height: diameter * .02),
              Text(
                centerText ?? (seconds == null ? '—' : hms(seconds!)),
                textDirection: centerText == null
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                style: TextStyle(
                  fontFamily: centerText == null ? 'monospace' : 'Almarai',
                  fontSize: centerText == null ? diameter * .17 : diameter * .13,
                  height: 1,
                  fontWeight: FontWeight.bold,
                  letterSpacing: centerText == null ? 1 : 0,
                  color: dark ? accent : c.onSurface,
                  shadows: dark
                      ? [
                          Shadow(
                            color: accent.withValues(alpha: .6),
                            blurRadius: diameter * .08,
                          ),
                        ]
                      : null,
                ),
              ),
              if (sub != null) ...[
                SizedBox(height: diameter * .03),
                Text(
                  sub!,
                  style: TextStyle(
                    fontSize: diameter * .065,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.fraction,
    required this.color,
    required this.track,
    required this.stroke,
    required this.glow,
  });
  final double fraction;
  final Color color;
  final Color track;
  final double stroke;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawCircle(center, radius, trackPaint);
    if (fraction <= 0) return;
    const start = -math.pi / 2; // top
    final sweep = 2 * math.pi * fraction;
    if (glow) {
      final glowPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: .5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawArc(rect, start, sweep, false, glowPaint);
    }
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: 2 * math.pi,
        colors: [color.withValues(alpha: .65), color],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    canvas.drawArc(rect, start, sweep, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color;
}

/// A big glowing monospace clock used across the gaming console.
class GlowClock extends StatelessWidget {
  const GlowClock({
    required this.seconds,
    this.tone = 0,
    this.size = 44,
    this.label,
    super.key,
  });
  final int? seconds;
  final int tone;
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final (accent, _) = tints(c, tone);
    return Text(
      label ?? (seconds == null ? '—' : hms(seconds!)),
      textDirection: TextDirection.ltr,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: size,
        fontWeight: FontWeight.bold,
        letterSpacing: size * .05,
        color: dark ? accent : c.onSurface,
        shadows: dark
            ? [Shadow(color: accent.withValues(alpha: .55), blurRadius: size * .5)]
            : null,
      ),
    );
  }
}

(Color, Color) tints(ColorScheme c, int tone) {
  final dark = c.brightness == Brightness.dark;
  return switch (tone) {
    1 =>
      dark
          ? (const Color(0xff7aa2ff), const Color(0xff15213f))
          : (const Color(0xff2563eb), const Color(0xffeaf1fe)),
    2 =>
      dark
          ? (const Color(0xffffc14d), const Color(0xff2e2410))
          : (const Color(0xff92400e), const Color(0xfffef4e2)),
    3 =>
      dark
          ? (const Color(0xffff6b85), const Color(0xff311622))
          : (const Color(0xffb91c1c), const Color(0xfffdecec)),
    4 =>
      dark
          ? (const Color(0xff93a0bd), const Color(0xff1a2133))
          : (const Color(0xff475569), const Color(0xfff1f5f9)),
    5 =>
      dark
          ? (const Color(0xff2ce3a6), const Color(0xff0c2a20))
          : (const Color(0xff067a52), const Color(0xffe4f6ee)),
    _ =>
      dark
          ? (const Color(0xff6b94ff), const Color(0xff16203c))
          : (c.primary, const Color(0xffe0ebff)),
  };
}

Widget iconChip(
  ColorScheme c,
  IconData icon, {
  int tone = 0,
  double size = 28,
}) {
  final (ink, bg) = tints(c, tone);
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(icon, size: size * .57, color: ink),
  );
}

Widget pill(ColorScheme c, String text, int tone, {bool dense = false}) {
  final (ink, bg) = tints(c, tone);
  return Container(
    padding: EdgeInsets.symmetric(
      horizontal: dense ? 6 : 8,
      vertical: dense ? 3 : 4,
    ),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      maxLines: dense ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: ink,
        fontSize: dense ? 10 : 11,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

const compactButtonPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 4);
const compactButtonText = TextStyle(fontSize: 11);
const compactButtonSize = Size(0, 30);

Widget stat(
  ColorScheme c,
  IconData icon,
  String value,
  String label, {
  int tone = 0,
}) => Card(
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        iconChip(c, icon, tone: tone),
        const SizedBox(height: 6),
        Text(
          value,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Text(label, style: TextStyle(fontSize: 11, color: c.onSurfaceVariant)),
      ],
    ),
  ),
);

bool validCachedSubscription(Object? profile, DateTime now) {
  if (profile is! Map || profile['shop'] is! Map) return false;
  final raw = (profile['shop'] as Map)['expiresAt'];
  if (raw == null) return true;
  if (raw is! String) return false;
  return DateTime.tryParse(raw)?.isAfter(now) ?? false;
}

// Empty input and an intentional zero have different accounting meanings.
double? parseMoneyInput(String input, {double max = 10000000}) {
  final text = asciiDigits(input.trim()).replaceAll('٫','.').replaceAll(',','.');
  if (!RegExp(r'^([0-9]+(\.[0-9]{1,2})?|\.[0-9]{1,2})$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  return value!=null && value.isFinite && value>=0 && value<=max ? value : null;
}

String asciiDigits(String input) {
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final char = String.fromCharCode(rune);
    final a = arabic.indexOf(char);
    final p = persian.indexOf(char);
    buffer.write(
      a >= 0
          ? '$a'
          : p >= 0
          ? '$p'
          : char,
    );
  }
  return buffer.toString();
}

class DeviceArtwork extends StatelessWidget {
  const DeviceArtwork({required this.type, super.key});
  final String? type;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 72,
    child: Center(child: CustomPaint(
      size: const Size(116, 66),
      painter: _DeviceArtworkPainter(type ?? '', Theme.of(context).colorScheme.primary),
    )),
  );
}

class _DeviceArtworkPainter extends CustomPainter {
  _DeviceArtworkPainter(this.type, this.accent);
  final String type;
  final Color accent;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 116, size.height / 66);
    final p = Paint()..isAntiAlias = true;
    void rect(double x, double y, double w, double h, Color color, [double r = 4]) {
      p.color = color;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x,y,w,h), Radius.circular(r)), p);
    }
    void polygon(List<Offset> points, Color color) {
      p.color = color;
      final path = Path()..addPolygon(points, true);
      canvas.drawPath(path, p);
    }
    p.color = Colors.black.withValues(alpha: .14);
    canvas.drawOval(const Rect.fromLTWH(10, 54, 96, 9), p);
    if (type == 'ps5') {
      rect(43, 6, 27, 51, const Color(0xff141d2d), 5);
      polygon([const Offset(36,0),const Offset(48,7),const Offset(48,53),const Offset(34,58),const Offset(29,43),const Offset(32,18)], const Color(0xfff2f4fa));
      polygon([const Offset(67,7),const Offset(80,0),const Offset(84,20),const Offset(88,43),const Offset(81,58),const Offset(67,53)],const Color(0xffdce3f1));
      rect(46, 12, 2, 23, accent, 1);
      rect(55, 44, 3, 7, const Color(0xff73829a), 1);
    } else if (type == 'ps4') {
      for (final y in [14.0, 27.0, 40.0]) {
        polygon([Offset(24,y),Offset(77,y),Offset(96,y+11),Offset(42,y+11)],const Color(0xff303c50));
        polygon([Offset(24,y),Offset(42,y+11),Offset(42,y+22),Offset(24,y+10)],const Color(0xff111a29));
        polygon([Offset(42,y+11),Offset(96,y+11),Offset(96,y+22),Offset(42,y+22)],const Color(0xff1a2536));
      }
      rect(43, 37, 52, 1.5, accent, 1);
      rect(73, 47, 14, 2, const Color(0xff050b15), 1);
    } else {
      rect(18, 6, 80, 46, const Color(0xff26364c), 5);
      rect(23, 11, 70, 36, accent.withValues(alpha: .40), 3);
      rect(54, 50, 8, 9, const Color(0xff26364c));
      rect(40, 58, 36, 4, const Color(0xff26364c), 2);
    }
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _DeviceArtworkPainter old) =>
      old.type != type || old.accent != accent;
}
