import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/app_settings.dart';
import 'package:mileage_log/models/job.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/models/team.dart';
import 'package:mileage_log/services/client_jobs.dart';
import 'package:mileage_log/services/session_alarms.dart';
import 'package:mileage_log/state/session_calendar.dart' show sessionEventFor;

const lead = TeamMember(
  id: 'lead',
  name: 'Alex',
  email: 'alex@example.com',
  goesByDefault: true,
);
const helper = TeamMember(id: 'help', name: 'Sam');
const team = [lead, helper];
const office = Place(label: 'Office', address: '1 Main St, Towson, MD');
const biz = BusinessSettings(team: team, address: office);

void main() {
  final home = const Place(label: 'Home', address: '1 Home Rd, Parkville');
  ScheduledJob booking(String id, List<String> people, {bool apart = false}) =>
      ScheduledJob(
        id: id,
        start: DateTime(2026, 12, 2, 9),
        end: DateTime(2026, 12, 2, 12),
        team: people,
        droveSeparately: apart,
      );
  SavedAddress client(List<ScheduledJob> bookings) => SavedAddress(
    id: 'c',
    name: 'Ann',
    address: '5 Elm St, Towson',
    hourlyRate: 75,
    scheduled: bookings,
  );

  test('the team and each session\'s team survive saving', () {
    final b = booking('b', ['lead', 'help'], apart: true);
    final again = ScheduledJob.fromJson(jsonDecode(jsonEncode(b.toJson())));
    expect(again.team, ['lead', 'help']);
    expect(again.droveSeparately, isTrue);
    expect(ScheduledJob.fromJson(booking('o', []).toJson()).team, isEmpty);

    final s = BusinessSettings.fromJson(jsonDecode(jsonEncode(biz.toJson())));
    expect(s.team, team);
    expect(const BusinessSettings().toJson().containsKey('team'), isFalse);
  });

  test('who\'s ticked for a new session', () {
    expect(defaultTeam(team), ['lead']);
    expect(defaultTeam([helper]), ['help'], reason: 'the first, if no one');
    expect(defaultTeam(const []), isEmpty);
  });

  test('a team of 2 doubles every part of the price', () {
    // Wednesday 3–6pm: 1 hour after 5pm.
    final b = ScheduledJob(
      id: 'b',
      start: DateTime(2026, 12, 2, 15),
      end: DateTime(2026, 12, 2, 18),
      team: const ['lead', 'help'],
    );
    final c = client([b]).copyWith(
      travel: TravelMeasure(
        from: office.address,
        to: '5 Elm St, Towson',
        minutes: 40,
        backMinutes: 40,
        miles: 25,
        freeMinutes: 30,
      ),
    );
    ClientJobEntry entry(ScheduledJob b) => ClientJobEntry(
      state: ClientJobState.upcoming,
      start: b.start,
      scheduled: b,
    );
    final solo = priceOf(c, entry(b.copyWith(team: ['lead'])), biz)!;
    final pair = priceOf(c, entry(b), biz)!;
    expect(solo.total, 225 + 10 + 25, reason: '3 h, 1 h night, 20 min drive');
    expect(pair.people, 2);
    expect(pair.base, 450);
    expect(pair.surchargeAmount, 20);
    expect(pair.travelAmount, 50);
    expect(pair.total, 520);
    expect(
      priceOf(c, entry(b.copyWith(team: [])), biz)!.total,
      solo.total,
      reason: 'a session with no team picked is one person',
    );
  });

  test('running over with a team bills each person', () {
    final b = booking('b', ['lead', 'help']);
    final c = client([b]);
    final ran = ClientJobEntry(
      state: ClientJobState.completed,
      start: b.start,
      job: Job(id: 'j', start: b.start),
      scheduled: b,
      withClient: const Duration(hours: 3, minutes: 40),
    );
    final bill = overtimeCharge(
      id: 'o',
      client: c,
      e: ran,
      over: const Duration(minutes: 40),
      biz: biz,
    );
    expect(bill.amount, 100, reason: '40 min at \$75, twice');
    expect(bill.description, 'Extra time on the 12/02/26 session (team of 2)');
  });

  test('alarms ring only on the phones of those going', () {
    final alone = booking('a', ['lead']);
    final both = booking(
      't',
      ['lead', 'help'],
    ).copyWith(start: DateTime(2026, 12, 3, 9), end: DateTime(2026, 12, 3, 12));
    final old = booking(
      'o',
      [],
    ).copyWith(start: DateTime(2026, 12, 4, 9), end: DateTime(2026, 12, 4, 12));
    List<String> ringsFor(String? me) => [
      for (final a in sessionAlarms(
        clients: [
          client([alone, both, old]),
        ],
        now: DateTime(2026, 12, 1),
        home: home,
        driveMinutes: (_, _) => 20,
        bufferMinutes: 10,
        wrapUpMinutes: 15,
        goes: (b) => goesTo(b, me),
      ))
        if (a.key.endsWith(':leave')) a.key.split(':').first,
    ];
    expect(ringsFor('lead'), ['a', 't', 'o']);
    expect(ringsFor('help'), ['t', 'o'], reason: 'not on the first');
    expect(ringsFor(null), ['a', 't', 'o'], reason: 'phone not set yet');
  });

  test('riding along, the drive is left to the driver\'s phone', () {
    final c = client([
      booking('t', ['help', 'lead']),
    ]);
    final there = c.placeOf(c.scheduled.single);
    bool rides(String? me, {List<SavedAddress>? clients, Place? to}) =>
        ridesAlong(
          from: home,
          to: to ?? there,
          at: DateTime(2026, 12, 2, 8, 50),
          clients: clients ?? [c],
          team: team,
          me: me,
        );
    expect(driverOf(c.scheduled.single, team), 'lead', reason: 'team order');
    expect(rides('help'), isTrue);
    expect(rides('lead'), isFalse, reason: 'the driver records it');
    expect(rides(null), isFalse);
    expect(
      ridesAlong(
        from: there,
        to: home,
        at: DateTime(2026, 12, 2, 12, 30),
        clients: [c],
        team: team,
        me: 'help',
      ),
      isTrue,
      reason: 'the drive home too',
    );
    expect(
      rides(
        'help',
        to: const Place(label: 'Elsewhere', address: '9 Other Rd'),
      ),
      isFalse,
    );
    final apart = client([
      booking('t', ['help', 'lead'], apart: true),
    ]);
    expect(rides('help', clients: [apart]), isFalse, reason: 'own car');
  });

  test('the calendar event names the team and invites them', () {
    final b = booking('t', ['help', 'lead']);
    final e = sessionEventFor(client([b]), b, team: team);
    expect(e.title, 'Organizing · Ann · Team of 2');
    expect(e.guests, ['alex@example.com'], reason: 'only those with email');
    expect(e.description, contains('Team: Alex & Sam'));
    expect(e.description, contains('× 2 people'));
    final solo = sessionEventFor(client([b]), b.copyWith(team: ['lead']));
    expect(solo.title, 'Organizing · Ann');
  });

  test('a removed member still counts, shown as removed', () {
    final b = booking('t', ['lead', 'gone']);
    expect(teamNames(b, team), 'Alex & Removed member');
    expect(peopleOn(b), 2);
  });
}
