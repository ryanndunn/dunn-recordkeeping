import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../models/saved_address.dart';
import '../models/team.dart';
import '../services/google_account.dart';
import '../services/google_calendar.dart';
import '../services/jobs.dart' show formatHours;
import '../widgets/ledger_table.dart' show money;
import 'providers.dart';

/// Writes sessions with a client that has calendar access (overridden in
/// tests).
final sessionEventWriterFactoryProvider =
    Provider<SessionEventWriter Function(http.Client)>(
      (ref) =>
          (client) => GoogleCalendarSource(client),
    );

/// The booking [b] of [client] as it goes on the calendar. Its [team]
/// members with an email are guests, so it's on their calendars too.
SessionEvent sessionEventFor(
  SavedAddress client,
  ScheduledJob b, {
  List<TeamMember> team = const [],
}) {
  final payer = client.payer(client.sessionEdits[b.id]?.payerId);
  final end = b.end ?? b.start.add(const Duration(hours: 3));
  final going = teamOn(b, team);
  return SessionEvent(
    bookingId: b.id,
    title:
        '${client.name} - Organizing'
        '${going.length > 1 ? ' · Team of ${going.length}' : ''}',
    guests: [
      for (final m in going)
        if (m.email.trim().isNotEmpty) m.email.trim(),
    ],
    start: b.start,
    end: end,
    location: client.placeOf(b).address,
    description: [
      if (going.isNotEmpty)
        'Team: ${teamNames(b, team)}'
            '${going.length > 1 && b.droveSeparately ? ' (driving separately)' : ''}',
      if (client.stopsOf(b).length > 1)
        'Addresses: ${[for (final l in client.stopsOf(b)) l == null ? client.address : '${l.label}: ${l.address}'].join(' → ')}',
      '${formatHours(end.difference(b.start))} at '
          '${money(client.hourlyRate)}/hour'
          '${going.length > 1 ? ' × ${going.length} people' : ''}',
      'Paying: ${payer.name}'
          '${payer.paysHow.isEmpty ? '' : ' (${payer.paysHow})'}',
      if (client.phone.isNotEmpty) 'Phone: ${client.phone}',
      if (b.notes.isNotEmpty) b.notes,
      'Added by Dunn Record Keeping',
    ].join('\n'),
  );
}

/// Time pencilled in for [client] as it goes on the calendar: their name,
/// marked not confirmed. Making it a session updates the same event.
SessionEvent holdEventFor(SavedAddress client, ScheduledJob h) => SessionEvent(
  bookingId: h.id,
  title: '${client.name} - Pencilled in',
  start: h.start,
  end: h.end ?? h.start.add(const Duration(hours: 3)),
  location: client.address,
  description: [
    'Not confirmed yet: pencilled in, not a session.',
    if (client.phone.isNotEmpty) 'Phone: ${client.phone}',
    if (h.notes.isNotEmpty) h.notes,
    'Added by Dunn Record Keeping',
  ].join('\n'),
);

class SessionCalendarState {
  const SessionCalendarState({this.waiting = 0, this.readOnly = false});

  /// Changes not on the calendar yet (no access on this device, or
  /// offline).
  final int waiting;

  /// Google said the app may only read the calendar: connect again.
  final bool readOnly;
}

final sessionCalendarProvider =
    NotifierProvider<SessionCalendar, SessionCalendarState>(
      SessionCalendar.new,
    );

/// Keeps the sessions calendar (picked in Settings) in step with bookings
/// made, moved and cancelled on this device. Changes wait here until this
/// device has calendar access, so none are lost.
class SessionCalendar extends Notifier<SessionCalendarState> {
  List<TeamMember> get _team => ref.read(settingsProvider).business.team;

  static const _key = 'calendar_pending_v1';
  bool _busy = false;
  bool _again = false;

  @override
  SessionCalendarState build() =>
      SessionCalendarState(waiting: _pending().length);

  Set<String> _pending() {
    final raw = ref.read(localStoreProvider).recordsRaw(_key);
    if (raw == null) return {};
    try {
      return {for (final id in jsonDecode(raw) as List) '$id'};
    } catch (_) {
      return {};
    }
  }

  Future<void> _setPending(Set<String> ids) async {
    await ref
        .read(localStoreProvider)
        .setRecordsRaw(_key, jsonEncode([...ids]));
    state = SessionCalendarState(waiting: ids.length, readOnly: state.readOnly);
  }

  String? get _calendarId =>
      ref.read(settingsProvider).business.sessionsCalendarId;

