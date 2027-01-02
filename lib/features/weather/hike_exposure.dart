/// The experimental departure suggestion for a chosen day, from one `POST /v1/route/days`
/// answer: no interpolation, and no reuse of the walking forecast. Only a suggestion, shown only
/// in builds with `ARET_WEATHER_ADVICE` (see WEATHER_POLICY.md next to this file).
library;

import 'dart:math';

import '../../api/generated/aret_api.dart';
import '../route/route_view.dart';
import 'route_rain.dart';
import 'weather_policy.dart';

/// Each departure is checked together with the next one, this much later: a late start must not
/// turn a quiet window into a wet one.
const delayMargin = WeatherPolicy.step;

/// Why a comparison can or cannot suggest a departure.
enum Outlook { tooLate, incomplete, adverse, compared }

bool _demo(Credit credit) => credit.attribution.startsWith('DEMO');

/// Identifies missing precipitation or storm data at a named passage, even if the
/// server marked the aggregate as covered.
PlaceKind? missingPassage(RouteDeparture d) {
  for (final kind in [PlaceKind.start, PlaceKind.highPoint, PlaceKind.end]) {
    final p = d.places.where((p) => p.place == kind).firstOrNull;
    if (p == null ||
        p.arrival.isBefore(d.start) ||
        p.arrival.isAfter(d.end) ||
        (kind == PlaceKind.start && !p.arrival.isAtSameMomentAs(d.start)) ||
        (kind == PlaceKind.end && !p.arrival.isAtSameMomentAs(d.end)) ||
        p.weatherCode == null ||
        p.probabilityPct == null ||
        p.probabilityPct! < 0 ||
        p.probabilityPct! > 100 ||
        p.precipitationMm == null ||
        p.precipitationMm! < 0) {
      return kind;
    }
  }
  return null;
}

/// Whether [route] itself can be compared: a profile that matches the card, and, unless it is
/// one way, a route that really returns to its start.
bool _routeUsable(RouteView route) {
  if (route.shape != 'one way' &&
      route.positions.isNotEmpty &&
      route.positions.first != route.positions.last) {
    return false;
  }
  if (route.samples.any((s) => !s.distance.isFinite || !s.ele.isFinite) ||
      route.positions.any(
        (p) =>
            !p.latitude.isFinite ||
            !p.longitude.isFinite ||
            p.latitude.abs() >= 90 ||
            p.longitude.abs() > 180,
      ) ||
      !route.lengthM.isFinite ||
      !route.ascentM.isFinite ||
      !route.descentM.isFinite ||
      route.durationMin <= 0 ||
      route.lengthM <= 0 ||
      route.samples.length < 2 ||
      route.positions.length != route.samples.length ||
      route.samples.first.distance != 0 ||
      (route.samples.last.distance - route.lengthM).abs() > 1) {
    return false;
  }
  for (var i = 1; i < route.samples.length; i++) {
    if (route.samples[i].distance <= route.samples[i - 1].distance) return false;
  }
  return true;
}

/// The bulletin uses Italian civil days, even on devices in another time zone.
/// EU summer time runs from the last Sunday in March to the last Sunday in October at 01 UTC.
String italianDate(DateTime instant) {
  final utc = instant.toUtc();
  DateTime transition(int month) {
    final last = DateTime.utc(utc.year, month + 1, 0, 1);
    return last.subtract(Duration(days: last.weekday % 7));
  }

  final summer = !utc.isBefore(transition(3)) && utc.isBefore(transition(10));
  return utc.add(Duration(hours: summer ? 2 : 1)).toIso8601String().substring(0, 10);
}

/// Whether [answer] is too old to use at [now]: the server marked it stale, or it was fetched more
/// than [ForecastCache.maxAge] ago (a page can stay open beyond the forecast's lifetime).
bool outdated(RouteDaysAnswer answer, DateTime now) =>
    answer.stale ||
    answer.status == ForecastStatus.stale ||
    (answer.fetchedAt != null && now.difference(answer.fetchedAt!) > ForecastCache.maxAge);

