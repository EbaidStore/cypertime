// The experimental direct-LAN mode stores amounts as integer piastres,
// and exposes the same EGP/seconds shape as the server's session DTO.
Map<String, dynamic> projectLocalSession(Map<String, dynamic> s, int nowMs) {
  final start = s['startedAtMs'] as int;
  final deadline = s['endsAtMs'] as int;
  final ended = s['state'] == 'ended';
  final until = ended ? s['endedAtMs'] as int : nowMs;
  final elapsed = ((until - start) ~/ 1000).clamp(0, (deadline - start) ~/ 1000).toInt();
  final remaining = ended ? 0 : ((deadline - until + 999) ~/ 1000).clamp(0, (deadline - start) ~/ 1000).toInt();
  final rate = s['ratePiastres'] as int;
  final charge = (elapsed * rate + 1800) ~/ 3600;
  return {
    'id': s['id'], 'state': ended ? 'ended' : 'running',
    'openTime': s['openTime'], 'remainingSeconds': remaining,
    'elapsedSeconds': elapsed, 'plannedMinutes': s['plannedMinutes'],
    'rate': rate / 100, 'timeCharge': charge / 100, 'itemsTotal': 0,
    'total': charge / 100, 'playLabel': s['playLabel'], '_local': true,
  };
}
