import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/models/business_settings.dart';
import 'package:mileage_log/models/money.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/ledger.dart';
import 'package:mileage_log/widgets/payment_fields.dart';

void main() {
  const biz = BusinessSettings();

  test('Venmo\'s fee is 1.9% + \$0.10 unless changed, none under \$1', () {
    expect(biz.venmoFeeText, '1.9% + \$0.10');
    expect(biz.venmoFeeOn(200), 3.9);
    expect(biz.venmoFeeOn(0.5), 0);
    final none = biz.copyWith(venmoFeePercent: 0, venmoFeeFixed: 0);
    expect(none.venmoFeeOn(200), 0);
    expect(none.venmoFeeText, '0%');
    final back = BusinessSettings.fromJson(
      biz.copyWith(venmoFeePercent: 2.5, venmoFeeFixed: 0.25).toJson(),
    );
    expect(back.venmoFeePercent, 2.5);
    expect(back.venmoFeeFixed, 0.25);
    // Saved before there was a rate: the default.
    expect(BusinessSettings.fromJson(const {}).venmoFeeOn(200), 3.9);
  });

  test('the fee recorded: as typed, or worked out, only for Venmo', () {
    final day = DateTime(2026, 12, 1);
    expect(
      feeToRecord((
        method: PaymentMethod.venmo,
        date: day,
        amount: 200,
        fee: null,
      ), biz),
      3.9,
    );
    expect(
      feeToRecord((
        method: PaymentMethod.venmo,
        date: day,
        amount: 200,
        fee: 0,
      ), biz),
      0,
      reason: 'typed 0: sent as a personal payment, say',
    );
    expect(
      feeToRecord((
        method: PaymentMethod.zelle,
        date: day,
        amount: 200,
        fee: 5,
      ), biz),
      isNull,
    );
  });

  test('a paid session keeps its fee', () {
    const b = SessionBilling(
      status: BillingStatus.paid,
      method: PaymentMethod.venmo,
      amount: 225,
      fee: 4.38,
    );
    expect(SessionBilling.fromJson(b.toJson()), b);
    final m = ManualPayment.fromJson(
      'm',
      ManualPayment(
        id: 'm',
        date: DateTime(2026, 12, 1),
        amount: 50,
        method: PaymentMethod.venmo,
        fee: 1.05,
      ).toJson(),
    );
    expect(m.fee, 1.05);
  });

  test('Venmo payments carry their fee, added up as an expense by month', () {
    final ann = SavedAddress(
      id: 'c',
      name: 'Ann Lee',
      address: 'a',
      hourlyRate: 75,
      billing: {
        'day:2026-12-01': SessionBilling(
          status: BillingStatus.paid,
          method: PaymentMethod.venmo,
          paidOn: DateTime(2026, 12, 1),
          amount: 200,
        ),
        'day:2026-12-08': SessionBilling(
          status: BillingStatus.paid,
          method: PaymentMethod.venmo,
          paidOn: DateTime(2026, 12, 8),
          amount: 225,
          fee: 4.38,
        ),
        'day:2026-12-09': SessionBilling(
          status: BillingStatus.paid,
          method: PaymentMethod.check,
          paidOn: DateTime(2026, 12, 9),
          amount: 225,
        ),
      },
    );
    final payments = allPayments(
      clients: [ann],
      manual: [
        ManualPayment(
          id: 'm',
          date: DateTime(2027, 1, 3),
          amount: 100,
          method: PaymentMethod.venmo,
        ),
      ],
      venmoFee: biz.venmoFeeOn,
    );
    expect([for (final p in payments) p.fee], [2.0, 0, 4.38, 3.9]);
    // Income stays what the client paid; the fee is an expense.
    expect([for (final p in payments) p.amount], [100, 225, 225, 200]);

    final fees = venmoFeeExpenses(payments);
    expect(fees, hasLength(2));
    final dec = fees.firstWhere((e) => e.id == 'venmofees:2026-12');
    expect(dec.amount, 8.28);
    expect(dec.category, ExpenseCategory.fees);
    expect(dec.vendor, 'Venmo');
    expect(dec.notes, 'Fees on 2 Venmo payments');
    expect(dec.date, DateTime(2026, 12, 8));
    expect(fees.firstWhere((e) => e.id == 'venmofees:2027-01').amount, 2.0);
  });
}