/// Stable reason keys. The UI owns both translations.
enum Factor {
  alert,
  storm,
  freezingRain,
  snowIce,
  frost,
  gust,
  wind,
  windCold,
  heat,
  cold,
  fog,
  visibility,
  navigation,
  snow,
  wetTerrain,
  intensity,
  rain,
  freezingLevel,
  cloud,
  darkness,
  daylightMargin,
  sustained,
  workload,
  specialist,
}

/// A gap blocks a proposal independently of the factors that were observed.
enum Gap {
  bulletin,
  stale,
  demo,
  route,
  horizon,
  missing,
  inconsistent,
  overnight,
  start,
  summit,
  finish,
  stretches,
  timing,
  light,
  margin,
}

/// Times on the DIN profile relative to departure. Gradients are signed percentages.
typedef Leg = ({
  num from,
  num to,
  num gradePct,
  String? difficulty,
  Duration enter,
  Duration leave,
  bool complex,
});

/// An observation carries its actual position and time when the API supplies them.
/// A route maximum has neither. Never assign a peak to an arbitrary leg.
typedef Finding = ({
  DateTime departure,
  Factor factor,
  Attention level,
  DateTime? at,
  num? metres,
  PlaceKind? place,
  num? value,
});

/// A timed section. Only observations actually located here contribute to its
/// worst conditions. Gaps remain explicit even when the route has a rain maximum.
typedef Passage = ({
  Leg leg,
  DateTime enter,
  DateTime leave,
  List<Finding> observations,
  Attention? worst,
});

/// Per-start evidence, retained even if the bulletin or the return is missing.
class Assessment {
  const Assessment(
    this.departure,
    this.findings,
    this.gaps,
    this.lightLeft,
    this.affectedMinutes,
    this.uncovered,
  );

  /// Intervals without sufficient detailed weather sampling, in metres from the start.
  final List<(num, num)> uncovered;

  /// The departure assessed.
  final RouteDeparture departure;

  /// Every observation with its attention level, including the merely observed ones.
  final List<Finding> findings;

  /// What is missing or inconsistent: any gap keeps this departure out of a suggestion.
  final Set<Gap> gaps;

  /// Time between the return and sunset; null when daylight is unknown.
  final Duration? lightLeft;

  /// Union of sampled adverse hourly bins clipped to the walk. Not time under rain.
  final int affectedMinutes;

  /// Derive the section view only when inspecting an individual departure.
  Iterable<Passage> passages(List<Leg> legs) sync* {
    for (final l in legs) {
      final local = findings
          .where(
            (f) =>
                f.metres != null &&
                (f.metres! > l.from || l.from == 0 && f.metres == 0) &&
                f.metres! <= l.to,
          )
          .toList();
      yield (
        leg: l,
        enter: departure.start.add(l.enter),
        leave: departure.start.add(l.leave),
        observations: local,
        worst: local.isEmpty
            ? null
            : local.map((f) => f.level).reduce((a, b) => a.index > b.index ? a : b),
      );
    }
  }

  /// Whether a finding excludes this departure.
  bool get blocked => findings.any((f) => f.level == Attention.veto);

  /// Whether this departure can be part of a suggested window: no gaps and nothing excluding it.
  bool get eligible => gaps.isEmpty && !blocked;
}

/// The nominal, delayed and delayed-with-stops scenarios of a window.
class Window {
  Window(this.scenarios) {
    for (final a in scenarios) {
      for (final f in a.findings) {
        final previous = worst[f.factor];
        if (previous == null ||
            f.level.index > previous.level.index ||
            (previous.level == f.level && previous.at == null && f.at != null)) {
          worst[f.factor] = f;
        }
      }
    }
  }

  /// The departure at t, t + 30 min (a late start) and t + 60 min (a further stop).
  final List<Assessment> scenarios;

  /// The highest-level finding per factor across [scenarios].
  final worst = <Factor, Finding>{};

  /// The suggested departure time, in UTC.
  DateTime get start => scenarios.first.departure.start.toUtc();

  /// The latest return of a late start.
  DateTime get end => scenarios[1].departure.end;

