import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/features/upcoming/upcoming_screen.dart';
import 'package:mileage_log/models/lead.dart';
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

  test('upcoming consultations: clients waiting on one, and leads who '
      'booked, soonest first', () {
    final now = DateTime(2027, 1, 4, 12);
    final ann = SavedAddress(
      id: 'ann',
      name: 'Ann Lee',
      address: 'a',
      email: 'ann@example.com',
      storedStatus: ClientStatus.consultationScheduled,
      consultationAt: DateTime(2027, 1, 6, 10),
    );
    // Earlier today: still listed (marked passed on the page).
    final bo = SavedAddress(
      id: 'bo',
      name: 'Bo Ray',
      address: 'b',
      storedStatus: ClientStatus.consultation,
      consultationAt: DateTime(2027, 1, 4, 9),
    );
    // Yesterday's, and one for a client who's moved on: not listed.
    final cy = SavedAddress(
      id: 'cy',
      name: 'Cy Fox',
      address: 'c',
      storedStatus: ClientStatus.consultationScheduled,
      consultationAt: DateTime(2027, 1, 3, 9),
    );
    final di = SavedAddress(
      id: 'di',
      name: 'Di Moss',
      address: 'd',
      storedStatus: ClientStatus.policyDoc,
      consultationAt: DateTime(2027, 1, 8, 9),
    );
    const pat = Lead(
      id: 'p',
      submitted: '',
      name: 'Pat',
      email: 'Pat@Example.com',
    );
    // A lead who's also a client: listed once, as the client.
    const annLead = Lead(
      id: 'a',
      submitted: '',
      name: 'Ann',
      email: 'ann@example.com',
    );
    const quiet = Lead(
      id: 'q',
      submitted: '',
      name: 'Quinn',
      email: 'q@example.com',
    );
    final list = upcomingConsultations(
      clients: [ann, bo, cy, di],
      openLeads: [pat, annLead, quiet],
      booked: {
        'pat@example.com': DateTime(2027, 1, 5, 14),
        'ann@example.com': DateTime(2027, 1, 6, 10),
      },
      now: now,
    );
    expect([for (final c in list) c.name], ['Bo Ray', 'Pat', 'Ann Lee']);
    expect(list[1].lead, pat);
    expect(list[2].client, ann);
  });
}
