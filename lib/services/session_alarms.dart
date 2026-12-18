import '../models/place.dart';
import '../models/saved_address.dart';
import 'jobs.dart' show formatClock;

/// A reminder the phone gives at [at].
class SessionAlarm {
  const SessionAlarm({
    required this.key,
    required this.at,
    required this.title,
    required this.body,
  });

  /// "bookingId:leave" or "bookingId:wrap", to tell them apart.
  final String key;
  final DateTime at;
  final String title;
  final String body;

  /// The notification ID for it.
  int get id => key.hashCode & 0x7fffffff;
}

/// Where a booking's drive starts: the client's address of the session
/// before it that day (ending by its start), else [home].
Place? driveStart(
  SavedAddress client,
  ScheduledJob booking,
  List<(SavedAddress, ScheduledJob)> all,
  Place? home,
) {
  (SavedAddress, ScheduledJob)? before;
  for (final (c, b) in all) {
    final end = b.end ?? b.start;
    if (b.id == booking.id || !_sameDay(b.start, booking.start)) continue;
    if (end.isAfter(booking.start)) continue;
    if (before == null || end.isAfter(before.$2.end ?? before.$2.start)) {
      before = (c, b);
    }
  }
  return before == null ? home : before.$1.lastPlaceOf(before.$2);
}

/// The bookings from [now] for [days] days, each with its client, soonest
/// first.
List<(SavedAddress, ScheduledJob)> bookingsAhead(
  List<SavedAddress> clients,
  DateTime now, {
  int days = 7,
}) {
  final until = now.add(Duration(days: days));
  return [
    for (final c in clients)
      if (c.status != ClientStatus.archived)
        for (final b in c.scheduled)
          if (!b.undated &&
              (b.end ?? b.start).isAfter(now) &&
              b.start.isBefore(until))
            (c, b),
  ]..sort((a, b) => a.$2.start.compareTo(b.$2.start));
}

/// The phone's reminders for the coming week's sessions: when to leave
/// (the drive time from where the drive starts, plus [bufferMinutes]) and
/// [wrapUpMinutes] before each ends. [driveMinutes] gives known drive
/// times (null if unknown: then there's no "time to leave"). Only
/// reminders still ahead of [now].
List<SessionAlarm> sessionAlarms({
  required List<SavedAddress> clients,
  required DateTime now,
  required Place? home,
  required int? Function(Place from, Place to) driveMinutes,
  required int bufferMinutes,
  required int wrapUpMinutes,
  bool Function(ScheduledJob booking)? goes,
}) {
  // Only sessions this phone's person goes to (see goesTo).
  final ahead = [
    for (final cb in bookingsAhead(clients, now))
      if (goes?.call(cb.$2) ?? true) cb,
  ];
  final out = <SessionAlarm>[];
  for (final (c, b) in ahead) {
    final from = driveStart(c, b, ahead, home);
    final drive = from == null ? null : driveMinutes(from, c.placeOf(b));
    if (drive != null) {
      final leave = b.start.subtract(Duration(minutes: drive + bufferMinutes));
      if (leave.isAfter(now)) {
        out.add(
          SessionAlarm(
            key: '${b.id}:leave',
            at: leave,
            title: 'Time to leave for ${c.name}',
            body:
                'The session starts at ${formatClock(b.start)}. About '
                '$drive min to drive to ${c.placeOf(b).address.split(',').first}.',
          ),
        );
      }
    }
    final end = b.end;
    if (end != null) {
      final wrap = end.subtract(Duration(minutes: wrapUpMinutes));
      if (wrap.isAfter(now) && wrap.isAfter(b.start)) {
        out.add(
          SessionAlarm(
            key: '${b.id}:wrap',
            at: wrap,
            title: 'Wrap up with ${c.name}',
            body: 'The session ends at ${formatClock(end)}.',
          ),
        );
      }
    }
  }
  return out;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