  /// The peak chance of precipitation across [scenarios], in %; null if any value is missing.
  num? get probability => _peak([
    for (final a in scenarios) ...[
      a.departure.maxProbabilityPct,
      ...a.departure.places.map((p) => p.probabilityPct),
    ],
  ]);

  /// The peak precipitation in an hour across [scenarios], in mm; null if any value is missing.
  num? get mm => _peak([
    for (final a in scenarios) ...[
      a.departure.maxPrecipitationMm,
      ...a.departure.places.map((p) => p.precipitationMm),
    ],
  ]);
  num? _peak(Iterable<num?> values) => values.contains(null) ? null : values.nonNulls.reduce(max);

  /// Whether any scenario is excluded.
  bool get blocked => scenarios.any((a) => a.blocked);

  /// Whether every scenario can be part of a suggestion.
  bool get eligible => scenarios.every((a) => a.eligible);

  /// The worst scenario's walking minutes in hours with warnings ([Assessment.affectedMinutes]).
  int get minutes => scenarios.map((a) => a.affectedMinutes).reduce(max);

  /// The least daylight left at a return across [scenarios]; null if any is unknown.
  Duration? get lightLeft => scenarios.any((a) => a.lightLeft == null)
      ? null
      : scenarios.map((a) => a.lightLeft!).reduce((a, b) => a < b ? a : b);
}

/// First decisive comparison against the next eligible window.
enum Preference { only, factors, duration, probability, amount, daylight, earlier }

/// The window and the underlying, independently inspectable observations.
class Comparison {
  /// A comparison with its [outlook]; the rest is empty unless the comparison got that far.
  const Comparison(
    this.outlook, {
    this.best,
    this.indicative,
    this.alerts = const [],
    this.assessments = const [],
    this.windows = const [],
    this.legs = const [],
    this.gaps = const {},
    this.reasons = const [],
    this.tradeoffs = const [],
    this.preference,
  });

  /// Whether a window could be suggested, and if not, why.
  final Outlook outlook;

  /// The suggested window, only when [outlook] is [Outlook.compared].
  final Window? best;

  /// Comparison limited to reported points, never a full-route suggestion.
  final Window? indicative;

  /// The scenario used for the overview when a window is displayed.
  Window? get displayed => best ?? indicative;

  /// The official alerts for the day, including those of the leaving-now answer.
  final List<RouteAlert> alerts;

  /// One assessment per future departure of the day.
  final List<Assessment> assessments;

  /// Every window of three consecutive departures.
  final List<Window> windows;

  /// The route's sections with their walking times.
  final List<Leg> legs;

  /// Every gap that kept the day from a suggestion.
  final Set<Gap> gaps;

  /// The worst finding per factor, highest level first: of [displayed] when there is one, otherwise of
  /// every candidate departure (the limiting factors).
  final List<Finding> reasons;

  /// Factors of [displayed] at a lower level in another eligible window.
  final List<Factor> tradeoffs;

  /// What decided for [displayed] against the next eligible window.
  final Preference? preference;

  /// How many windows were compared.
  int get count => windows.length;

  /// Whether any departure has a storm finding.
  bool get storms => assessments.any((a) => a.findings.any((f) => f.factor == Factor.storm));

  /// Whether any departure has likely rain (an excluding rain finding).
  bool get rain => assessments.any(
    (a) => a.findings.any((f) => f.factor == Factor.rain && f.level == Attention.veto),
  );
}

bool _special(String? grade) =>
    grade != null && (grade.startsWith('EEA') || WeatherPolicy.specialistGrades.contains(grade));
bool _technical(String? grade) => _special(grade) || WeatherPolicy.complexGrades.contains(grade);

List<Leg> _legs(RouteView route, int minutes) {
  if (!_routeUsable(route)) return [];
  final line = routeTimeline(route, 0);
  if (line.last.hours <= 0 || !line.last.hours.isFinite) return [];
  Duration offset(int i) =>
      Duration(seconds: (line[i].hours / line.last.hours * minutes * 60).round());
  final legs = <Leg>[];
  for (var i = 1; i < line.length; i++) {
    final a = route.samples[i - 1], b = route.samples[i];
    final slope = 100 * (b.ele - a.ele) / (b.distance - a.distance);
    final grades = route.difficulties
        .where((g) => g.fromM < b.distance && g.toM > a.distance)
        .map((g) => g.difficulty);
    final grade = grades.where(_technical).firstOrNull ?? grades.firstOrNull;
    legs.add((
      from: a.distance,
      to: b.distance,
      gradePct: slope,
      difficulty: grade,
      enter: offset(i - 1),
      leave: offset(i),
      complex: slope.abs() >= WeatherPolicy.steepPct || _technical(grade),
    ));
  }
  return legs;
}

