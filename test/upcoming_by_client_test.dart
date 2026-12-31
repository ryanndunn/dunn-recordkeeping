import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/features/clients/clients_screen.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/client_jobs.dart';

SavedAddress client(String id) =>
    SavedAddress(id: id, name: id, address: 'a', hourlyRate: 75);

SessionRow row(SavedAddress c, String id, int day) {
  final start = DateTime(2027, 1, day, 9);
  return SessionRow(
    client: c,
    session: ClientJobEntry(
      state: ClientJobState.upcoming,
      start: start,
      scheduled: ScheduledJob(
        id: id,
        start: start,
        end: start.add(const Duration(hours: 3)),
      ),
    ),
    billing: SessionBilling.unbilled,
  );
}

void main() {
  test('upcoming sessions group by client, soonest client first', () {
    final ann = client('Ann');
    final bob = client('Bob');
    final cat = client('Cat');
    final rows = upcomingSessions(
      [
        row(bob, 'b2', 9),
        row(ann, 'a1', 5),
        row(cat, 'c1', 6),
        row(bob, 'b1', 4),
        row(ann, 'a2', 12),
      ],
      DateTime(2027, 1, 1),
      {'Ann', 'Bob', 'Cat'},
    );
    final groups = upcomingByClient(rows);
    expect(
      [
        for (final g in groups) [for (final r in g) r.session.scheduled!.id],
      ],
      [
        ['b1', 'b2'],
        ['a1', 'a2'],
        ['c1'],
      ],
    );
  });
}
