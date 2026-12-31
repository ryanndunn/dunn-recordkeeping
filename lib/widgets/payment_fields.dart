import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/billing.dart';
import '../models/business_settings.dart';

/// How, when and how much someone paid, and what Venmo kept of it (null:
/// not entered, or not a Venmo payment).
typedef PaymentDetails = ({
  PaymentMethod? method,
  DateTime date,
  double? amount,
  double? fee,
});

/// The fee to record with [p]: as entered, or worked out from the Venmo
/// rate for a Venmo payment; null for other ways of paying.
double? feeToRecord(PaymentDetails p, BusinessSettings biz) =>
    p.method != PaymentMethod.venmo
    ? null
    : p.fee ?? (p.amount == null ? null : biz.venmoFeeOn(p.amount!));

String _two(int n) => n.toString().padLeft(2, '0');
String _short(DateTime d) =>
    '${_two(d.month)}/${_two(d.day)}/${_two(d.year % 100)}';

/// The amount as typed ("225", "$82.50"); null if it isn't an amount.
double? parseAmount(String text) {
  final v = double.tryParse(text.replaceAll(RegExp(r'[\s$,]'), ''));
  return v == null || v < 0 ? null : v;
}

String amountText(double? a) => a == null
    ? ''
    : a == a.roundToDouble()
    ? a.toStringAsFixed(0)
    : a.toStringAsFixed(2);

/// Payment method (check, cash, Venmo, Zelle, or Stripe card/Affirm/
/// Klarna), the day it was paid, and the amount. Reports every change.
class PaymentFields extends StatefulWidget {
  const PaymentFields({
    super.key,
    required this.initial,
    required this.onChanged,
    this.lastDate,
    this.venmoFee,
  });

  final PaymentDetails initial;
  final ValueChanged<PaymentDetails> onChanged;

  /// Latest day that can be picked (default: no limit).
  final DateTime? lastDate;

  /// Venmo's fee on an amount. When given, a Venmo payment asks for the
  /// fee, filled in from this until it's changed by hand.
  final double Function(double amount)? venmoFee;

  @override
  State<PaymentFields> createState() => _PaymentFieldsState();
}

class _PaymentFieldsState extends State<PaymentFields> {
  late PaymentMethod? _method = widget.initial.method;
  late DateTime _date = widget.initial.date;
  late final _amount = TextEditingController(
    text: amountText(widget.initial.amount),
  );
  late final _fee = TextEditingController(
    text: amountText(widget.initial.fee ?? _workedOutFee()),
  );

  /// Set once the fee is typed in, so the amount no longer changes it.
  late bool _feeTyped = widget.initial.fee != null;

  bool get _asksFee =>
      widget.venmoFee != null && _method == PaymentMethod.venmo;

  double? _workedOutFee() {
    final a = parseAmount(_amount.text);
    return a == null || widget.venmoFee == null ? null : widget.venmoFee!(a);
  }

  @override
  void dispose() {
    _amount.dispose();
    _fee.dispose();
    super.dispose();
  }

  void _report() {
    // Also redraws "You keep".
    setState(() {
      if (!_feeTyped) _fee.text = amountText(_workedOutFee());
    });
    widget.onChanged((
      method: _method,
      date: _date,
      amount: parseAmount(_amount.text),
      fee: _asksFee ? (parseAmount(_fee.text) ?? 0) : null,
    ));
  }

  /// "Paid by the business, not the client. You keep $220.62."
  String _keepText() {
    final a = parseAmount(_amount.text);
    final f = parseAmount(_fee.text) ?? 0;
    final keep = a == null ? '' : ' You keep \$${(a - f).toStringAsFixed(2)}.';
    return 'Paid by the business, not the client.$keep';
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: widget.lastDate ?? DateTime(_date.year + 5),
    );
    if (picked == null) return;
    setState(() => _date = picked);
    _report();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget method(PaymentMethod m, String label) => ChoiceChip(
      label: Text(label),
      selected: _method == m,
      onSelected: (_) {
        setState(() => _method = m);
        _report();
      },
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Paid with', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final m in PaymentMethod.values)
              if (!m.isStripe) method(m, m.label),
          ],
        ),
        const SizedBox(height: 12),
        Text('Stripe', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            method(PaymentMethod.stripeCard, 'Card'),
            method(PaymentMethod.stripeAffirm, 'Affirm'),
            method(PaymentMethod.stripeKlarna, 'Klarna'),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Paid on',
                    prefixIcon: Icon(Icons.calendar_today_outlined),
                  ),
                  child: Text(_short(_date)),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixText: '\$ ',
                ),
                onChanged: (_) => _report(),
              ),
            ),
          ],
        ),
        if (_asksFee) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('venmoFee'),
            controller: _fee,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$]')),
            ],
            decoration: InputDecoration(
              labelText: 'Venmo fee',
              prefixText: '\$ ',
              helperText: _keepText(),
              helperMaxLines: 3,
            ),
            onChanged: (_) {
              _feeTyped = true;
              _report();
            },
          ),
        ],
      ],
    );
  }
}
