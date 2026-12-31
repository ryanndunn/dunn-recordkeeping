import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Turns a clock time read from a spreadsheet into this device's time.
typedef SheetClock = DateTime Function(DateTime sheetTime);

DateTime _same(DateTime t) => t;

bool _loaded = false;

/// Google Forms writes each response's time in the spreadsheet's time zone
/// ([zone], like "America/Los_Angeles"), not the device's. This moves
/// those times to the device's time zone. An unknown or missing zone
/// leaves them as they are.
SheetClock sheetClock(String? zone) {
  if (zone == null || zone.isEmpty) return _same;
  if (!_loaded) {
    tzdata.initializeTimeZones();
    _loaded = true;
  }
  final tz.Location place;
  try {
    place = tz.getLocation(zone);
  } on Object {
    return _same;
  }
  return (t) {
    final there = tz.TZDateTime(
      place,
      t.year,
      t.month,
      t.day,
      t.hour,
      t.minute,
      t.second,
    );
    return DateTime.fromMillisecondsSinceEpoch(there.millisecondsSinceEpoch);
  };
}
