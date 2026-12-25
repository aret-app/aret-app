/// Experimental ARET decisions. See WEATHER_POLICY.md, next to this file, for provenance, units
/// and limitations.
library;

import 'dart:math';

import 'route_rain.dart';

/// Ordinal observations, never a probability or a statement of safety.
enum Attention { observed, watch, elevated, veto }

/// Each boundary is inclusive in the direction of worsening conditions.
typedef Bands = ({num watch, num elevated, num veto});

/// Initial review policy. No production opt-in until specialist and team review.
abstract final class WeatherPolicy {
  /// Shown in the "Why?" sheet; increment it with any change to the bands below.
  static const version = '0.1-experimental';

  /// The time between the server's departures, and a late start's delay.
  static const step = Duration(minutes: 30);

  /// The allowance for stops, after a late start.
  static const reserve = Duration(minutes: 30);

  /// How far the server's high-point passage may differ from the DIN profile's.
  static const passageTolerance = Duration(minutes: 2);

  /// A departure must be at least this far ahead to be suggested.
  static const lead = Duration(minutes: 5);

  /// Less daylight than this at the return raises attention.
  static const daylightReserve = Duration(minutes: 45);

  /// The longest stretch between reported passages that still counts as sampled.
  static const maxGapM = sampleStepM;

  /// An absolute slope from this percentage makes a section demanding.
  static const steepPct = 25;

  /// From this walking time, a hike is long (a demanding workload).
  static const longMinutes = 300;

  /// From this length, a hike is long.
  static const longDistanceM = 15000;

  /// From this ascent, a hike is long.
  static const climbM = 1000;

  /// From this descent, a hike is long.
  static const descentM = 1200;

  /// Grades that make a section demanding (EEA variants count too).
  static const complexGrades = {'EE', 'T3', 'T4', 'T5', 'T6'};

  /// Grades that call for specialist bulletins (EEA variants count too).
  static const specialistGrades = {'T4', 'T5', 'T6', 'EAI'};

  /// Chance of precipitation, %; exclusion from the API's likely-rain threshold.
  static const probability = (watch: 20, elevated: 35, veto: likelyPct);

  /// Precipitation in an hour, mm.
  static const precipitation = (watch: 0.1, elevated: 1, veto: 5);

  /// Sustained wind, km/h.
  static const wind = (watch: 20, elevated: 30, veto: 41);

  /// Gusts, km/h.
  static const gust = (watch: 30, elevated: 45, veto: 60);

  /// Air temperature, °C, upwards.
  static const heat = (watch: 25, elevated: 30, veto: 35);

  /// Air temperature, °C, downwards.
  static const cold = (watch: 5, elevated: 0, veto: -10);

  /// Wind chill ([windChill]), °C, downwards.
  static const chill = (watch: 0, elevated: -5, veto: -15);

  /// Visibility, m, downwards.
  static const visibility = (watch: 3000, elevated: 1000, veto: 200);

  /// Freezing level minus the passage's elevation, m, downwards.
  static const freezingClearance = (watch: 300, elevated: 100, veto: 0);

  /// Cloud cover from this percentage raises attention.
  static const cloudPct = 80;

  /// Snowfall in an hour from this many cm excludes.
  static const snowCm = 1;

  /// Precipitation in an hour from this many mm excludes a demanding passage.
  static const wetComplexMm = 1;

  /// At or below this air temperature, °C, frost is possible.
  static const frostC = 0;

  /// Precipitation at or below this air temperature, °C, may freeze.
  static const nearFreezingC = 2;

  /// Visibility at or below this, m, on a demanding passage excludes it.
  static const fogVisibilityM = 1000;

  /// The level of [value] in bands that worsen upwards (gusts, heat).
  static Attention high(num value, Bands b) => value >= b.veto
      ? Attention.veto
      : value >= b.elevated
      ? Attention.elevated
      : value >= b.watch
      ? Attention.watch
      : Attention.observed;

  /// The level of [value] in bands that worsen downwards (cold, visibility).
  static Attention low(num value, Bands b) =>
      high(-value, (watch: -b.watch, elevated: -b.elevated, veto: -b.veto));
}

/// NWS wind chill formula in its stated domain, converted back to Celsius.
double? windChill(num c, num kmh) {
  final f = c * 1.8 + 32;
  final mph = kmh / 1.609344;
  if (f > 50 || mph <= 3) return null;
  final v = pow(mph, .16);
  return (35.74 + .6215 * f - 35.75 * v + .4275 * f * v - 32) / 1.8;
}

/// NOAA solar equations at noon for the Italian calendar date. No mountain skyline correction.
({DateTime rise, DateTime set})? daylight(String date, double latitude, double longitude) {
  final day = DateTime.tryParse('${date}T00:00:00Z');
  if (day == null ||
      !latitude.isFinite ||
      !longitude.isFinite ||
      latitude.abs() >= 90 ||
      longitude.abs() > 180) {
    return null;
  }
  final jan = DateTime.utc(day.year);
  final gamma =
      2 * pi * day.difference(jan).inDays / DateTime.utc(day.year + 1).difference(jan).inDays;
  final equation =
      229.18 *
      (.000075 +
          .001868 * cos(gamma) -
          .032077 * sin(gamma) -
          .014615 * cos(2 * gamma) -
          .040849 * sin(2 * gamma));
  final decl =
      .006918 -
      .399912 * cos(gamma) +
      .070257 * sin(gamma) -
      .006758 * cos(2 * gamma) +
      .000907 * sin(2 * gamma) -
      .002697 * cos(3 * gamma) +
      .00148 * sin(3 * gamma);
  final lat = latitude * pi / 180;
  final angle =
      acos(cos(90.833 * pi / 180) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)) * 180 / pi;
  if (!angle.isFinite) return null;
  DateTime event(double a) =>
      day.add(Duration(seconds: ((720 - 4 * (longitude + a) - equation) * 60).round()));
  return (rise: event(angle), set: event(-angle));
}