bool _validPct(num? value) => value != null && value.isFinite && value >= 0 && value <= 100;
bool _nonNegative(num? value) => value != null && value.isFinite && value >= 0;

const _storms = {95, 96, 99};
const _snow = {71, 73, 75, 77, 85, 86};
const _rain = {51, 53, 55, 61, 63, 65, 80, 81, 82};
const _ice = {56, 57, 66, 67};
const _fog = {45, 48};
const _known = {0, 1, 2, 3, ..._storms, ..._snow, ..._rain, ..._ice, ..._fog};

/// The only time arithmetic here is UTC. The device zone affects display only.
Assessment _assess(
  RouteView route,
  RouteDaysAnswer answer,
  RouteDay day,
  RouteDeparture d,
  List<Leg> legs,
  Set<Gap> common,
  ({DateTime rise, DateTime set})? sun,
  List<RouteAlert> alerts,
) {
  final issues = {...common};
  final facts = <Finding>[];
  final uncovered = <(num, num)>[];
  final start = d.start.toUtc(), end = d.end.toUtc();
  final light = sun?.set.difference(end);
  final long =
      route.durationMin >= WeatherPolicy.longMinutes ||
      route.lengthM >= WeatherPolicy.longDistanceM ||
      route.ascentM >= WeatherPolicy.climbM ||
      route.descentM >= WeatherPolicy.descentM;
  final technical = _technical(route.difficulty) || legs.any((l) => l.complex);
  void add(Factor factor, Attention level, {RoutePlace? p, RouteMoment? moment, num? value}) {
    facts.add((
      departure: start,
      factor: factor,
      level: level,
      at: p?.arrival ?? moment?.arrival,
      metres: p?.distanceM ?? moment?.distanceM,
      place: p?.place,
      value: value,
    ));
  }

  if (alerts.isNotEmpty) add(Factor.alert, Attention.veto);
  if (d.status == ForecastStatus.stale) issues.add(Gap.stale);
  if (d.status != ForecastStatus.ok || !d.covered) issues.add(Gap.missing);
  if (d.reason != null && d.status == ForecastStatus.ok) issues.add(Gap.inconsistent);
  if (start.millisecond != 0 ||
      start.microsecond != 0 ||
      start.second != 0 ||
      start.minute % WeatherPolicy.step.inMinutes != 0) {
    issues.add(Gap.timing);
  }
  if (italianDate(start) != day.date ||
      end.difference(start) != Duration(minutes: answer.durationMin) ||
      !end.isAfter(start)) {
    issues.add(Gap.inconsistent);
  }
  if (italianDate(end) != day.date) issues.add(Gap.overnight);
  if (answer.forecastUntil == null || !end.isBefore(answer.forecastUntil!)) issues.add(Gap.horizon);
  if (sun == null) {
    issues.add(Gap.light);
  } else if (start.isBefore(sun.rise) || !end.isBefore(sun.set)) {
    final beforeSunrise = start.isBefore(sun.rise);
    facts.add((
      departure: start,
      factor: Factor.darkness,
      level: Attention.veto,
      at: beforeSunrise ? start : end,
      place: beforeSunrise ? PlaceKind.start : PlaceKind.end,
      metres: beforeSunrise ? 0 : route.lengthM,
      value: null,
    ));
  } else if (light! < WeatherPolicy.daylightReserve) {
    add(Factor.daylightMargin, Attention.elevated, value: light.inMinutes);
  }
  if (long) add(Factor.workload, Attention.watch);
  if (_special(route.difficulty) || route.difficulties.any((g) => _special(g.difficulty))) {
    add(Factor.specialist, Attention.elevated);
  }

  final pct = d.maxProbabilityPct, mm = d.maxPrecipitationMm;
  if (!_validPct(pct) || !_nonNegative(mm)) issues.add(Gap.missing);
  if (_validPct(pct)) {
    add(Factor.rain, WeatherPolicy.high(pct!, WeatherPolicy.probability), value: pct);
  }
  if (_nonNegative(mm)) {
    add(Factor.intensity, WeatherPolicy.high(mm!, WeatherPolicy.precipitation), value: mm);
  }
  for (final event in [d.stormRiskFrom, d.rainLikelyFrom].nonNulls) {
    if (event.arrival.isBefore(start) ||
        event.arrival.isAfter(end) ||
        !event.distanceM.isFinite ||
        event.distanceM < 0 ||
        event.distanceM > route.lengthM + 1) {
      issues.add(Gap.inconsistent);
    }
  }
  if (d.stormRiskFrom case final event?) add(Factor.storm, Attention.veto, moment: event);
  if (d.rainLikelyFrom case final event?) add(Factor.rain, Attention.veto, moment: event);
  // Co-occurrence on a route warrants attention, but is not evidence that the rain
  // falls on the difficult section. Only a located event can escalate that combination.
  if (technical && mm != null && mm > 0) add(Factor.wetTerrain, Attention.watch);
  if (d.rainLikelyFrom case final event?) {
    if (legs.any((l) => l.complex && event.distanceM >= l.from && event.distanceM <= l.to)) {
      add(Factor.wetTerrain, Attention.elevated, moment: event);
    }
  }
  final places = d.places.toList()..sort((a, b) => a.distanceM.compareTo(b.distanceM));
  for (final kind in [PlaceKind.start, PlaceKind.highPoint, PlaceKind.end]) {
    final matches = places.where((p) => p.place == kind);
    if (matches.isEmpty) issues.add(_gap(kind));
    if (matches.length > 1) issues.add(Gap.inconsistent);
  }
  RoutePlace? previous;
  for (final p in places) {
    final m = p.distanceM, at = p.arrival;
    final before = previous;
    previous = p;
    if (!m.isFinite ||
        m < 0 ||
        m > route.lengthM + 1 ||
        at.isBefore(start) ||
        at.isAfter(end) ||
        (p.place == PlaceKind.start && (m != 0 || !at.isAtSameMomentAs(start))) ||
        (p.place == PlaceKind.end &&
            ((m - route.lengthM).abs() > 1 || !at.isAtSameMomentAs(end))) ||
        (before != null && at.isBefore(before.arrival))) {
      issues.add(Gap.inconsistent);
    }
    if (before != null &&
        (m - before.distanceM > WeatherPolicy.maxGapM || _bin(at) - _bin(before.arrival) > 1)) {
      issues.add(Gap.stretches);
      uncovered.add((before.distanceM, m));
    }
    // Both endpoints are included in the server's 500 m aggregate. The high
    // point is separate and can legitimately exceed a route sample maximum.
    if ((p.place == PlaceKind.start || p.place == PlaceKind.end) &&
        ((pct != null && p.probabilityPct != null && p.probabilityPct! > pct) ||
            (mm != null && p.precipitationMm != null && p.precipitationMm! > mm))) {
      issues.add(Gap.inconsistent);
    }
    final code = p.weatherCode,
        t = p.temperatureC,
        w = p.windKmh,
        g = p.gustsKmh,
        v = p.visibilityM,
        cloud = p.cloudCoverPct,
        snow = p.snowfallCm,
        zero = p.freezingLevelM,
        alt = p.elevationM;
    if (!_known.contains(code) ||
        !_validPct(p.probabilityPct) ||
        !_nonNegative(p.precipitationMm) ||
        !_validPct(cloud) ||
        !_nonNegative(snow) ||
        !_nonNegative(w) ||
        !_nonNegative(g) ||
        !_nonNegative(v) ||
        t == null ||
        !t.isFinite ||
        zero == null ||
        !zero.isFinite ||
        alt == null ||
        !alt.isFinite) {
      issues.add(_gap(p.place));
    }
    if (g != null && w != null && g < w) issues.add(Gap.inconsistent);
    final complex = legs.any((l) => l.from <= m && l.to >= m && l.complex);
    if (p.place == PlaceKind.highPoint && legs.isNotEmpty && m.isFinite) {
      // Check the backend passage against the same normalized profile, allowing
      // rounding of distances and times, never moving a weather sample.
      final leg = legs.where((l) => l.from <= m && l.to >= m).firstOrNull;
      if (leg == null) {
        issues.add(Gap.timing);
      } else {
        final progress = (m - leg.from) / (leg.to - leg.from);
        final expected = start.add(leg.enter + (leg.leave - leg.enter) * progress);
        if (at.difference(expected).abs() > WeatherPolicy.passageTolerance) issues.add(Gap.timing);
      }
    }
    if (p.storm || _storms.contains(code)) add(Factor.storm, Attention.veto, p: p);
    if (_ice.contains(code)) add(Factor.freezingRain, Attention.veto, p: p);
    if (p.probabilityPct case final chance?) {
      add(Factor.rain, WeatherPolicy.high(chance, WeatherPolicy.probability), p: p, value: chance);
    }
    if (p.precipitationMm case final amount?) {
      add(
        Factor.intensity,
        WeatherPolicy.high(amount, WeatherPolicy.precipitation),
        p: p,
        value: amount,
      );
    }
    if (_rain.contains(code)) {
      add(Factor.rain, {65, 82}.contains(code) ? Attention.veto : Attention.elevated, p: p);
    }
    final wet =
        (p.precipitationMm != null && p.precipitationMm! > 0) ||
        _rain.contains(code) ||
        _ice.contains(code);
    if (complex && wet) {
      add(
        Factor.wetTerrain,
        p.precipitationMm != null && p.precipitationMm! >= WeatherPolicy.wetComplexMm
            ? Attention.veto
            : Attention.elevated,
        p: p,
      );
    }
    if (w != null) add(Factor.wind, WeatherPolicy.high(w, WeatherPolicy.wind), p: p, value: w);
    if (g != null) add(Factor.gust, WeatherPolicy.high(g, WeatherPolicy.gust), p: p, value: g);
    if (t != null) {
      add(Factor.heat, WeatherPolicy.high(t, WeatherPolicy.heat), p: p, value: t);
      add(Factor.cold, WeatherPolicy.low(t, WeatherPolicy.cold), p: p, value: t);
      if ((w == null ? null : windChill(t, w)) case final num chill) {
        add(Factor.windCold, WeatherPolicy.low(chill, WeatherPolicy.chill), p: p, value: chill);
      }
      if (long && (t >= WeatherPolicy.heat.watch || t <= WeatherPolicy.cold.watch)) {
        add(
          Factor.sustained,
          t >= WeatherPolicy.heat.elevated || t <= WeatherPolicy.cold.elevated
              ? Attention.veto
              : Attention.elevated,
          p: p,
        );
      }
    }
    if (v != null) {
      add(Factor.visibility, WeatherPolicy.low(v, WeatherPolicy.visibility), p: p, value: v);
    }
    if (_fog.contains(code)) add(Factor.fog, Attention.elevated, p: p);
    if (complex && (_fog.contains(code) || v != null && v <= WeatherPolicy.fogVisibilityM)) {
      add(Factor.navigation, Attention.veto, p: p);
    }
    if (cloud != null) {
      add(
        Factor.cloud,
        cloud >= WeatherPolicy.cloudPct ? Attention.watch : Attention.observed,
        p: p,
        value: cloud,
      );
    }
    final clearance = zero != null && alt != null ? zero - alt : null;
    if (clearance != null) {
      add(
        Factor.freezingLevel,
        WeatherPolicy.low(clearance, WeatherPolicy.freezingClearance),
        p: p,
        // The level is the clearance; the hiker reads the freezing level itself.
        value: zero,
      );
    }
    final snowy = _snow.contains(code) || snow != null && snow > 0;
    if (snowy) {
      add(
        Factor.snow,
        code == 75 || snow != null && snow >= WeatherPolicy.snowCm
            ? Attention.veto
            : Attention.elevated,
        p: p,
        value: snow,
      );
    }
    if (t != null && t <= WeatherPolicy.frostC ||
        clearance != null && clearance <= WeatherPolicy.freezingClearance.veto ||
        wet && t != null && t <= WeatherPolicy.nearFreezingC) {
      add(snowy ? Factor.snowIce : Factor.frost, Attention.veto, p: p);
    }
  }
  // No weather is extended over an unsampled steep or technically graded run.
  var seen = false;
  num? runStart;
  for (final (i, l) in legs.indexed) {
    if (!l.complex) continue;
    runStart ??= l.from;
    seen = seen || places.any((p) => p.distanceM >= l.from && p.distanceM <= l.to);
    if (i == legs.length - 1 || !legs[i + 1].complex) {
      if (!seen) {
        issues.add(Gap.stretches);
        if (!uncovered.any((range) => range.$1 <= runStart! && range.$2 >= l.to)) {
          uncovered.add((runStart, l.to));
        }
      }
      runStart = null;
      seen = false;
    }
  }
  final bins = facts
      .where((f) => f.at != null && f.level.index >= Attention.watch.index)
      .map((f) => _bin(f.at!))
      .toSet();
  var seconds = 0;
  for (final bin in bins) {
    final until = DateTime.fromMillisecondsSinceEpoch(
      bin * Duration.millisecondsPerHour,
      isUtc: true,
    );
    final from = until.subtract(const Duration(hours: 1));
    seconds += max(
      0,
      (until.isBefore(end) ? until : end).difference(from.isAfter(start) ? from : start).inSeconds,
    );
  }
  return Assessment(
    d,
    List.unmodifiable(facts),
    Set.unmodifiable(issues),
    light,
    seconds ~/ 60,
    List.unmodifiable(uncovered),
  );
}

