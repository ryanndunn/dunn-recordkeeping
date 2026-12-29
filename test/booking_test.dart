import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mileage_log/features/payments/send_bill_dialog.dart';
import 'package:mileage_log/features/sessions/session_badges.dart';
import 'package:mileage_log/features/settings/business_settings_section.dart';
import 'package:mileage_log/models/app_settings.dart';
import 'package:mileage_log/models/job.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/client_jobs.dart';
import 'package:mileage_log/services/client_list.dart'
    show nextBooking, nextScheduledJob;
import 'package:mileage_log/services/consultations.dart';
import 'package:mileage_log/services/google_calendar.dart';
import 'package:mileage_log/services/ledger.dart';
import 'package:mileage_log/services/pricing.dart';
import 'package:mileage_log/services/session_alarms.dart';
import 'package:mileage_log/state/session_calendar.dart' show sessionEventFor;
import 'package:mileage_log/state/travel_measures.dart';
import 'package:mileage_log/widgets/ledger_table.dart' show ledgerSortKey;

/// Where travel fees are measured from in these tests.
const office = Place(label: 'Office', address: '1 Main St, Towson, MD');
const biz = BusinessSettings(address: office);

typedef PricedFee = ({bool has, double travel, double total});

/// A drive [there] minutes out and [back] minutes home, 30 minutes free.
TravelMeasure far(int there, int back) => TravelMeasure(
  from: office.address,
  to: '1 Far Rd',
  minutes: there,
  miles: 30,
  backMinutes: back,
  freeMinutes: 30,
);

ClientJobEntry upcoming(DateTime start, Duration length, {SessionEdit? edit}) =>
    ClientJobEntry(
      state: ClientJobState.upcoming,
      start: start,
      scheduled: ScheduledJob(id: 'b1', start: start, end: start.add(length)),
      edit: edit,
    );

