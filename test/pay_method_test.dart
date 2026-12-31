import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/features/payments/send_bill_dialog.dart';
import 'package:mileage_log/models/business_settings.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/client_jobs.dart';
import 'package:mileage_log/services/stripe.dart';

/// A 3-hour session on Dec [day], with [edit].
ClientJobEntry booked(String id, int day, {SessionEdit? edit}) =>
    ClientJobEntry(
      state: ClientJobState.upcoming,
      start: DateTime(2026, 12, day, 9),
      scheduled: ScheduledJob(
        id: id,
        start: DateTime(2026, 12, day, 9),
        end: DateTime(2026, 12, day, 12),
      ),
      edit: edit,
    );

SavedAddress client({
  PreferredPayment? payment,
  Map<String, SessionBilling> billing = const {},
}) => SavedAddress(
  id: 'c',
  name: 'Ann Lee',
  address: 'a',
  hourlyRate: 75,
  primaryPayment: payment,
  billing: billing,
);

void main() {
  group('a session\'s payment method', () {
    test('is how the payer likes to pay, unless picked for it', () {
      final ann = client(payment: PreferredPayment.creditCard);
      expect(payMethodOf(ann, booked('a', 21)), PreferredPayment.creditCard);
      final venmo = booked(
        'a',
        21,
        edit: const SessionEdit(payWith: PreferredPayment.venmo),
      );
      expect(payMethodOf(ann, venmo), PreferredPayment.venmo);
      expect(paysByStripe(ann, booked('a', 21)), isTrue);
      expect(paysByStripe(ann, venmo), isFalse);
      expect(
        paysByStripe(client(), booked('a', 21)),
        isTrue,
        reason: 'not known how: Stripe may still be it',
      );
    });

    test('is saved with the session, and older saves load without one', () {
      const e = SessionEdit(payWith: PreferredPayment.zelle);
      expect(e.toJson()['payWith'], 'zelle');
      expect(SessionEdit.fromJson(e.toJson()), e);
      expect(e.isEmpty, isFalse);
      expect(SessionEdit.fromJson({'notes': 'x'}).payWith, isNull);
      // Kept when other choices change, and cleared only when asked.
      final kept = e.withChoices(
        payerId: 'p',
        surcharge: false,
        travelFee: null,
      );
      expect(kept.payWith, PreferredPayment.zelle);
      expect(kept.withExtras(const []).payWith, PreferredPayment.zelle);
      expect(
        kept
            .withChoices(
              payerId: 'p',
              surcharge: false,
              travelFee: null,
              payWith: () => null,
            )
            .payWith,
        isNull,
      );
    });
  });

  group('bills', () {
    test('Venmo and Zelle bills say where to send it; no link', () {
      expect(
        payHowText(PreferredPayment.venmo, venmo: '@Biz-Name'),
        'You can pay by Venmo to @Biz-Name.',
      );
      expect(payHowText(PreferredPayment.venmo), 'You can pay by Venmo.');
      expect(
        payHowText(PreferredPayment.zelle, zelle: 'pay@example.com'),
        'You can pay by Zelle to pay@example.com.',
      );
      expect(payHowText(PreferredPayment.check), 'You can pay by check.');
      expect(payHowText(PreferredPayment.creditCard), '');
      expect(
        billMessage(
          name: 'Ann Lee',
          session: booked('a', 21),
          amount: 225,
          payHow: payHowText(PreferredPayment.venmo, venmo: '@Biz-Name'),
        ),
        'Hi Ann, your organizing session on 12/21/26 is booked. Here\'s the '
        'pre-payment (\$225). You can pay by Venmo to @Biz-Name. Thank you!',
      );
    });

    test('the Venmo handle gets its @, and both are synced settings', () {
      expect(
        const BusinessSettings(venmo: 'Biz-Name').venmoHandle,
        '@Biz-Name',
      );
      expect(const BusinessSettings(venmo: '@Biz').venmoHandle, '@Biz');
      expect(const BusinessSettings().venmoHandle, '');
      final b = BusinessSettings.fromJson(
        const BusinessSettings(venmo: '@Biz', zelle: '410-555-0100').toJson(),
      );
      expect(b.venmo, '@Biz');
      expect(b.zelle, '410-555-0100');
      expect(BusinessSettings.fromJson(const {}).zelle, '');
    });
  });

  group('looking for payment in Stripe', () {
    const biz = BusinessSettings();
    final venmo = booked(
      'v',
      21,
      edit: const SessionEdit(payWith: PreferredPayment.venmo),
    );

    test('a payment isn\'t matched to a session paid another way', () {
      final pay = StripePayment(
        id: 'cs_x',
        at: DateTime(2026, 12, 20),
        amount: 225,
      );
      final ann = client(payment: PreferredPayment.creditCard);
      expect(pickSession(pay, ann, [venmo], biz), isNull);
      expect(
        pickSession(pay, ann, [venmo, booked('k', 28)], biz)?.scheduled?.id,
        'k',
      );
      // Ann usually pays by Venmo, but this one's by card.
      final byCard = booked(
        'k',
        28,
        edit: const SessionEdit(payWith: PreferredPayment.creditCard),
      );
      expect(
        pickSession(pay, client(payment: PreferredPayment.venmo), [
          booked('v', 21),
          byCard,
        ], biz)?.scheduled?.id,
        'k',
      );
    });

    test('a dashboard link isn\'t put on a session paid another way', () {
      List<String> match(List<ClientJobEntry> sessions) => [
        for (final f in matchOpenLinks(
          [const StripeLink(id: 'l1', url: 'u', name: 'n', amount: 225)],
          [client(payment: PreferredPayment.creditCard)],
          (_) => sessions,
          biz,
        ))
          f.session.scheduled!.id,
      ];
      expect(match([venmo]), isEmpty);
      expect(match([booked('k', 28)]), ['k']);
    });

    test('a link sent for the session still counts, however it\'s paid', () {
      final ann = client(
        payment: PreferredPayment.venmo,
        billing: {
          'v': SessionBilling(
            status: BillingStatus.billed,
            link: SessionPaymentLink(
              id: 'plink_v',
              url: 'u',
              amount: 225,
              createdOn: DateTime(2026, 12, 1),
            ),
          ),
        },
      );
      final pay = StripePayment(
        id: 'cs_x',
        at: DateTime(2026, 12, 20),
        amount: 225,
        paymentLink: 'plink_v',
      );
      expect(
        linkedSession(pay, [
          ann,
        ], (_) => [booked('v', 21)])?.session.scheduled?.id,
        'v',
      );
    });
  });
}
