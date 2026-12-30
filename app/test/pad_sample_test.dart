import 'package:cybertime_app/core/pad_sample.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const prev = 'locked=0 t=1000';
  const ok = 'locked=0 pads=3 multiReady=1 t=6000';
  test('count and stable flag are separate', () {
    expect(PadSample.read(prev, ok)?.ready, isTrue);
    expect(PadSample.read(prev, ok.replaceFirst('=3', '=4'))?.count, 4);
    expect(
      PadSample.read(prev, ok.replaceFirst('Ready=1', 'Ready=0'))?.ready,
      isFalse,
    );
    expect(PadSample.read(prev, ok.replaceFirst('=3', '=2'))?.ready, isFalse);
  });
  test(
    'missing, duplicate, old, locked or malformed reports have no price effect',
    () {
      expect(PadSample.read(null, ok), isNull);
      for (final v in [
        null,
        prev,
        'locked=0 t=6000',
        '$ok pads=4',
        ok.replaceFirst('=3', '=5'),
        ok.replaceFirst('=3', '=-1'),
        ok.replaceFirst('=0', '=1'),
        ok.replaceFirst('6000', '9999'),
        ok.replaceFirst('6000', '1000'),
        ok.replaceFirst('6000', '900'),
      ]) {
        expect(PadSample.read(prev, v), isNull, reason: v);
      }
    },
  );
}