void main() {
  group('night and weekend surcharge', () {
    test('only the hours after 5pm on a weekday', () {
      // Wednesday 3pm to 6pm.
      expect(
        surchargeMinutes(
          DateTime(2026, 12, 2, 15),
          DateTime(2026, 12, 2, 18),
          nightFrom: 17 * 60,
        ),
        60,
      );
      expect(
        surchargeMinutes(
          DateTime(2026, 12, 2, 9),
          DateTime(2026, 12, 2, 12),
          nightFrom: 17 * 60,
        ),
        0,
      );
    });

    test('every hour on a weekend', () {
      // Saturday 9 to noon.
      expect(
        surchargeMinutes(
          DateTime(2026, 12, 5, 9),
          DateTime(2026, 12, 5, 12),
          nightFrom: 17 * 60,
        ),
        180,
      );
    });

    test('a session past midnight into Saturday', () {
      // Friday 10pm to Saturday 1am: 2 night hours, then 1 weekend hour.
      expect(
        surchargeMinutes(
          DateTime(2026, 12, 4, 22),
          DateTime(2026, 12, 5, 1),
          nightFrom: 17 * 60,
        ),
        180,
      );
    });
  });

  group('travel fee', () {
    test('minutes of driving at the hourly rate', () {
      expect(travelFee(20, 75), 25);
      expect(travelFee(0, 75), 0);
    });

    test('the average drive there and back, less 30 minutes each way', () {
      // 45 there and 55 back: 50 on average, 20 over each way.
      expect(far(45, 55).extraMinutes, 40);
      expect(travelFee(far(45, 55).extraMinutes, 75), 50);
      // 25 there and 40 back: 32.5 on average, 2.5 over each way.
      expect(far(25, 40).extraMinutes, 5);
      expect(far(20, 30).extraMinutes, 0, reason: 'within 30 each way');
      expect(far(30, 30).extraMinutes, 0);
    });
  });

  group('price of a session', () {
    final near = SavedAddress(id: 'c', name: 'Ann', address: '1 Near St');
    // 35 there and 45 back: 20 minutes charged, $25 at $75.
    final away = near.copyWith(travel: far(35, 45));

    test('hours at the rate on a weekday morning', () {
      final e = upcoming(DateTime(2026, 12, 2, 9), const Duration(hours: 3));
      final p = priceOf(near, e, biz)!;
      expect(p.base, 225);
      expect(p.hasSurcharge, isFalse);
      expect(p.hasTravelFee, isFalse);
      expect(sessionAmount(near, e, biz), 225);
    });

    test('with the surcharge and the travel fee', () {
      // Saturday 9 to noon, 20 minutes of driving at $75.
      final e = upcoming(DateTime(2026, 12, 5, 9), const Duration(hours: 3));
      final p = priceOf(away, e, biz)!;
      expect(p.surcharge, 30);
      expect(p.travel, 25);
      expect(p.total, 280);
    });

    test('fees taken off the session, or off for the client', () {
      final e = upcoming(
        DateTime(2026, 12, 5, 9),
        const Duration(hours: 3),
        edit: const SessionEdit(surcharge: false, travelFee: false),
      );
      final p = priceOf(away, e, biz)!;
      expect(p.hasSurcharge, isTrue, reason: 'still shown, to turn back on');
      expect(p.surcharge, 0);
      expect(p.travel, 0);
      expect(p.total, 225);
      final noFee = away.copyWith(noTravelFee: true);
      final e2 = upcoming(DateTime(2026, 12, 2, 9), const Duration(hours: 3));
      expect(priceOf(noFee, e2, biz)!.hasTravelFee, isFalse);
    });

    test('fees off in Settings', () {
      final e = upcoming(DateTime(2026, 12, 5, 9), const Duration(hours: 3));
      final off = biz.copyWith(surchargeOn: false, travelOn: false);
      expect(priceOf(away, e, off)!.total, 225);
    });

    test('once paid, what was received', () {
      final e = upcoming(DateTime(2026, 12, 5, 9), const Duration(hours: 3));
      final paid = away.copyWith(
        billing: {
          'b1': const SessionBilling(status: BillingStatus.paid, amount: 250),
        },
      );
      expect(sessionAmount(paid, e, biz), 250);
    });
  });

  group('bills for extras and overtime', () {
    final charge = ClientCharge(
      id: 'x1',
      date: DateTime(2026, 11, 20),
      description: 'Researched storage units',
      amount: 50,
      minutes: 40,
    );
    final ann = SavedAddress(
      id: 'c',
      name: 'Ann',
      address: '1 Near St',
      charges: [charge],
      scheduled: [
        ScheduledJob(
          id: 'b1',
          start: DateTime(2026, 11, 18, 14),
          end: DateTime(2026, 11, 18, 17),
        ),
      ],
    );

    test('a bill for extras lists as its own row', () {
      final rows = clientJobs(
        client: ann,
        jobs: const [],
        trips: const [],
        now: DateTime(2026, 11, 25),
      );
      final extra = rows.firstWhere((r) => r.isCharge);
      expect(extra.billingKeys, ['x1']);
      expect(extra.time, const Duration(minutes: 40));
      expect(sessionAmount(ann, extra, biz), 50);
      expect(priceOf(ann, extra, biz), isNull);
    });

    test('running over: rounded to 5 minutes, at least 10', () {
      ClientJobEntry done(Duration withClient) => ClientJobEntry(
        state: ClientJobState.completed,
        start: DateTime(2026, 11, 18, 14),
        job: Job(id: 'j', start: DateTime(2026, 11, 18, 13, 30)),
        scheduled: ann.scheduled.single,
        withClient: withClient,
      );
      final ran = done(const Duration(hours: 3, minutes: 38));
      expect(overtimeOf(ann, ran), const Duration(minutes: 40));
      expect(
        overtimeOf(ann, done(const Duration(hours: 3, minutes: 8))),
        isNull,
      );

      // Billing it: 40 minutes at $75, 40 of them after 5pm at $10/hour.
      final bill = overtimeCharge(
        id: 'o1',
        client: ann,
        e: ran,
        over: const Duration(minutes: 40),
        biz: biz,
      );
      expect(bill.amount, 56.67);
      expect(bill.sessionKey, 'b1');
      expect(bill.description, 'Extra time on the 11/18/26 session');
      final billed = ann.copyWith(charges: [...ann.charges, bill]);
      expect(overtimeOf(billed, ran), isNull, reason: 'billed already');

      // Giving it.
      final given = ClientJobEntry(
        state: ClientJobState.completed,
        start: ran.start,
        job: ran.job,
        scheduled: ran.scheduled,
        withClient: ran.withClient,
        edit: const SessionEdit(overtimeGiven: true),
      );
      expect(overtimeOf(ann, given), isNull);
    });

    test('paid extras show in the ledger by what they were for', () {
      final paid = ann.copyWith(
        billing: {
          'x1': SessionBilling(
            status: BillingStatus.paid,
            paidOn: DateTime(2026, 11, 22),
          ),
        },
      );
      final p = allPayments(clients: [paid], manual: const []).single;
      expect(p.amount, 50);
      expect(p.description, 'Extra: Researched storage units 11/20/26');
    });
  });

  group('ready check', () {
    final pending = SavedAddress(
      id: 'c',
      name: 'Ann',
      address: 'a',
      storedStatus: ClientStatus.policyDoc,
    );

    test('needs the policy doc and the pre-pay', () {
      expect(stillNeeded(pending, BillingStatus.needToBill), [
        'policy doc',
        'pre-pay',
      ]);
      final signed = pending.copyWith(policiesSignedOn: DateTime(2026, 11, 1));
      expect(stillNeeded(signed, BillingStatus.paid), isEmpty);
    });

    test('flagged when it is within 3 days', () {
      final now = DateTime(2026, 12, 1, 9);
      SessionRow row(DateTime start) => SessionRow(
        client: pending,
        session: upcoming(start, const Duration(hours: 3)),
        billing: const SessionBilling(),
        amount: 225,
      );
      expect(needsAttention(row(DateTime(2026, 12, 3, 9)), now), isTrue);
      expect(needsAttention(row(DateTime(2026, 12, 10, 9)), now), isFalse);
    });
  });

  group('paying contacts', () {
    final bob = SavedAddress(
      id: 'c',
      name: 'Bob Jones',
      address: 'a',
      email: 'bob@example.com',
      primaryPayment: PreferredPayment.check,
      contacts: const [
        ClientContact(
          id: 'a',
          name: 'Ann Jones',
          email: 'ann@example.com',
          pays: true,
          payment: PreferredPayment.venmo,
          taxReceipt: true,
        ),
      ],
    );

    test('the client pays unless picked otherwise', () {
      expect(bob.defaultPayer.id, SavedAddress.primaryContactId);
      expect(bob.payers.map((p) => p.id), [SavedAddress.primaryContactId, 'a']);
      expect(bob.copyWith(primaryPays: false).defaultPayer.id, 'a');
      expect(bob.payer('gone').id, SavedAddress.primaryContactId);
      expect(bob.contacts.single.paysHow, 'Venmo · tax receipt');
    });

    test('the bill goes to whoever pays for the session', () {
      final e = upcoming(DateTime(2026, 12, 2, 9), const Duration(hours: 3));
      expect(billRecipient(bob, e).id, SavedAddress.primaryContactId);
      final picked = upcoming(
        DateTime(2026, 12, 2, 9),
        const Duration(hours: 3),
        edit: const SessionEdit(payerId: 'a'),
      );
      expect(billRecipient(bob, picked).id, 'a');
      expect(payerOf(bob, picked).payment?.method, PaymentMethod.venmo);
    });

    test('pre-pay and extras wording', () {
      final e = upcoming(DateTime(2026, 12, 2, 9), const Duration(hours: 3));
      expect(
        billMessage(name: 'Ann Jones', session: e, amount: 225),
        'Hi Ann, your organizing session on 12/02/26 is booked. Here\'s the '
        'pre-payment (\$225). Thank you!',
      );
      final extra = ClientJobEntry(
        state: ClientJobState.completed,
        start: DateTime(2026, 11, 20),
        charge: ClientCharge(
          id: 'x',
          date: DateTime(2026, 11, 20),
          description: 'Researched storage units',
          amount: 50,
        ),
      );
      expect(
        billMessage(name: 'Ann', session: extra, amount: 50, link: 'L'),
        'Hi Ann, here\'s the bill for extra work on 11/20/26: Researched '
        'storage units (\$50). You can pay here: L',
      );
    });

    test('kept through JSON, and older clients load unchanged', () {
      final again = SavedAddress.fromJson(
        jsonDecode(jsonEncode(bob.toJson())) as Map<String, dynamic>,
      );
      expect(again.primaryPayment, PreferredPayment.check);
      expect(again.contacts.single.pays, isTrue);
      expect(again.contacts.single.payment, PreferredPayment.venmo);
      expect(again.contacts.single.taxReceipt, isTrue);
      final old = SavedAddress.fromJson({
        'id': 'o',
        'name': 'Old',
        'address': 'a',
      });
      expect(old.primaryPays, isTrue);
      expect(old.primaryPayment, isNull);
      expect(old.charges, isEmpty);
      expect(old.travel, isNull);
      expect(old.toJson().containsKey('primaryPays'), isFalse);
    });
  });

  test('business settings: JSON, and the defaults', () {
    final b = biz.copyWith(
      surchargePerHour: 15,
      sessionsCalendarId: 'cal',
      openHours: const {DateTime.saturday: OpenHours(600, 840)},
    );
    final again = BusinessSettings.fromJson(
      jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>,
    );
    expect(again.surchargePerHour, 15);
    expect(again.sessionsCalendarId, 'cal');
    expect(again.openHours, const {DateTime.saturday: OpenHours(600, 840)});
    expect(BusinessSettings.fromJson(const {}).nightFrom, 17 * 60);
    final from = BusinessSettings(stripeFrom: DateTime(2026, 12, 21));
    expect(
      BusinessSettings.fromJson(
        jsonDecode(jsonEncode(from.toJson())) as Map<String, dynamic>,
      ).stripeFrom,
      DateTime(2026, 12, 21),
    );
    expect(BusinessSettings.fromJson(const {}).stripeFrom, isNull);
    expect(from.copyWith(clearStripeFrom: true).stripeFrom, isNull);
    expect(describeOpenHours(biz.openHours), 'Mon–Fri 9:00 AM – 5:00 PM');
    // The business address, where travel fees are measured from.
    final withOffice = BusinessSettings.fromJson(
      jsonDecode(jsonEncode(biz.toJson())) as Map<String, dynamic>,
    );
    expect(withOffice.address, office);
    expect(withOffice.travelFrom, office.address);
    expect(BusinessSettings.fromJson(const {}).address, isNull);
    expect(
      BusinessSettings.fromJson(const {'travelFrom': 'Parkville, MD'})
          .travelFrom,
      '',
      reason: 'the old starting point is not the business address',
    );
    expect(biz.copyWith(clearAddress: true).address, isNull);
  });

  test('extra expenses are billed with the session, once', () {
    final c = SavedAddress(
      id: 'c',
      name: 'Ann',
      address: '1 Elm St',
      hourlyRate: 75,
    );
    final start = DateTime(2026, 12, 2, 9);
    const bins = SessionExtra(id: 'x1', description: 'Bins', amount: 42.5);
    const labels = SessionExtra(id: 'x2', description: 'Labels', amount: 7.25);
    final edit = const SessionEdit(travelAmount: 10, extras: [bins, labels]);
    final price = priceOf(
      c,
      upcoming(start, const Duration(hours: 3), edit: edit),
      biz,
    )!;
    expect(edit.extrasTotal, 49.75);
    expect(price.extras, 49.75);
    // $225 for the time, $10 travel, $49.75 bought.
    expect(price.total, 284.75);
    expect(
      SessionEdit.fromJson(
        jsonDecode(jsonEncode(edit.toJson())) as Map<String, dynamic>,
      ),
      edit,
    );
    expect(const SessionEdit().toJson().containsKey('extras'), isFalse);
    final fewer = edit.withExtras(const [bins]);
    expect(fewer.extras, [bins]);
    expect(fewer.travelAmount, 10, reason: 'the rest stays');
    expect(
      edit.withChoices(payerId: 'p', surcharge: null, travelFee: null).extras,
      [bins, labels],
    );
    expect(const SessionEdit(extras: [bins]).isEmpty, isFalse);
  });

  test('a travel fee typed in replaces the one worked out', () {
    final c = SavedAddress(
      id: 'c',
      name: 'Ann',
      address: '1 Far Rd',
      hourlyRate: 75,
    ).copyWith(travel: far(40, 40));
    final start = DateTime(2026, 12, 2, 9);
    PricedFee fee(SessionEdit? edit, [BusinessSettings b = biz]) {
      final p = priceOf(
        c,
        upcoming(start, const Duration(hours: 3), edit: edit),
        b,
      )!;
      return (has: p.hasTravelFee, travel: p.travel, total: p.total);
    }

    // 10 minutes over each way: 20 minutes at $75.
    expect(fee(null), (has: true, travel: 25.0, total: 250.0));
    expect(fee(const SessionEdit(travelAmount: 40)), (
      has: true,
      travel: 40.0,
      total: 265.0,
    ));
    expect(fee(const SessionEdit(travelAmount: 0)), (
      has: true,
      travel: 0.0,
      total: 225.0,
    ));
    // Typed in, it's charged even with no drive measured.
    expect(
      fee(
        const SessionEdit(travelAmount: 15),
        biz.copyWith(clearAddress: true),
      ),
      (has: true, travel: 15.0, total: 240.0),
    );
    // Drives measured from another address don't count.
    expect(
      fee(
        null,
        biz.copyWith(
          address: const Place(label: 'New', address: '2 Rd'),
        ),
      ),
      (has: false, travel: 0.0, total: 225.0),
    );
    final edit = const SessionEdit(travelAmount: 12.5);
    expect(
      SessionEdit.fromJson(
        jsonDecode(jsonEncode(edit.toJson())) as Map<String, dynamic>,
      ),
      edit,
    );
    expect(
      edit
          .withChoices(payerId: null, surcharge: null, travelFee: null)
          .travelAmount,
      12.5,
      reason: 'kept unless changed',
    );
    expect(
      edit
          .withChoices(
            payerId: null,
            surcharge: null,
            travelFee: null,
            travelAmount: () => null,
          )
          .travelAmount,
      isNull,
    );
  });

  test('travel is measured again when the address or settings change', () {
    final c = SavedAddress(id: 'c', name: 'Ann', address: '1 Far Rd');
    expect(needsTravelMeasure(c, office.address, 30), isTrue);
    final measured = c.copyWith(travel: far(40, 40));
    expect(needsTravelMeasure(measured, office.address, 30), isFalse);
    expect(needsTravelMeasure(measured, '2 New Office Rd', 30), isTrue);
    expect(needsTravelMeasure(measured, office.address, 20), isTrue);
    // Measured before drives back were: measured again.
    final oneWay = TravelMeasure.fromJson({
      'from': office.address,
      'to': '1 Far Rd',
      'minutes': 40,
      'miles': 25,
      'extraMiles': 5,
      'free': 30,
    });
    expect(oneWay.backMinutes, isNull);
    expect(
      needsTravelMeasure(c.copyWith(travel: oneWay), office.address, 30),
      isTrue,
    );
    expect(
      needsTravelMeasure(
        measured.copyWith(address: '2 New St'),
        office.address,
        30,
      ),
      isTrue,
    );
    const l = ClientLocation(id: 'l', label: 'Storage unit', address: '9 St');
    expect(needsLocationMeasure(c, l, office.address, 30), isTrue);
    final lm = l.copyWith(
      travel: const TravelMeasure(
        from: '1 Main St, Towson, MD',
        to: '9 St',
        minutes: 40,
        miles: 25,
        backMinutes: 50,
        freeMinutes: 30,
      ),
    );
    expect(needsLocationMeasure(c, lm, office.address, 30), isFalse);
    expect(
      ClientLocation.fromJson(
        jsonDecode(jsonEncode(lm.toJson())) as Map<String, dynamic>,
      ).travel?.extraMinutes,
      30,
    );
  });

  group('consultations booked on the calendar', () {
    final now = DateTime(2026, 12, 1, 9);
    CalendarEvent event(DateTime start, List<String> guests, {String? id}) =>
        CalendarEvent(
          id: 'e',
          calendarId: 'cal',
          title: 'Consultation',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          guests: guests,
          sessionId: id,
        );

    test('matched by email, soonest first', () {
      final booked = bookedByEmail([
        event(DateTime(2026, 12, 9, 10), ['ann@example.com']),
        event(DateTime(2026, 12, 5, 10), ['ann@example.com']),
        event(DateTime(2026, 11, 20, 10), ['old@example.com']),
        event(DateTime(2026, 12, 6, 10), ['bo@example.com'], id: 'b1'),
      ], now);
      expect(booked, {'ann@example.com': DateTime(2026, 12, 5, 10)});

      final clients = [
        SavedAddress(
          id: '1',
          name: 'Ann',
          address: 'a',
          email: 'Ann@Example.com',
          storedStatus: ClientStatus.newClient,
        ),
        SavedAddress(
          id: '2',
          name: 'Active Ann',
          address: 'a',
          storedStatus: ClientStatus.active,
          contacts: const [
            ClientContact(id: 'x', name: 'Ann', email: 'ann@example.com'),
          ],
        ),
      ];
      final changed = consultationsBooked(clients, booked);
      expect(changed.single.id, '1');
      expect(changed.single.status, ClientStatus.consultationScheduled);
      expect(changed.single.consultationAt, DateTime(2026, 12, 5, 10));
      expect(consultationsBooked(changed, booked), isEmpty, reason: 'once');
    });
  });

  test('open time: open hours less busy times', () {
    final day = DateTime(2026, 12, 2);
    final free = openings(
      day,
      (start: 9 * 60, end: 17 * 60),
      [
        (start: DateTime(2026, 12, 2, 10), end: DateTime(2026, 12, 2, 12)),
        (start: DateTime(2026, 12, 2, 16, 45), end: DateTime(2026, 12, 2, 18)),
      ],
    );
    expect(free, [
      (start: DateTime(2026, 12, 2, 9), end: DateTime(2026, 12, 2, 10)),
      (start: DateTime(2026, 12, 2, 12), end: DateTime(2026, 12, 2, 16, 45)),
    ]);
    expect(openings(day, null, const []), isEmpty, reason: 'closed');
  });

  group('phone reminders', () {
    const home = Place(label: 'Home', address: '9 Home St');
    final ann = SavedAddress(
      id: 'a',
      name: 'Ann',
      address: '1 Elm St, Parkville',
      scheduled: [
        ScheduledJob(
          id: 'm',
          start: DateTime(2026, 12, 2, 9),
          end: DateTime(2026, 12, 2, 12),
        ),
      ],
    );
    final bo = SavedAddress(
      id: 'b',
      name: 'Bo',
      address: '2 Oak St, Towson',
      scheduled: [
        ScheduledJob(
          id: 'n',
          start: DateTime(2026, 12, 2, 13),
          end: DateTime(2026, 12, 2, 16),
        ),
      ],
    );

    test('when to leave, from home or the session before, and to wrap up', () {
      final alarms = sessionAlarms(
        clients: [ann, bo],
        now: DateTime(2026, 12, 1, 20),
        home: home,
        driveMinutes: (from, to) => from.address == home.address ? 20 : 25,
        bufferMinutes: 10,
        wrapUpMinutes: 15,
      );
      expect(
        [for (final a in alarms) '${a.key} ${a.at}'],
        [
          'm:leave ${DateTime(2026, 12, 2, 8, 30)}',
          'm:wrap ${DateTime(2026, 12, 2, 11, 45)}',
          'n:leave ${DateTime(2026, 12, 2, 12, 25)}',
          'n:wrap ${DateTime(2026, 12, 2, 15, 45)}',
        ],
      );
      expect(alarms.first.title, 'Time to leave for Ann');
    });

    test('only reminders still ahead', () {
      final alarms = sessionAlarms(
        clients: [ann],
        now: DateTime(2026, 12, 2, 10),
        home: home,
        driveMinutes: (_, _) => 20,
        bufferMinutes: 10,
        wrapUpMinutes: 15,
      );
      expect(alarms.map((a) => a.key), ['m:wrap']);
    });
  });

  group('session status, and sessions with no date yet', () {
    final now = DateTime(2026, 11, 19, 9);
    // Planned on 11/1 with no date; booked for Saturday 11/21.
    final undated = ScheduledJob(
      id: 'u',
      start: DateTime(2026, 11, 1, 9),
      end: DateTime(2026, 11, 1, 12),
      undated: true,
    );
    final dated = ScheduledJob(
      id: 'd',
      start: DateTime(2026, 11, 21, 9),
      end: DateTime(2026, 11, 21, 12),
    );
    final client = SavedAddress(
      id: 'c',
      name: 'Pat',
      address: '1 Elm St, Parkville, MD 21234',
      scheduled: [dated, undated],
    );
    List<ClientJobEntry> jobsOf(SavedAddress c) =>
        clientJobs(client: c, jobs: const [], trips: const [], now: now);

    test('a session with no date stays upcoming, first, as Not scheduled', () {
      final jobs = jobsOf(client);
      expect([for (final j in jobs) j.scheduled!.id], ['u', 'd']);
      expect(jobs.first.state, ClientJobState.upcoming, reason: 'not past');
      expect(jobs.first.progress, SessionProgress.notScheduled);
      expect(jobs.last.progress, SessionProgress.scheduled);
      final rows = [
        for (final j in jobs.reversed)
          SessionRow(
            client: client,
            session: j,
            billing: billingFor(client, j),
          ),
      ]..sort(upcomingOrder);
      expect(rows.first.session.undated, isTrue);
    });

    test('statuses follow the session', () {
      final start = DateTime(2026, 11, 18, 9);
      expect(
        ClientJobEntry(state: ClientJobState.inProgress, start: start).progress,
        SessionProgress.inProgress,
      );
      expect(
        ClientJobEntry(state: ClientJobState.completed, start: start).progress,
        SessionProgress.completed,
      );
    });

    test('no weekend surcharge, calendar, reminders or red flag until '
        'it has a date', () {
      final sat = ScheduledJob(
        id: 'w',
        start: DateTime(2026, 11, 21, 9),
        end: DateTime(2026, 11, 21, 12),
        undated: true,
      );
      final entry = ClientJobEntry(
        state: ClientJobState.upcoming,
        start: sat.start,
        scheduled: sat,
      );
      final price = priceOf(client, entry, biz)!;
      expect(price.nightMinutes, 0);
      expect(price.total, 225);
      final c = client.copyWith(scheduled: [sat]);
      expect(bookingsAhead([c], now), isEmpty);
      expect(nextScheduledJob(c, now), isNull);
      expect(
        needsAttention(
          SessionRow(client: c, session: entry, billing: billingFor(c, entry)),
          now,
        ),
        isFalse,
      );
      // Given a date, it's on again.
      final on = c.copyWith(scheduled: [sat.copyWith(undated: false)]);
      expect(bookingsAhead([on], now), hasLength(1));
      expect(nextScheduledJob(on, now), sat.start);
    });

    test('no date yet is saved, and older bookings load as dated', () {
      final back = ScheduledJob.fromJson(
        jsonDecode(jsonEncode(undated.toJson())) as Map<String, dynamic>,
      );
      expect(back.undated, isTrue);
      expect(dated.toJson().containsKey('undated'), isFalse);
      expect(ScheduledJob.fromJson(dated.toJson()).undated, isFalse);
    });
  });

  group('session addresses', () {
    const client = SavedAddress(
      id: 'c',
      name: 'Pat',
      address: '1 Elm St, Parkville, MD 21234',
      locations: [
        ClientLocation(
          id: 'l',
          label: 'Storage unit',
          address: '9 Store Way, Towson, MD',
        ),
      ],
    );
    final day = DateTime(2026, 11, 2);

    test('named by the address the session was at', () {
      final there = ClientJobEntry(
        state: ClientJobState.completed,
        start: day,
        places: const ['Storage unit'],
      );
      final places = sessionPlaces(client, there);
      expect(placesLabel(places), 'Storage unit');
      expect(places.single.address, '9 Store Way, Towson, MD');
    });

    test('a booking can go to several addresses: listed, put on the '
        'calendar and driven to in order', () {
      final b = ScheduledJob(
        id: 'b',
        start: DateTime(2026, 11, 20, 9),
        end: DateTime(2026, 11, 20, 12),
        stops: const [ScheduledJob.mainStop, 'l'],
      );
      final back = ScheduledJob.fromJson(
        jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>,
      );
      expect(back.stops, ['', 'l']);
      expect(back.copyWith(notes: 'x').stops, ['', 'l']);
      expect(
        ScheduledJob.fromJson({'id': 'o', 'start': '2026-11-20T09:00:00'})
            .stops,
        isEmpty,
        reason: 'older bookings are at the main address',
      );
      expect(
        ScheduledJob.fromJson({
          'id': 'o',
          'start': '2026-11-20T09:00:00',
          'locationId': 'l',
        }).stops,
        ['l'],
      );

      final booked = client.copyWith(scheduled: [b]);
      final entry = clientJobs(
        client: booked,
        jobs: const [],
        trips: const [],
        now: DateTime(2026, 11, 19),
      ).single;
      expect(
        placesLabel(sessionPlaces(booked, entry)),
        '1 Elm St, Storage unit',
      );
      final event = sessionEventFor(booked, b);
      expect(event.location, client.address, reason: 'where it starts');
      expect(event.description, contains('Storage unit: 9 Store Way'));
      expect(booked.placeOf(b).address, client.address);
      expect(booked.lastPlaceOf(b).address, '9 Store Way, Towson, MD');
      expect(booked.stopsOf(b.copyWith(stops: ['gone'])), [
        null,
      ], reason: 'a removed address falls back to the main one');
      expect(orderStops(client, ['l', '']), ['', 'l']);
      expect(orderStops(client, ['']), isEmpty);
    });

    test('the travel fee is charged on the farthest address it goes to', () {
      TravelMeasure to(String address, double miles, int there, int back) =>
          TravelMeasure(
            from: office.address,
            to: address,
            minutes: there,
            miles: miles,
            backMinutes: back,
            freeMinutes: 30,
          );
      final measured = client.copyWith(
        hourlyRate: 75,
        // 4 minutes charged, and 20 at the storage unit.
        travel: to(client.address, 20, 31, 33),
        locations: [
          client.locations.single.copyWith(
            travel: to('9 Store Way, Towson, MD', 35, 38, 42),
          ),
        ],
      );
      ClientJobEntry going(List<String> stops) {
        final start = DateTime(2026, 12, 2, 9);
        return ClientJobEntry(
          state: ClientJobState.upcoming,
          start: start,
          scheduled: ScheduledJob(
            id: 'b',
            start: start,
            end: start.add(const Duration(hours: 3)),
            stops: stops,
          ),
        );
      }

      expect(priceOf(measured, going(const []), biz)!.extraMinutes, 4);
      expect(priceOf(measured, going(const ['', 'l']), biz)!.extraMinutes, 20);
      expect(priceOf(measured, going(const ['', 'l']), biz)!.travel, 25);
      expect(priceOf(measured, going(const ['l']), biz)!.extraMinutes, 20);
      expect(
        measured.farthestOf(going(const ['', 'l']).scheduled)!.stop?.label,
        'Storage unit',
      );
    });

    test('else the main address: its name, or its street', () {
      final home = ClientJobEntry(state: ClientJobState.completed, start: day);
      expect(placesLabel(sessionPlaces(client, home)), '1 Elm St');
      expect(
        placesLabel(sessionPlaces(client.copyWith(addressLabel: 'Home'), home)),
        'Home',
      );
      expect(sessionPlaces(client, home).single.address, client.address);
    });
  });

  test('how soon a session is, and the next one not over yet', () {
    final now = DateTime(2026, 12, 4, 10);
    expect(daysAway(DateTime(2026, 12, 4, 18), now), 'Today');
    expect(daysAway(DateTime(2026, 12, 5, 8), now), 'Tomorrow');
    expect(daysAway(DateTime(2026, 12, 8), now), 'In 4 days');
    expect(daysAway(DateTime(2026, 12, 3), now), isNull);
    expect(shortDay(DateTime(2026, 12, 8)), 'Tue, Dec 8');
    final later = ScheduledJob(id: 'l', start: DateTime(2026, 12, 8, 13));
    expect(bookingWhen(later, now), 'Tue, Dec 8 · 1:00 PM');
    final c = SavedAddress(
      id: 'c',
      name: 'Pat',
      address: '1 Elm St',
      scheduled: [
        ScheduledJob(id: 'u', start: DateTime(2026, 12, 4, 9), undated: true),
        ScheduledJob(
          id: 'past',
          start: DateTime(2026, 12, 3, 9),
          end: DateTime(2026, 12, 3, 12),
        ),
        later,
        ScheduledJob(
          id: 'now',
          start: DateTime(2026, 12, 4, 9),
          end: DateTime(2026, 12, 4, 12),
        ),
      ],
    );
    expect(nextBooking(c, now)?.id, 'now', reason: 'happening now');
    expect(nextBooking(c, DateTime(2026, 12, 4, 13))?.id, 'l');
    expect(nextBooking(c, DateTime(2026, 12, 9)), isNull);
  });

  test('session alarms are on unless turned off on this phone, and stay '
      'off when switching Google account', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    expect(store.sessionAlarmsOn, isTrue);
    await store.setSessionAlarmsOn(false);
    expect(store.sessionAlarmsOn, isFalse);
    await store.forgetAccount(keepData: false);
    expect(store.sessionAlarmsOn, isFalse);
    await store.setSessionAlarmsOn(true);
    expect(store.sessionAlarmsOn, isTrue);
  });

  test('a table with no amount column sorts its last column as text', () {
    expect(ledgerSortKey('Yes', 7, 8, amount: false), 'yes');
    expect(ledgerSortKey('', 0, 8), isNull, reason: 'no date yet: last');
  });
}
