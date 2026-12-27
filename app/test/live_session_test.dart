import 'package:cybertime_app/core/live_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final snapshot = <String, dynamic>{
    'state': 'running', 'elapsedSeconds': 900, 'remainingSeconds': 2700,
    'rate': 25.50, 'timeCharge': 6.38, 'itemsTotal': 10,
    'rateFromElapsed': 0,
  };
  test('decimal prices and live timed totals, capped precisely', () {
    final result = liveSession(snapshot, 900);
    expect(result.elapsed, 1800);
    expect(result.remaining, 1800);
    expect(result.timeCharge, 12.75);
    expect(result.total, 22.75);
    expect(liveSession(snapshot, 4000).timeCharge, 25.50);
  });
  test('paused and ended bills do not advance', () {
    for (final state in ['paused','ended','closed']) {
      final result = liveSession({...snapshot, 'state': state}, 999);
      expect(result.elapsed, 900);
      expect(result.timeCharge, 6.38);
      expect(result.total, 16.38);
    }
  });
  test('open time counts up and rate switch preserves the previous charge', () {
    final result = liveSession({...snapshot, 'openTime': true,
      'remainingSeconds': 85500, 'rate': 60.0, 'rateFromElapsed': 900}, 900);
    expect(result.elapsed, 1800);
    expect(result.timeCharge, 21.38);
    expect(result.total, 31.38);
  });
}