  Future<SessionEventWriter?> _writer() async {
    final account = ref.read(googleAccountServiceProvider);
    if (account == null) return null;
    final client = await account.access(calendarScope);
    return client == null
        ? null
        : ref.read(sessionEventWriterFactoryProvider)(client);
  }

  /// Booking [bookingId] was added, moved, changed or cancelled here.
  Future<void> changed(String bookingId) async {
    if (_calendarId == null) return;
    await _setPending({..._pending(), bookingId});
    await flush();
  }

  /// Every upcoming booking, e.g. after picking the sessions calendar.
  Future<void> addAllUpcoming() async {
    final now = ref.read(clockProvider)();
    await _setPending({
      ..._pending(),
      for (final c in ref.read(addressesProvider)) ...[
        for (final b in c.scheduled)
          if (!b.undated && b.start.isAfter(now)) b.id,
        for (final h in c.holds)
          if (h.start.isAfter(now)) h.id,
      ],
    });
    await flush();
  }

  /// Events are titled "Client - Organizing" now (they were "Organizing ·
  /// Client"): once, every upcoming one is put again with the new title.
  static const _titlesKey = 'calendar_titles_v';
  static const _titlesVersion = '2';

  Future<void> retitleOnce() async {
    if (_calendarId == null) return;
    final store = ref.read(localStoreProvider);
    if (store.recordsRaw(_titlesKey) == _titlesVersion) return;
    await store.setRecordsRaw(_titlesKey, _titlesVersion);
    await addAllUpcoming();
  }

  /// Sends waiting changes, if this device has calendar access.
  Future<void> flush() async {
    if (_busy) {
      _again = true;
      return;
    }
    final calendarId = _calendarId;
    if (calendarId == null) return;
    _busy = true;
    try {
      do {
        _again = false;
        final pending = _pending();
        if (pending.isEmpty) break;
        final writer = await _writer();
        if (writer == null) break;
        final done = <String>{};
        try {
          for (final id in pending) {
            final event = _eventFor(id);
            // Cancelled, postponed with no date yet, or no longer
            // pencilled in: off the calendar.
            if (event == null) {
              await writer.remove(calendarId, id);
            } else {
              await writer.put(calendarId, event);
            }
            done.add(id);
          }
          if (state.readOnly) {
            state = SessionCalendarState(waiting: state.waiting);
          }
        } on CalendarReadOnlyException {
          state = SessionCalendarState(waiting: state.waiting, readOnly: true);
        } catch (_) {
          // Offline or refused: try again on the next change or refresh.
        }
        await _setPending(_pending().difference(done));
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  /// Puts upcoming bookings between [from] and [to] that aren't among
  /// [events] (loaded from the sessions calendar) on it, e.g. ones booked
  /// on a device without calendar access. Never brings back a cancelled
  /// one.
  Future<void> fillMissing(
    List<CalendarEvent> events,
    DateTime from,
    DateTime to,
  ) async {
    final calendarId = _calendarId;
    if (calendarId == null || _busy) return;
    final there = {
      for (final e in events)
        if (e.calendarId == calendarId) e.id,
    };
    final now = ref.read(clockProvider)();
    bool wanted(ScheduledJob b) =>
        !b.undated &&
        b.start.isAfter(now) &&
        !b.start.isBefore(from) &&
        b.start.isBefore(to) &&
        !there.contains(sessionEventId(b.id)) &&
        !_pending().contains(b.id);
    final missing = [
      for (final c in ref.read(addressesProvider))
        if (c.status != ClientStatus.archived) ...[
          for (final b in c.scheduled)
            if (wanted(b)) sessionEventFor(c, b, team: _team),
          for (final h in c.holds)
            if (wanted(h)) holdEventFor(c, h),
        ],
    ];
    if (missing.isEmpty) return;
    final writer = await _writer();
    if (writer == null) return;
    try {
      for (final e in missing) {
        await writer.addIfNew(calendarId, e);
      }
    } on CalendarReadOnlyException {
      state = SessionCalendarState(waiting: state.waiting, readOnly: true);
    } catch (_) {
      // Tried again next time the calendar loads.
    }
  }

  /// What booking or pencilled-in time [id] puts on the calendar now
  /// (null: nothing).
  SessionEvent? _eventFor(String id) {
    for (final c in ref.read(addressesProvider)) {
      for (final b in c.scheduled) {
        if (b.id == id) {
          return b.undated ? null : sessionEventFor(c, b, team: _team);
        }
      }
      for (final h in c.holds) {
        if (h.id == id) return holdEventFor(c, h);
      }
    }
    return null;
  }
}
