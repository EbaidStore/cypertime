import 'package:flutter_test/flutter_test.dart';
import '../lib/core/local_session.dart';
import '../lib/core/live_session.dart';

void main() {
  const start = 1000000;
  Map<String, dynamic> rec({bool open = false}) => {
    'id': -1, 'state': 'running', 'openTime': open, 'ratePiastres': 2500,
    'startedAtMs': start, 'endsAtMs': start + (open ? 86400000 : 3600000),
    'plannedMinutes': open ? 1440 : 60, 'playLabel': 'عادي',
  };

  test('timed partial hour uses piastres, not pounds or full hour', () {
    final s = projectLocalSession(rec(), start + 15 * 60000);
    expect(s['remainingSeconds'], 2700);
    expect(s['elapsedSeconds'], 900);
    expect(s['total'], 6.25);
    expect(liveSession(s, 0).total, 6.25);
  });
  test('open time accumulates and caps at 24 hours', () {
    final s = projectLocalSession(rec(open: true), start + 90 * 60000);
    expect(s['total'], 37.5);
    expect(s['openTime'], true);
    expect(projectLocalSession(rec(open: true), start + 90000000)['total'], 600);
  });
  test('early close freezes bill and stops countdown', () {
    final r = rec()..addAll({'state': 'ended', 'endedAtMs': start + 1800000});
    final s = projectLocalSession(r, start + 7200000);
    expect(s['total'], 12.5);
    expect(s['remainingSeconds'], 0);
  });
  test('expiry and clock skew clamp elapsed and cost', () {
    expect(projectLocalSession(rec(), start - 20000)['total'], 0);
    expect(projectLocalSession(rec(), start + 7200000)['total'], 25);
  });
}
