// A display projection of the server's authoritative bill, using integer piastres.
({int elapsed, int remaining, double timeCharge, double total}) liveSession(
    Map? s, int drift) {
  if (s == null) return (elapsed: 0, remaining: 0, timeCharge: 0.0, total: 0.0);
  int integer(String k) => (s[k] as num?)?.toInt() ?? 0;
  int cents(String k) => ((s[k] as num? ?? 0) * 100).round();
  final remaining = integer('remainingSeconds');
  final advance = s['state'] == 'running'
      ? drift.clamp(0, remaining).toInt() : 0;
  final elapsed = integer('elapsedSeconds') + advance;
  final from = integer('rateFromElapsed');
  int segment(int seconds) =>
      (cents('rate') * (seconds - from).clamp(0, 86400) / 3600).round();
  final money = cents('timeCharge') +
      segment(elapsed) - segment(integer('elapsedSeconds'));
  return (elapsed: elapsed, remaining: remaining - advance,
      timeCharge: money / 100, total: (money + cents('itemsTotal')) / 100);
}
