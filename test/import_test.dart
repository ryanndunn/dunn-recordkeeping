import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/features/import/import_plan.dart';
import 'package:mileage_log/features/import/import_sheet.dart';
import 'package:mileage_log/models/club_member.dart';
import 'package:mileage_log/models/money.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';

const home = Place(label: 'Home', address: '1 Home Rd', placeId: 'home');

Future<ImportPlan> plan(
  ImportSheet sheet, {
  List<SavedAddress> existing = const [],
}) {
  var n = 0;
  return planImport(
    sheet: sheet,
    existingClients: existing,
    existingPayments: const [],
    existingExpenses: const [],
    existingTrips: const [],
    home: home,
    lookUp: (a) async => a == 'Nowhere'
        ? null
        : Place(label: a.split(',').first, address: '$a, USA', placeId: a),
    measure: (from, to) async => 6.25,
    now: DateTime(2026, 12, 1, 10),
    newId: () => 'id${n++}',
  );
}

void main() {
  test('the blank template has nothing to import and no problems', () {
    final sheet = parseImport(
      readXlsx(File('docs/Import template.xlsx').readAsBytesSync()),
    );
    expect(sheet.isEmpty, isTrue, reason: 'example rows are skipped');
    expect(sheet.problems, isEmpty);
  });

  test('a file that is not a spreadsheet says so', () {
    expect(() => readXlsx([1, 2, 3]), throwsA(isA<ImportFileException>()));
  });

  test('dates and times typed as text', () {
    expect(parseSheetDate('3/12/2026'), DateTime(2026, 3, 12));
    expect(parseSheetDate('3/12/26'), DateTime(2026, 3, 12));
    expect(parseSheetDate('2026-03-12'), DateTime(2026, 3, 12));
    expect(parseSheetDate(46093), DateTime(2026, 3, 12));
    expect(parseSheetDate('soon'), isNull);
    expect(parseSheetTime('9:00 AM'), const Duration(hours: 9));
    expect(parseSheetTime('1:30 pm'), const Duration(hours: 13, minutes: 30));
    expect(parseSheetTime('10am'), const Duration(hours: 10));
    expect(parseSheetTime('12 AM'), Duration.zero);
    expect(parseSheetTime(0.5625), const Duration(hours: 13, minutes: 30));
  });

  test('a business keeps its main contact; a person is their own', () async {
    final sheet = ImportSheet()
      ..clients.addAll(const [
        ClientIn(row: 3, name: 'Acme Bakery', contactName: 'Pat Owner'),
        ClientIn(row: 4, name: 'Jane Smith', contactName: 'Jane Smith'),
        ClientIn(row: 5, name: 'Bob Jones'),
      ]);
    final p = await plan(sheet);
    expect(
      [for (final c in p.clients) c.primaryContact.name],
      ['Pat Owner', 'Jane Smith', 'Bob Jones'],
    );
    expect(p.clients[1].contactName, '', reason: 'same as the client');
  });

  test(
    'club members: one per email, and ones already in the club kept',
    () async {
      final sheet = parseImport({
        'Club members': const [
          SheetLine(1, ['People in the Dunn Club']),
          SheetLine(2, [
            'Email *',
            'Name',
            'Phone',
            'Joined',
            'Mailing list',
            'Notes',
          ]),
          SheetLine(3, ['pat@example.com', 'Example: Pat', null, null, 'Yes']),
          SheetLine(4, [
            'ann@example.com',
            'Ann Lee',
            '4105550100',
            46280,
            null,
            'Webinar fan',
          ]),
          SheetLine(5, ['bo@example.com', 'Bo Ray', null, '9/30/2026', 'No']),
          SheetLine(6, ['ANN@example.com', 'Ann again']),
          SheetLine(7, ['not an email', 'Cy']),
          SheetLine(8, ['old@example.com', 'Old Member']),
        ],
      });
      expect(sheet.isEmpty, isFalse);
      expect(sheet.members.map((m) => m.email), [
        'ann@example.com',
        'bo@example.com',
        'old@example.com',
      ]);
      final ann = sheet.members.first;
      expect(ann.phone, '4105550100');
      expect(ann.joined, DateTime(2026, 9, 15));
      expect(ann.mailingList, isTrue, reason: 'blank = Yes');
      expect(ann.notes, 'Webinar fan');
      expect(sheet.members[1].mailingList, isFalse);
      expect(sheet.members[1].joined, DateTime(2026, 9, 30));
      expect(sheet.problems, [
        contains(
          'Club members row 6: ANN@example.com is already on an earlier row',
        ),
        contains('Club members row 7: "not an email" isn\'t an email address'),
      ]);

      var n = 0;
      final p = await planImport(
        sheet: sheet,
        existingClients: const [],
        existingPayments: const [],
        existingExpenses: const [],
        existingTrips: const [],
        existingMembers: const [
          ClubMember(id: 'm1', email: 'Old@Example.com', name: 'Old Member'),
        ],
        home: home,
        lookUp: (_) async => null,
        measure: (_, _) async => 0,
        now: DateTime(2026, 12, 1),
        newId: () => 'id${n++}',
      );
      expect(p.members.map((m) => m.name), ['Ann Lee', 'Bo Ray']);
      expect(p.members.first.id, isNotEmpty);
      expect(p.isEmpty, isFalse);
      expect(
        p.problems,
        contains(
          contains('Club members row 8: old@example.com is already a member'),
        ),
      );
    },
  );

  group('a filled-in spreadsheet', () {
    late ImportSheet sheet;
    setUp(() {
      sheet = parseImport(
        readXlsx(File('test/fixtures/import_filled.xlsx').readAsBytesSync()),
      );
    });

    test('reads each tab, and lists rows it can\'t use', () {
      expect(sheet.clients.map((c) => c.name), [
        'Pat Doe',
        'Elm School',
        'Lost Person',
      ]);
      final pat = sheet.clients.first;
      expect(pat.rate, 80);
      expect(pat.phone, '4105550101', reason: 'a phone typed as a number');
      expect(pat.policiesSignedOn, DateTime(2026, 1, 8));
      expect(pat.pays, isTrue, reason: 'blank = pays');
      expect(pat.payment, PreferredPayment.venmo);
      expect(pat.taxReceipt, isTrue);
      final school = sheet.clients[1];
      expect(school.pays, isFalse);
      expect(school.payment, isNull);
      expect(school.status, ClientStatus.active, reason: 'blank = Active');
      expect(school.rate, 75);
      expect(school.large, isTrue);
      expect(school.signs, isFalse);
      expect(sheet.clients[2].status, ClientStatus.policyDoc);

      expect(sheet.sessions, hasLength(4));
      expect(sheet.sessions[0].start, DateTime(2026, 3, 12, 13, 30));
      expect(sheet.sessions[0].method, PaymentMethod.stripeCard);
      expect(sheet.sessions[1].start, DateTime(2026, 4, 2, 9));
      expect(sheet.sessions[2].start, DateTime(2026, 4, 9, 10));
      expect(sheet.sessions[2].status, BillingStatus.billed);

      expect(sheet.expenses.single.category, ExpenseCategory.supplies);
      expect(sheet.drives, hasLength(3));
      expect(sheet.problems, [
        contains('Clients row 7: "Pat Doe" is already on an earlier row'),
        contains('Other contacts row 5: "Nobody" isn\'t on the Clients tab'),
        contains('Sessions row 8: Date "not a date"'),
        contains('Expenses row 5: Category "Snacks"'),
      ]);
    });

    test('becomes clients with sessions, payments and drives', () async {
      final p = await plan(sheet);
      final pat = p.clients.firstWhere((c) => c.name == 'Pat Doe');
      expect(pat.address, '1 Test Ln, Towson, MD, USA');
      expect(pat.placeId, isNotNull, reason: 'found on the map');
      expect(pat.storedStatus, ClientStatus.active);
      expect(pat.locations.single.label, 'Storage unit');
      expect(pat.locations.single.placeId, isNotNull);

      expect(pat.scheduled, hasLength(3));
      final paid = pat.billing[pat.scheduled[0].id]!;
      expect(paid.status, BillingStatus.paid);
      expect(paid.amount, 240);
      expect(paid.paidOn, DateTime(2026, 3, 14));
      expect(paid.method, PaymentMethod.stripeCard);
      expect(
        pat.scheduled[0].end,
        DateTime(2026, 3, 12, 16, 30),
        reason: '3 hours',
      );
      // To bill: no billing record yet.
      expect(pat.billing[pat.scheduled[1].id], isNull);
      // Booked ahead.
      expect(pat.scheduled[2].start, DateTime(2027, 1, 15, 9));
      expect(pat.billing[pat.scheduled[2].id], isNull);

      final school = p.clients.firstWhere((c) => c.name == 'Elm School');
      expect(school.largeSite, isTrue);
      expect(school.primarySigns, isFalse);
      expect(school.contacts.single.name, 'Principal Lee');
      expect(school.contacts.single.signsPolicies, isTrue);
      expect(school.primaryPays, isFalse);
      expect(school.contacts.single.pays, isTrue);
      expect(school.contacts.single.payment, PreferredPayment.check);
      expect(school.contacts.single.taxReceipt, isTrue);
      expect(school.defaultPayer.name, 'Principal Lee');
      expect(pat.primaryPayment, PreferredPayment.venmo);
      expect(pat.primaryTaxReceipt, isTrue);
      final billed = school.scheduled.single;
      expect(
        billed.end,
        DateTime(2026, 4, 9, 12),
        reason: '\$150 at \$75/hr is 2 hours',
      );
      expect(school.billing[billed.id]!.status, BillingStatus.billed);

      expect(p.notOnMap, {'Lost Person'});
      expect(
        p.clients.firstWhere((c) => c.name == 'Lost Person').placeId,
        isNull,
      );

      expect(p.payments.single.amount, 100);
      expect(p.expenses.single.amount, 19.99);

      expect(p.trips, hasLength(2));
      expect(p.trips[0].from, home);
      expect(p.trips[0].to.label, 'Pat Doe');
      expect(p.trips[0].miles, 6.3, reason: 'worked out, one decimal');
      expect(p.trips[1].miles, 8.4, reason: 'as typed');
      expect(p.trips[1].date.isAfter(p.trips[0].date), isTrue);
      expect(
        p.problems,
        contains(contains('Mileage row 6: couldn\'t find "Nowhere"')),
      );
    });

    test('clients already in the app are left alone', () async {
      final p = await plan(
        sheet,
        existing: const [
          SavedAddress(id: 'x', name: 'pat doe', address: '1 Test Ln'),
        ],
      );
      expect(p.clients.map((c) => c.name), ['Elm School', 'Lost Person']);
      expect(p.problems, contains(contains('Already in the app')));
    });
  });
}
