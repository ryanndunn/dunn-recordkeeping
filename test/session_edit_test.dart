import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/business_settings.dart';
import 'package:mileage_log/models/job.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/models/trip.dart';
import 'package:mileage_log/services/client_jobs.dart';
import 'package:mileage_log/services/jobs.dart';

const home = Place(label: 'Home', address: '1 Home Rd', placeId: 'h');
const dump = Place(label: 'Donation center', address: '5 Gift Way');
const jane = SavedAddress(
  id: 'j',
  name: 'Jane',
  address: '9 Elm St',
  placeId: 'elm',
  hourlyRate: 80,
  locations: [
    ClientLocation(id: 's', label: 'Storage unit', address: '8 Depot Rd'),
  ],
);
const storage = Place(label: 'Jane (Storage unit)', address: '8 Depot Rd');
const bob = Place(label: 'Bob', address: '2 Oak St', placeId: 'oak');

Trip trip(String id, Place from, Place to, int hour, double miles) => Trip(
  id: id,
  date: DateTime(2026, 11, 10, hour),
  from: from,
  to: to,
  miles: miles,
);

bool isJane(Place p) => p.placeId == 'elm' || p.address == '8 Depot Rd';

void main() {
  test('drives are there, between their addresses, during and back', () {
    final day = [
      trip('a', home, bob, 7, 4), // another client first
      trip('b', bob, jane.toPlace(), 9, 10),
      trip('c', jane.toPlace(), storage, 11, 3),
      trip('d', storage, dump, 12, 2),
      trip('e', dump, storage, 13, 2),
      trip('f', storage, home, 15, 12),
      trip('g', home, bob, 17, 4), // after: not this session
    ];
    final legs = clientDrives(day, isJane);
    expect([for (final d in legs) d.trip.id], ['b', 'c', 'd', 'e', 'f']);
    expect(
      [for (final d in legs) d.leg],
      [
        DriveLeg.there,
        DriveLeg.between,
        DriveLeg.during,
        DriveLeg.during,
        DriveLeg.back,
      ],
    );
    expect(clientDrives([trip('x', home, bob, 9, 1)], isJane), isEmpty);
  });

  test('a session edit round-trips with the client', () {
    final edit = SessionEdit(
      start: DateTime(2026, 11, 10, 9, 15),
      end: DateTime(2026, 11, 10, 12),
      time: const Duration(hours: 2, minutes: 30),
      miles: 18.5,
      notes: 'Left early',
    );
    final back = SavedAddress.fromJson(
      jane.copyWith(sessionEdits: {'job1': edit}).toJson(),
    );
    expect(back.sessionEdits['job1'], edit);
    expect(const SessionEdit().isEmpty, isTrue);
    expect(SavedAddress.fromJson(jane.toJson()).sessionEdits, isEmpty);
  });

  group('a recorded session', () {
    final job = Job(
      id: 'job1',
      start: DateTime(2026, 11, 10, 8, 30),
      end: DateTime(2026, 11, 10, 16),
      clients: const ['Jane'],
    );
    final trips = [
      trip('t1', home, jane.toPlace(), 9, 10),
      trip('t2', jane.toPlace(), storage, 11, 3),
      trip('t3', storage, home, 15, 12),
    ];
    final now = DateTime(2026, 11, 20);
    List<ClientJobEntry> list(SavedAddress c) => clientJobs(
      client: c,
      jobs: [summarizeJob(job, trips, now)],
      trips: trips,
      now: now,
    );

    test('has its own drives, totalled', () {
      final s = list(jane).single;
      expect(
        [for (final d in s.drives) d.leg],
        [DriveLeg.there, DriveLeg.between, DriveLeg.back],
      );
      expect(s.driveMiles, 25);
      expect(s.edit, isNull);
    });

    test('an edit changes its times, miles, notes and amount', () {
      final before = list(jane).single;
      final edited = list(
        jane.copyWith(
          sessionEdits: {
            'job1': SessionEdit(
              start: DateTime(2026, 11, 10, 9),
              end: DateTime(2026, 11, 10, 12),
              miles: 30,
              notes: 'Parking was far',
            ),
          },
        ),
      ).single;
      expect(edited.start, DateTime(2026, 11, 10, 9));
      expect(edited.time, const Duration(hours: 3));
      expect(edited.timeEdited, isTrue);
      expect(edited.driveMiles, 30);
      expect(edited.notes, 'Parking was far');
      expect(edited.recorded?.start, before.start, reason: 'kept');
      expect(edited.billingKeys, before.billingKeys, reason: 'same session');
      expect(
        sessionAmount(jane, edited, const BusinessSettings()),
        240,
        reason: '3 hours at \$80',
      );
    });

    test('a billed time wins over the start and end', () {
      final edited = list(
        jane.copyWith(
          sessionEdits: {
            'job1': const SessionEdit(time: Duration(hours: 1, minutes: 30)),
          },
        ),
      ).single;
      expect(edited.time, const Duration(hours: 1, minutes: 30));
      expect(sessionAmount(jane, edited, const BusinessSettings()), 120);
    });
  });
}
