/// Local calendar days as `YYYY-MM-DD` strings, the form the server speaks.
/// No time zone maths: a day is a label.
library;

const List<String> _dow = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _month = [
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

/// `2026-11-24` for a local date (time of day ignored).
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final RegExp _dayRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Null when [s] is not a real `YYYY-MM-DD` day.
DateTime? parseDay(Object? s) {
  if (s is! String) return null;
  final m = _dayRe.firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final out = DateTime(y, mo, d);
  return out.year == y && out.month == mo && out.day == d ? out : null;
}

/// [day] moved by [n] calendar days (DST-safe: built from y/m/d).
DateTime addDays(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

/// The local date of [now], time dropped.
DateTime dateOnly(DateTime now) => DateTime(now.year, now.month, now.day);

/// "Tue 24 Nov". Never an ISO date on screen.
String dayWords(DateTime d) =>
    '${_dow[d.weekday - 1]} ${d.day} ${_month[d.month - 1]}';

/// "Mon".."Sun".
String shortWeekday(DateTime d) => _dow[d.weekday - 1];

/// One letter, "M".."S".
String weekdayLetter(DateTime d) => _dow[d.weekday - 1][0];
