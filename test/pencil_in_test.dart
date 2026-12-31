import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/google_account.dart';
import 'package:mileage_log/services/google_calendar.dart';
import 'package:mileage_log/state/money_provider.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:mileage_log/state/session_calendar.dart';

import 'settings_sync_test.dart';

/// Keeps what's put on the calendar, by booking ID.
class FakeCalendarWriter implements SessionEventWriter {
  final events = <String, SessionEvent>{};

  @override
  Future<void> put(String calendarId, SessionEvent e) async =>
      events[e.bookingId] = e;

  @override
  Future<void> addIfNew(String calendarId, SessionEvent e) async =>
      events.putIfAbsent(e.bookingId, () => e);

  @override
  Future<void> remove(String calendarId, String bookingId) async =>
      events.remove(bookingId);
}

void main() {
  final hold = ScheduledJob(
    id: 'h1',
    start: DateTime(2026, 12, 2, 9),
    end: DateTime(2026, 12, 2, 12),
    notes: 'Waiting to hear back',
  );

  test('time pencilled in is saved with the client, apart from sessions', () {
    final c = SavedAddress(
      id: 'c',
      name: 'Ann Lee',
      address: '5 Pine Rd',
      holds: [hold],
    );
    final back = SavedAddress.fromJson(c.toJson());
    expect(back.holds.single.id, 'h1');
    expect(back.holds.single.end, DateTime(2026, 12, 2, 12));
    expect(back.holds.single.notes, 'Waiting to hear back');
    expect(back.scheduled, isEmpty);
    expect(
      SavedAddress.fromJson({'id': 'c', 'name': 'x', 'address': 'a'}).holds,
      isEmpty,
      reason: 'older saves',
    );
  });

  test('it goes on the sessions calendar, isn\'t a session, and becomes '
      'one in the same calendar event', () async {
    final writer = FakeCalendarWriter();
    final mac = await device(
      FakeRemote(),
      clock: () => DateTime(2026, 11, 20, 9),
      account: FakeAccount()..granted.add(calendarScope),
      calendarWriter: writer,
    );
    final biz = mac.read(settingsProvider).business;
    await mac
        .read(settingsProvider.notifier)
        .setBusiness(biz.copyWith(sessionsCalendarId: 'cal'));
    final clients = mac.read(addressesProvider.notifier);
    final added = await clients.add(
      name: 'Ann Lee',
      place: const Place(label: 'Home', address: '5 Pine Rd'),
    );
    await clients.replace(added.copyWith(holds: [hold]));
    final calendar = mac.read(sessionCalendarProvider.notifier);
    await calendar.changed('h1');
    expect(writer.events['h1']!.title, 'Ann Lee - Pencilled in');
    expect(writer.events['h1']!.description, contains('Not confirmed yet'));
    expect(mac.read(allSessionsProvider), isEmpty, reason: 'not billed');

    // Made a session with the same ID: the same event, now the session.
    final now = mac.read(addressesProvider).single;
    await clients.replace(
      now.copyWith(
        holds: const [],
        scheduled: [hold.copyWith(notes: '')],
      ),
    );
    await calendar.changed('h1');
    expect(writer.events['h1']!.title, 'Ann Lee - Organizing');
    expect(mac.read(allSessionsProvider), hasLength(1));

    // Taken off: off the calendar.
    await clients.replace(
      mac.read(addressesProvider).single.copyWith(scheduled: const []),
    );
    await calendar.changed('h1');
    expect(writer.events, isEmpty);
  });

  test('pencilled-in time shows on the calendar event as it is', () {
    final c = SavedAddress(
      id: 'c',
      name: 'Ann Lee',
      address: '5 Pine Rd',
      phone: '410-555-0100',
    );
    final e = holdEventFor(c, hold);
    expect(e.bookingId, 'h1');
    expect(e.start, hold.start);
    expect(e.end, hold.end);
    expect(e.location, '5 Pine Rd');
    expect(e.description, contains('Phone: 410-555-0100'));
    expect(e.description, contains('Waiting to hear back'));
  });
}
