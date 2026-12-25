/// Experimental ARET decisions. See WEATHER_POLICY.md for provenance, units and limitations.
library;

import 'dart:math';

import 'route_rain.dart';

/// Ordinal observations, never a probability or a statement of safety.
enum Attention { observed, watch, elevated, veto }

/// Each boundary is inclusive in the direction of worsening conditions.
typedef Bands = ({num watch, num elevated, num veto});

/// Initial review policy. No production opt-in until specialist and team review.
abstract final class WeatherPolicy {
  static const version = '0.1-experimental';
  static const step = Duration(minutes: 30);
  static const reserve = Duration(minutes: 30);
  static const passageTolerance = Duration(minutes: 2);
  static const lead = Duration(minutes: 5);
  static const daylightReserve = Duration(minutes: 45);
  static const maxGapM = sampleStepM;
  static const steepPct = 25;
  static const longMinutes = 300;
  static const longDistanceM = 15000;
  static const climbM = 1000;
  static const descentM = 1200;
  static const complexGrades = {'EE', 'T3', 'T4', 'T5', 'T6'};
  static const specialistGrades = {'T4', 'T5', 'T6', 'EAI'};
  static const probability = (watch: 20, elevated: 35, veto: likelyPct);
  static const precipitation = (watch: 0.1, elevated: 1, veto: 5);
  static const wind = (watch: 20, elevated: 30, veto: 41);
  static const gust = (watch: 30, elevated: 45, veto: 60);
  static const heat = (watch: 25, elevated: 30, veto: 35);
  static const cold = (watch: 5, elevated: 0, veto: -10);
  static const chill = (watch: 0, elevated: -5, veto: -15);
  static const visibility = (watch: 3000, elevated: 1000, veto: 200);
  static const freezingClearance = (watch: 300, elevated: 100, veto: 0);
  static const cloudPct = 80;
  static const snowCm = 1;
  static const wetComplexMm = 1;
  static const frostC = 0;
  static const nearFreezingC = 2;
  static const fogVisibilityM = 1000;

  static Attention high(num value, Bands b) => value >= b.veto
      ? Attention.veto
      : value >= b.elevated
      ? Attention.elevated
      : value >= b.watch
      ? Attention.watch
      : Attention.observed;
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
