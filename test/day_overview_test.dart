import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/features/upcoming/day_overview.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/client_jobs.dart';

SavedAddress client(String name, {List<ScheduledJob> holds = const []}) =>
    SavedAddress(
      id: name,
      name: name,
      address: '1 Main St, Towson, MD',
      hourlyRate: 75,
      holds: holds,
    );

SessionRow session(
  SavedAddress c,
  DateTime start, {
  int hours = 2,
  ClientJobState state = ClientJobState.upcoming,
}) => SessionRow(
  client: c,
  session: ClientJobEntry(
    state: state,
    start: start,
    scheduled: ScheduledJob(
      id: '${c.id}-$start',
      start: start,
      end: start.add(Duration(hours: hours)),
    ),
  ),
  billing: SessionBilling.unbilled,
);

List<(String, DayItemKind, DayItemState)> summary(DayOverview o) => [
  for (final i in o.items) (i.name, i.kind, i.state),
];

void main() {
  test('with nothing today, the next day anything is booked', () {
    final pat = client('Pat');
    final o = dayOverview(
      sessions: [session(pat, DateTime(2027, 1, 5, 9))],
      clients: [pat],
      consultations: [
        (
          at: DateTime(2027, 1, 2, 10),
          name: 'Bo Ray',
          client: null,
          lead: null,
        ),
      ],
      now: DateTime(2026, 12, 31, 21),
    );
    expect(o.day, DateTime(2027, 1, 2));
    expect(o.todayDone, 0);
    expect(summary(o), [
      ('Bo Ray', DayItemKind.consultation, DayItemState.next),
    ]);
  });

  test('during a work day: what is done, ongoing, next and later', () {
    final ann = client('Ann');
    final bo = client(
      'Bo',
      holds: [
        ScheduledJob(
          id: 'h',
          start: DateTime(2027, 1, 4, 17),
          end: DateTime(2027, 1, 4, 18),
        ),
      ],
    );
    final cy = client('Cy');
    final o = dayOverview(
      sessions: [
        // Recorded and finished.
        session(ann, DateTime(2027, 1, 4, 8), state: ClientJobState.completed),
        // Booked 12–3, and it's 1.
        session(cy, DateTime(2027, 1, 4, 12), hours: 3),
        // Tomorrow's: not shown.
        session(ann, DateTime(2027, 1, 5, 9)),
      ],
      clients: [ann, bo, cy],
      consultations: [
        (
          at: DateTime(2027, 1, 4, 15, 30),
          name: 'Dee',
          client: null,
          lead: null,
        ),
      ],
      now: DateTime(2027, 1, 4, 13),
    );
    expect(o.day, DateTime(2027, 1, 4));
    expect(summary(o), [
      ('Ann', DayItemKind.session, DayItemState.done),
      ('Cy', DayItemKind.session, DayItemState.ongoing),
      ('Dee', DayItemKind.consultation, DayItemState.next),
      ('Bo', DayItemKind.pencilled, DayItemState.later),
    ]);
  });

  test('a session booked for earlier today and not recorded counts as done '
      'once its time is over; one being recorded is ongoing', () {
    final ann = client('Ann');
    final bo = client('Bo');
    final o = dayOverview(
      sessions: [
        session(ann, DateTime(2027, 1, 4, 8)),
        session(bo, DateTime(2027, 1, 4, 9), state: ClientJobState.inProgress),
      ],
      clients: [ann, bo],
      consultations: const [],
      now: DateTime(2027, 1, 4, 12),
    );
    expect(summary(o), [
      ('Ann', DayItemKind.session, DayItemState.done),
      ('Bo', DayItemKind.session, DayItemState.ongoing),
    ]);
  });

  test('once today is all done, the next work day', () {
    final ann = client('Ann');
    final o = dayOverview(
      sessions: [
        session(ann, DateTime(2027, 1, 4, 9)),
        session(ann, DateTime(2027, 1, 7, 10)),
        session(ann, DateTime(2027, 1, 7, 14)),
      ],
      clients: [ann],
      consultations: [
        (at: DateTime(2027, 1, 4, 12), name: 'Dee', client: null, lead: null),
      ],
      now: DateTime(2027, 1, 4, 16),
    );
    expect(o.day, DateTime(2027, 1, 7));
    expect(o.todayDone, 2);
    expect(summary(o), [
      ('Ann', DayItemKind.session, DayItemState.next),
      ('Ann', DayItemKind.session, DayItemState.later),
    ]);
  });

  test('a consultation lasts half an hour', () {
    final o = dayOverview(
      sessions: const [],
      clients: const [],
      consultations: [
        (at: DateTime(2027, 1, 4, 10), name: 'Dee', client: null, lead: null),
      ],
      now: DateTime(2027, 1, 4, 10, 20),
    );
    expect(summary(o), [
      ('Dee', DayItemKind.consultation, DayItemState.ongoing),
    ]);
  });

  test('nothing booked ahead', () {
    final o = dayOverview(
      sessions: const [],
      clients: const [],
      consultations: const [],
      now: DateTime(2027, 1, 4, 10),
    );
    expect(o.day, isNull);
    expect(o.items, isEmpty);
  });
}