// weather-svc uses the hour ending at the timestamp, including the right edge.
int _bin(DateTime time) => (time.millisecondsSinceEpoch - 1) ~/ Duration.millisecondsPerHour + 1;
Gap _gap(PlaceKind kind) => switch (kind) {
  PlaceKind.start => Gap.start,
  PlaceKind.highPoint => Gap.summit,
  PlaceKind.end => Gap.finish,
  _ => Gap.stretches,
};

// Lexicographic comparison: a lower band cannot cancel a higher one.
(int, Preference) _rank(Window a, Window b) {
  for (final level in [Attention.veto, Attention.elevated, Attention.watch]) {
    int count(Window w) => w.worst.values.where((f) => f.level == level).length;
    final order = count(a).compareTo(count(b));
    if (order != 0) return (order, Preference.factors);
  }
  for (final decision in [
    (a.minutes.compareTo(b.minutes), Preference.duration),
    (a.probability!.compareTo(b.probability!), Preference.probability),
    (a.mm!.compareTo(b.mm!), Preference.amount),
    (b.lightLeft!.compareTo(a.lightLeft!), Preference.daylight),
  ]) {
    if (decision.$1 != 0) return decision;
  }
  return (a.start.compareTo(b.start), Preference.earlier);
}

/// Compare all supported starts without extrapolating weather or manufacturing a
/// later departure. The last scenario bounds a further stop after a late start.
Comparison compareDay(
  RouteView route,
  RouteDaysAnswer answer,
  RouteDay day,
  DateTime now, {
  List<RouteAlert> extraAlerts = const [],
}) {
  final starts = day.departures.where((d) => d.start.isAfter(now)).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final alerts = [...day.alerts, ...extraAlerts].where((a) => a.date == day.date).toList();
  final legs = _legs(route, answer.durationMin);
  final end = route.positions.lastOrNull;
  final sun = end == null ? null : daylight(day.date, end.latitude, end.longitude);
  final common = <Gap>{
    if (!day.alertsChecked || _demo(answer.alertsData)) Gap.bulletin,
    if (_demo(answer.data) || _demo(answer.alertsData)) Gap.demo,
    if (outdated(answer, now)) Gap.stale,
    if (answer.fetchedAt == null || answer.status == ForecastStatus.unavailable) Gap.missing,
    if (answer.fetchedAt?.isAfter(now) == true || answer.status is ForecastStatusUnknown)
      Gap.inconsistent,
    if (legs.isEmpty || answer.durationMin != (route.durationMin / 5).round() * 5) Gap.route,
  };
  final assessments = [
    for (final d in starts) _assess(route, answer, day, d, legs, common, sun, alerts),
  ];
  final candidates = assessments
      .where((a) => a.departure.start.isAfter(now.add(WeatherPolicy.lead)))
      .toList();
  final windows = <Window>[];
  final excluded = <Gap>{};
  final repeated = <DateTime>{};
  for (var i = 1; i < candidates.length; i++) {
    final t = candidates[i].departure.start;
    if (t.isAtSameMomentAs(candidates[i - 1].departure.start)) repeated.add(t.toUtc());
  }
  for (var i = 0; i + 2 < candidates.length; i++) {
    final trio = candidates.sublist(i, i + 3);
    if (trio.any((a) => repeated.contains(a.departure.start.toUtc())) ||
        trio[1].departure.start.difference(trio.first.departure.start) != delayMargin ||
        trio.last.departure.start.difference(trio[1].departure.start) != WeatherPolicy.reserve) {
      excluded.add(Gap.timing);
      continue;
    }
    windows.add(Window(trio));
  }
  // A later incomplete return must not invalidate an unrelated daylight trio.
  Set<Gap> gapsOf(Window w) => {for (final a in w.scenarios) ...a.gaps};
  final comparable = windows
      .where((w) => gapsOf(w).every((g) => g == Gap.stretches || g == Gap.bulletin))
      .toList();
  final known = windows.where(
    (w) => !gapsOf(w).any(const {Gap.stale, Gap.demo, Gap.inconsistent, Gap.timing}.contains),
  );
  final adverse =
      alerts.isNotEmpty ||
      (answer.fetchedAt != null &&
          answer.status == ForecastStatus.ok &&
          (comparable.isNotEmpty
              ? comparable.every((w) => w.blocked)
              : known.isNotEmpty && known.every((w) => w.blocked)));
  final eligible = comparable.length >= 2 && !adverse
      ? (comparable.where((w) => !w.blocked).toList()..sort((a, b) => _rank(a, b).$1))
      : <Window>[];
  final selected = eligible.firstOrNull;
  final issues = selected == null
      ? <Gap>{
          ...common,
          ...excluded,
          for (final a in candidates) ...a.gaps,
          if (comparable.length < 2) Gap.margin,
        }
      : gapsOf(selected);
  final best = issues.isEmpty ? selected : null;
  final state = adverse
      ? Outlook.adverse
      : best != null
      ? Outlook.compared
      : candidates.length < 3
      ? Outlook.tooLate
      : Outlook.incomplete;
  final ordered =
      <Finding>[
          if (selected != null)
            ...selected.worst.values
          else
            for (final a in candidates) ...a.findings,
        ]
        ..removeWhere((f) => f.level == Attention.observed)
        ..sort((a, b) {
          final level = b.level.index.compareTo(a.level.index);
          if (level != 0) return level;
          final factor = a.factor.index.compareTo(b.factor.index);
          if (factor != 0) return factor;
          if (a.at == null) return b.at == null ? 0 : 1;
          return b.at == null ? -1 : a.at!.compareTo(b.at!);
        });
  final seen = <Factor>{};
  final reasons = ordered.where((f) => seen.add(f.factor)).toList();
  final tradeoffs = <Factor>[];
  if (selected != null) {
    for (final entry in selected.worst.entries) {
      if (eligible.any(
        (other) =>
            (other.worst[entry.key]?.level ?? Attention.observed).index < entry.value.level.index,
      )) {
        tradeoffs.add(entry.key);
      }
    }
  }
  return Comparison(
    state,
    best: best,
    indicative: issues.isEmpty ? null : selected,
    alerts: alerts,
    assessments: assessments,
    windows: windows,
    legs: legs,
    gaps: issues,
    reasons: reasons,
    tradeoffs: tradeoffs,
    preference: selected == null
        ? null
        : eligible.length == 1
        ? Preference.only
        : _rank(selected, eligible[1]).$2,
  );
}
