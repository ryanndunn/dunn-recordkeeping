import 'dart:convert';

import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:http/http.dart' as http;

/// One of the user's Google calendars.
class CalendarInfo {
  const CalendarInfo({
    required this.id,
    required this.name,
    required this.color,
    this.selected = true,
    this.canWrite = false,
  });

  final String id;
  final String name;

  /// ARGB, from the calendar's color in Google Calendar.
  final int color;

  /// Shown in Google Calendar's own list (checked).
  final bool selected;

  /// Events can be added to it (you own it, or it's shared with you to
  /// change).
  final bool canWrite;
}

/// An event on one of the user's calendars.
class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.location = '',
    this.link,
    this.guests = const [],
    this.busy = true,
    this.sessionId,
  });

  final String id;
  final String calendarId;
  final String title;

  /// Local times. For all-day events, midnight of the first day and of the
  /// day after the last.
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String location;

  /// The event in Google Calendar.
  final Uri? link;

  /// Guests' email addresses, lowercase (e.g. who booked a consultation).
  final List<String> guests;

  /// Shows as busy (not "free") in Google Calendar.
  final bool busy;

  /// The booking it's for, if the app put it on the calendar.
  final String? sessionId;
}

/// A session as it goes on the sessions calendar.
class SessionEvent {
  const SessionEvent({
    required this.bookingId,
    required this.title,
    required this.start,
    required this.end,
    this.location = '',
    this.description = '',
    this.guests = const [],
  });

  final String bookingId;

  /// Email addresses invited (the team going), so it's on their calendars.
  final List<String> guests;
  final String title;
  final DateTime start;
  final DateTime end;
  final String location;
  final String description;
}

