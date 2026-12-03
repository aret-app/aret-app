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
String dayAndClock(DateTime time, {bool italian = false}) {
  final local = time.toLocal();
  if (italian) {
    const days = ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'];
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
    return '${days[local.weekday - 1]} ${local.day} ${months[local.month - 1]}, ${clock(local)}';
  }
  return '${_days[local.weekday - 1]} ${local.day} ${_months[local.month - 1]}, ${clock(local)}';
}

/// The next full hour after [now].
DateTime nextFullHour(DateTime now) =>
    DateTime(now.year, now.month, now.day, now.hour).add(const Duration(hours: 1));
