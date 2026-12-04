import '../models/saved_address.dart';
import 'google_calendar.dart';

/// Upcoming events with guests (consultations booked through the
/// appointment schedule, say), as each guest's email → the soonest start.
/// The app's own session events don't count.
Map<String, DateTime> bookedByEmail(List<CalendarEvent> events, DateTime now) {
  final out = <String, DateTime>{};
  for (final e in events) {
    if (e.sessionId != null || e.allDay || !e.end.isAfter(now)) continue;
    for (final g in e.guests) {
      final was = out[g];
      if (was == null || e.start.isBefore(was)) out[g] = e.start;
    }
  }
  return out;
}

/// When [client] (or one of their contacts) is booked in [booked], the
/// soonest; null if not.
DateTime? bookedFor(SavedAddress client, Map<String, DateTime> booked) {
  DateTime? soonest;
  for (final p in client.everyone) {
    final at = booked[p.email.trim().toLowerCase()];
    if (at != null && (soonest == null || at.isBefore(soonest))) soonest = at;
  }
  return soonest;
}

/// Clients waiting on a consultation (new, or pending one) who've booked
/// one, and clients whose booked consultation moved: each updated to
/// Consultation scheduled at the booked time.
List<SavedAddress> consultationsBooked(
  List<SavedAddress> clients,
  Map<String, DateTime> booked,
) => [
  for (final c in clients)
    if (c.status == ClientStatus.newClient ||
        c.status == ClientStatus.consultation ||
        c.status == ClientStatus.consultationScheduled)
      if (bookedFor(c, booked) case final at?)
        if (c.status != ClientStatus.consultationScheduled ||
            c.consultationAt != at)
          c.copyWith(
            status: ClientStatus.consultationScheduled,
            consultationAt: at,
          ),
];
