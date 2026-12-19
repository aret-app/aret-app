import 'package:aret/features/recording/breaks.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

final _t0 = DateTime.utc(2026, 7, 1, 9);

/// About 1.1 m per 0.00001° of latitude.
RecordedFix _fix(double northM, int seconds) =>
    RecordedFix(LatLng(44.0 + northM / 111195, 10.0), _t0.add(Duration(seconds: seconds)));

/// Walking north at ~1 m/s, a fix every 5 m, from [fromM] for [steps] fixes starting at [at] s.
List<RecordedFix> _walk(double fromM, int at, int steps) => [
  for (var i = 0; i < steps; i++) _fix(fromM + 5 * i, at + 5 * i),
];

void main() {
  test('walking without stopping has no breaks', () {
    expect(findBreaks(_walk(0, 0, 200)), isEmpty);
  });

  test(
    'a stationary cluster with jitter below 20 m is one break, ended when the hiker moves on',
    () {
      final fixes = [
        ..._walk(0, 0, 10), // to 45 m at 45 s
        // Five minutes around 50 m, wandering up to ±8 m
        for (var i = 0; i < 30; i++) _fix(50 + (i.isEven ? 8 : -8), 50 + 10 * i),
        ..._walk(100, 360, 10),
      ];
      final breaks = findBreaks(fixes);
      expect(breaks, hasLength(1));
      // It starts at the first walking fix within 20 m of all the stop's fixes (40 m, 40 s)
      expect(breaks.single.startedAt, _t0.add(const Duration(seconds: 40)));
      expect(breaks.single.endedAt, _t0.add(const Duration(seconds: 340)));
      expect(breaks.single.position.latitude, closeTo(44.0 + 50 / 111195, 10 / 111195));
      expect(breaksTotal(breaks, fixes.last.time), const Duration(seconds: 300));
    },
  );

  test('a time gap between two close fixes is a break (the phone slept or nothing moved)', () {
    final fixes = [..._walk(0, 0, 10), _fix(48, 45 + 600), ..._walk(100, 700, 5)];
    final breaks = findBreaks(fixes);
    expect(breaks, hasLength(1));
    expect(breaks.single.startedAt, _t0.add(const Duration(seconds: 30)));
    expect(breaks.single.endedAt, _t0.add(const Duration(seconds: 645)));
  });

  test('a stop shorter than 3 minutes is not a break', () {
    // 140 s still, plus the last 15 s of walking within 20 m
    final fixes = [..._walk(0, 0, 10), _fix(46, 45 + 140), ..._walk(100, 300, 5)];
    expect(findBreaks(fixes), isEmpty);
  });

  test('a break still going when the fixes end has no end', () {
    final fixes = [..._walk(0, 0, 10), for (var i = 1; i <= 20; i++) _fix(47, 45 + 15 * i)];
    final breaks = findBreaks(fixes);
    expect(breaks, hasLength(1));
    expect(breaks.single.endedAt, isNull);
    expect(breaksTotal(breaks, fixes.last.time), const Duration(seconds: 315));
  });

  test('completed is suggested within 200 m of the route end', () {
    const end = LatLng(44.0, 10.0);
    expect(suggestCompleted(const LatLng(44.001, 10.0), end), isTrue); // ~111 m
    expect(suggestCompleted(const LatLng(44.003, 10.0), end), isFalse); // ~334 m
    expect(suggestCompleted(null, end), isFalse);
    expect(suggestCompleted(const LatLng(44.0, 10.0), null), isFalse);
  });
}
