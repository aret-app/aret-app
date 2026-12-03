/// How numbers are written on route cards: data only, never generated text.
library;

/// `45 min`, `5 h 30`.
String hoursMinutes(int minutes) => minutes < 60
    ? '$minutes min'
    : '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')}';

/// `8.0 km`.
String km(num metres, {bool italian = false}) {
  final value = (metres / 1000).toStringAsFixed(1);
  return '${italian ? value.replaceAll('.', ',') : value} km';
}

/// `841 m`.
String metresText(num metres) => '${metres.round()} m';

/// A GPX file name from a route's title: `aret-pania-della-croce-from-col-di-favilla.gpx`.
String gpxFileName(String title) {
  final slug = title
      .toLowerCase()
      .replaceAll(RegExp('[àáâä]'), 'a')
      .replaceAll(RegExp('[èéêë]'), 'e')
      .replaceAll(RegExp('[ìíîï]'), 'i')
      .replaceAll(RegExp('[òóôö]'), 'o')
      .replaceAll(RegExp('[ùúûü]'), 'u')
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return 'aret-$slug.gpx';
}