/// The Google Calendar event ID for booking [bookingId]: the same on every
/// device, so a session is never put on the calendar twice. (Google allows
/// the letters a–v and digits; hex fits.)
String sessionEventId(String bookingId) {
  final hex = StringBuffer('dunn');
  for (final b in utf8.encode(bookingId)) {
    hex.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return hex.toString();
}

/// Writing sessions to a calendar.
abstract class SessionEventWriter {
  /// Adds [e], or updates it if it's there (even if removed before).
  Future<void> put(String calendarId, SessionEvent e);

  /// Adds [e] only if it has never been on the calendar.
  Future<void> addIfNew(String calendarId, SessionEvent e);

  /// Removes booking [bookingId]'s event, if there is one.
  Future<void> remove(String calendarId, String bookingId);
}

/// Google refused to change the calendar because the app may only read it
/// (access granted by an older version): connect again to fix.
class CalendarReadOnlyException implements Exception {
  const CalendarReadOnlyException();
}

/// Reads the user's calendars and their events.
abstract class CalendarSource {
  Future<List<CalendarInfo>> calendars();

  /// Events on [calendarIds] overlapping [from]–[to], single occurrences
  /// (repeating events expanded).
  Future<List<CalendarEvent>> events(
    List<String> calendarIds,
    DateTime from,
    DateTime to,
  );
}

int _parseColor(String? hex) {
  final h = (hex ?? '').replaceAll('#', '');
  final v = int.tryParse(h, radix: 16);
  return v == null || h.length != 6 ? 0xFF039BE5 : 0xFF000000 | v;
}

class GoogleCalendarSource implements CalendarSource, SessionEventWriter {
  GoogleCalendarSource(http.Client client) : _api = gcal.CalendarApi(client);

  final gcal.CalendarApi _api;

  @override
  Future<List<CalendarInfo>> calendars() async {
    final list = await _api.calendarList.list(minAccessRole: 'reader');
    return [
      for (final c in list.items ?? const <gcal.CalendarListEntry>[])
        if (c.id != null && c.hidden != true)
          CalendarInfo(
            id: c.id!,
            name: c.summaryOverride ?? c.summary ?? c.id!,
            color: _parseColor(c.backgroundColor),
            selected: c.selected ?? false,
            canWrite: c.accessRole == 'owner' || c.accessRole == 'writer',
          ),
    ];
  }

  @override
  Future<List<CalendarEvent>> events(
    List<String> calendarIds,
    DateTime from,
    DateTime to,
  ) async {
    final results = await Future.wait([
      for (final id in calendarIds) _eventsOf(id, from, to),
    ]);
    return [for (final r in results) ...r];
  }

  Future<List<CalendarEvent>> _eventsOf(
    String calendarId,
    DateTime from,
    DateTime to,
  ) async {
    final out = <CalendarEvent>[];
    String? page;
    do {
      final list = await _api.events.list(
        calendarId,
        timeMin: from.toUtc(),
        timeMax: to.toUtc(),
        singleEvents: true,
        orderBy: 'startTime',
        maxResults: 250,
        pageToken: page,
      );
      for (final e in list.items ?? const <gcal.Event>[]) {
        if (e.status == 'cancelled') continue;
        final event = _event(calendarId, e);
        if (event != null) out.add(event);
      }
      page = list.nextPageToken;
    } while (page != null && out.length < 1000);
    return out;
  }

  static CalendarEvent? _event(String calendarId, gcal.Event e) {
    final s = e.start;
    final en = e.end;
    if (s == null || en == null) return null;
    final allDay = s.date != null;
    final start = allDay ? s.date! : s.dateTime?.toLocal();
    final end = allDay ? en.date! : en.dateTime?.toLocal();
    if (start == null || end == null) return null;
    return CalendarEvent(
      id: e.id ?? '${start.millisecondsSinceEpoch}',
      calendarId: calendarId,
      title: (e.summary ?? '').trim().isEmpty ? '(No title)' : e.summary!,
      start: allDay ? DateTime(start.year, start.month, start.day) : start,
      end: allDay ? DateTime(end.year, end.month, end.day) : end,
      allDay: allDay,
      location: e.location ?? '',
      link: e.htmlLink == null ? null : Uri.tryParse(e.htmlLink!),
      guests: [
        for (final a in e.attendees ?? const <gcal.EventAttendee>[])
          if (a.email != null && a.self != true) a.email!.trim().toLowerCase(),
      ],
      busy: e.transparency != 'transparent',
      sessionId: e.extendedProperties?.private?[_sessionKey],
    );
  }

  static const _sessionKey = 'dunnSession';

  static gcal.Event _toGoogle(SessionEvent e) => gcal.Event(
    summary: e.title,
    location: e.location,
    description: e.description,
    // Always sent, so someone taken off the team comes off the event.
    attendees: [for (final g in e.guests) gcal.EventAttendee(email: g)],
    start: gcal.EventDateTime(dateTime: e.start.toUtc()),
    end: gcal.EventDateTime(dateTime: e.end.toUtc()),
    status: 'confirmed',
    extendedProperties: gcal.EventExtendedProperties(
      private: {_sessionKey: e.bookingId},
    ),
  );

  static Never _rethrow(gcal.DetailedApiRequestError e) {
    final m = '${e.message}'.toLowerCase();
    if (e.status == 403 &&
        (m.contains('scope') || m.contains('insufficient'))) {
      throw const CalendarReadOnlyException();
    }
    throw e;
  }

  @override
  Future<void> put(String calendarId, SessionEvent e) async {
    final id = sessionEventId(e.bookingId);
    try {
      // No emails to the team: the event just shows on their calendars.
      await _api.events.patch(
        _toGoogle(e),
        calendarId,
        id,
        sendUpdates: 'none',
      );
    } on gcal.DetailedApiRequestError catch (err) {
      if (err.status != 404) _rethrow(err);
      try {
        await _api.events.insert(
          _toGoogle(e)..id = id,
          calendarId,
          sendUpdates: 'none',
        );
      } on gcal.DetailedApiRequestError catch (err) {
        _rethrow(err);
      }
    }
  }

  @override
  Future<void> addIfNew(String calendarId, SessionEvent e) async {
    try {
      await _api.events.insert(
        _toGoogle(e)..id = sessionEventId(e.bookingId),
        calendarId,
        sendUpdates: 'none',
      );
    } on gcal.DetailedApiRequestError catch (err) {
      // 409: it's there, or was removed (cancelled) and stays removed.
      if (err.status != 409) _rethrow(err);
    }
  }

  @override
  Future<void> remove(String calendarId, String bookingId) async {
    try {
      await _api.events.delete(calendarId, sessionEventId(bookingId));
    } on gcal.DetailedApiRequestError catch (err) {
      if (err.status != 404 && err.status != 410) _rethrow(err);
    }
  }
}

/// Open time on [day]: its [open] hours (minutes after midnight, or none),
/// minus [busy] times. Each opening is at least [minimum] long.
List<({DateTime start, DateTime end})> openings(
  DateTime day,
  ({int start, int end})? open,
  List<({DateTime start, DateTime end})> busy, {
  Duration minimum = const Duration(minutes: 30),
}) {
  if (open == null || open.end <= open.start) return const [];
  var free = [
    (
      start: DateTime(day.year, day.month, day.day, 0, open.start),
      end: DateTime(day.year, day.month, day.day, 0, open.end),
    ),
  ];
  for (final b in busy) {
    free = [
      for (final f in free) ...[
        if (!b.end.isAfter(f.start) || !b.start.isBefore(f.end))
          f
        else ...[
          if (b.start.isAfter(f.start)) (start: f.start, end: b.start),
          if (b.end.isBefore(f.end)) (start: b.end, end: f.end),
        ],
      ],
    ];
  }
  return [
    for (final f in free)
      if (f.end.difference(f.start) >= minimum) f,
  ];
}

/// Where timed items go side by side: for each item (by index), its column
/// and how many columns its overlapping group uses.
List<({int column, int columns})> layoutOverlaps(
  List<({DateTime start, DateTime end})> items,
) {
  final order = [for (var i = 0; i < items.length; i++) i]
    ..sort((a, b) {
      final s = items[a].start.compareTo(items[b].start);
      return s != 0 ? s : items[b].end.compareTo(items[a].end);
    });
  final result = List.filled(items.length, (column: 0, columns: 1));
  var group = <int>[];
  var columnEnds = <DateTime>[];
  DateTime? groupEnd;

  void closeGroup() {
    for (final i in group) {
      result[i] = (column: result[i].column, columns: columnEnds.length);
    }
    group = [];
    columnEnds = [];
    groupEnd = null;
  }

  for (final i in order) {
    final item = items[i];
    if (groupEnd != null && !item.start.isBefore(groupEnd!)) closeGroup();
    var col = columnEnds.indexWhere((end) => !item.start.isBefore(end));
    if (col == -1) {
      col = columnEnds.length;
      columnEnds.add(item.end);
    } else {
      columnEnds[col] = item.end;
    }
    result[i] = (column: col, columns: 1);
    group.add(i);
    if (groupEnd == null || item.end.isAfter(groupEnd!)) groupEnd = item.end;
  }
  closeGroup();
  return result;
}
