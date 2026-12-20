/// Times as hikers read them: the device's local time.
library;

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _two(int n) => n.toString().padLeft(2, '0');

/// `14:05`, local time.
String clock(DateTime time) {
  final local = time.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// `Wed 2 Dec, 11:00`, local time.
String dayAndClock(DateTime time, {bool italian = false}) =>
    '${day(time, italian: italian)}, ${clock(time)}';

/// `Wed 2 Dec` (`mer 2 dic`), local time.
String day(DateTime time, {bool italian = false}) {
  final weekday = time.toLocal().weekday - 1;
  const days = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];
  return '${italian ? days[weekday] : _days[weekday]} ${dayMonth(time, italian: italian)}';
}

/// `2 Dec` (`2 dic`), local time.
String dayMonth(DateTime time, {bool italian = false}) {
  final local = time.toLocal();
  if (italian) {
    const months = [
      'gen',
      'feb',
      'mar',
      'apr',
      'mag',
      'giu',
      'lug',
      'ago',
      'set',
      'ott',
      'nov',
      'dic',
    ];
    return '${local.day} ${months[local.month - 1]}';
  }
  return '${local.day} ${_months[local.month - 1]}';
}
