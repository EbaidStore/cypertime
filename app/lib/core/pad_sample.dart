/// Consecutive status snapshots from the same device, in console uptime ms.
/// Old plugins have no pad metadata. Never infer it from the input lock.
class PadSample {
  final int count;
  final bool ready;
  const PadSample(this.count, this.ready);

  static PadSample? read(String? previous, String? current) {
    if (previous == null || current == null) return null;
    int? number(String line, String key) {
      final fields = line
          .split(RegExp(r'\s+'))
          .where((x) => x.startsWith('$key='));
      if (fields.length != 1) return null;
      final raw = fields.single.substring(key.length + 1);
      return RegExp(r'^[0-9]{1,16}$').hasMatch(raw) ? int.tryParse(raw) : null;
    }

    final before = number(previous, 't');
    final now = number(current, 't');
    final count = number(current, 'pads');
    final ready = number(current, 'multiReady');
    if (before == null ||
        now == null ||
        now <= before ||
        now - before > 8000 ||
        number(current, 'locked') != 0 ||
        count == null ||
        count > 4 ||
        (ready != 0 && ready != 1))
      return null;
    return PadSample(count, count >= 3 && ready == 1);
  }
}
