import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/billing.dart';
import '../../models/money.dart';
import '../../services/ledger.dart';
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../../state/team_provider.dart';
import '../../state/stripe_provider.dart';
import '../../widgets/page_body.dart';
import '../../widgets/payment_fields.dart';
import '../clients/client_page.dart';
import '../clients/client_status.dart';
import '../../services/club.dart' show parseSeatKey;
import '../club/webinar_page.dart';
import '../sessions/add_session_dialog.dart';
import '../sessions/extra_bill_dialog.dart';
import 'send_bill_dialog.dart';
import 'session_details_page.dart';
import 'session_tables.dart';
import '../../widgets/ledger_table.dart';
export '../../widgets/ledger_table.dart' show money;
import 'stripe_page.dart';
import '../../widgets/refresh_all_button.dart';

const _uuid = Uuid();

DateTime _today(WidgetRef ref) {
  final n = ref.read(clockProvider)();
  return DateTime(n.year, n.month, n.day);
}

/// Every payment received (sessions, Dunn Club, other) in one table, and
/// business expenses, by year, with the year's totals for taxes.
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

/// What the Billing tab lists.
enum _View { sessions, payments, expenses }

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  late int _year = ref.read(clockProvider)().year;
  _View _view = _View.payments;

  bool get _expenses => _view == _View.expenses;

  Future<void> _add() async {
    if (_expenses) {
      await showDialog<void>(
        context: context,
        builder: (_) => const _ExpenseDialog(),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (_) => const _PaymentDialog(),
      );
    }
  }

  Future<void> _openPayment(LedgerPayment p) async {
    switch (p.kind) {
      case PaymentKind.session:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ClientPage(clientId: p.clientId!),
          ),
        );
      case PaymentKind.club:
        final seat = parseSeatKey(p.id.substring('club:'.length));
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => WebinarPage(id: seat.webinarId),
          ),
        );
      case PaymentKind.stripe:
        final id = p.id.substring('stripe:'.length);
        final payment = ref
            .read(stripeProvider)
            .payments
            .where((x) => x.id == id)
            .firstOrNull;
        if (payment != null) await showStripePayment(context, ref, payment);
      case PaymentKind.manual:
        final m = ref
            .read(manualPaymentsProvider)
            .where((x) => x.id == p.id)
            .firstOrNull;
        if (m == null) return;
        await showDialog<void>(
          context: context,
          builder: (_) => _PaymentDialog(existing: m),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ledger = ref.watch(ledgerProvider);
    final expenses = ref.watch(allExpensesProvider);
    final trips = ref.watch(tripsProvider);
    final now = ref.read(clockProvider)();

    final years = {
      now.year,
      for (final p in ledger) p.date.year,
      for (final e in expenses) e.date.year,
      for (final t in trips) t.date.year,
    }.toList()..sort((a, b) => b.compareTo(a));

    final payments = [
      for (final p in ledger)
        if (p.date.year == _year) p,
    ];
    final spent = [
      for (final e in expenses)
        if (e.date.year == _year) e,
    ];
    final sessions = ref.watch(allSessionsProvider);
    // Each session by its billing, booked ahead or not (upcoming ones are
    // listed on Clients); paid ahead counts as paid.
    final toBill = [
      for (final r in sessions)
        if (r.status == BillingStatus.needToBill) r,
    ];
    final billed = [
      for (final r in sessions)
        if (r.status == BillingStatus.billed) r,
    ];
    final paid = [
      for (final r in sessions)
        if (r.status == BillingStatus.paid && r.paidDay.year == _year) r,
    ];
    final income = payments.fold<double>(0, (s, p) => s + p.amount);
    final outgo = spent.fold<double>(0, (s, e) => s + e.amount);
    var miles = 0.0;
    var deduction = 0.0;
    var rateKnown = true;
    for (final t in trips) {
      if (t.date.year != _year) continue;
      miles += t.miles;
      final rate = irsRateOn(t.date);
      if (rate == null) {
        rateKnown = false;
      } else {
        deduction += t.miles * rate;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Billing'),
        actions: const [RefreshAllButton()],
      ),
      floatingActionButton: _view == _View.sessions
          ? FloatingActionButton.extended(
              onPressed: () => showAddSessionDialog(context),
              icon: const Icon(Icons.event_available_outlined),
              label: const Text('Add session'),
            )
          : FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: Text(_expenses ? 'Add expense' : 'Add payment'),
            ),
      body: PageListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<int>(
                value: _year,
                items: [
                  for (final y in years)
                    DropdownMenuItem(value: y, child: Text('$y')),
                ],
                onChanged: (y) => setState(() => _year = y ?? _year),
              ),
              SegmentedButton<_View>(
                segments: [
                  ButtonSegment(
                    value: _View.sessions,
                    label: SegmentLabel(
                      'Sessions (${toBill.length + billed.length})',
                    ),
                  ),
                  ButtonSegment(
                    value: _View.payments,
                    label: SegmentLabel('Payments (${payments.length})'),
                  ),
                  ButtonSegment(
                    value: _View.expenses,
                    label: SegmentLabel('Expenses (${spent.length})'),
                  ),
                ],
                selected: {_view},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _view = v.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card.outlined(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 32,
                    runSpacing: 12,
                    children: [
                      _Total(money(income), 'received in $_year'),
                      _Total(money(outgo), 'expenses'),
                      _Total(money(income - outgo), 'income less expenses'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${miles.toStringAsFixed(1)} miles driven · '
                    '${rateKnown ? money(deduction) : 'no IRS rate for $_year yet'}'
                    '${rateKnown ? ' mileage deduction at the IRS standard rate' : ''}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const StripeBanner(),
          const SizedBox(height: 12),
          if (_view == _View.sessions) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: OutlinedButton.icon(
                  onPressed: () => showExtraBillDialog(context),
                  icon: const Icon(Icons.post_add_outlined),
                  label: const Text('Bill for extras'),
                ),
              ),
            ),
            SessionTables(
              team: ref.watch(teamProvider),
              toBill: toBill,
              billed: billed,
              paid: paid,
              paidTitle: 'Paid in $_year',
              paidEmpty: 'No sessions paid in $_year yet.',
              now: now,
              onTap: (r) => openSessionDetails(context, r),
              onSendBill: (r) => showSendBillDialog(
                context,
                clientId: r.client.id,
                session: r.session,
              ),
              onOpenClient: (r) => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ClientPage(clientId: r.client.id),
                ),
              ),
            ),
          ] else if (_expenses)
            _ExpenseTable(
              expenses: spent,
              onTap: (e) => e.id.startsWith('stripefees:')
                  ? ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Stripe\'s fees for the month, added up from your '
                          'Stripe payments. They update on their own.',
                        ),
                      ),
                    )
                  : e.id.startsWith('venmofees:')
                  ? ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Venmo\'s fees for the month, added up from the '
                          'payments recorded as Venmo. Change a fee on its '
                          'payment.',
                        ),
                      ),
                    )
                  : showDialog<void>(
                      context: context,
                      builder: (_) => _ExpenseDialog(existing: e),
                    ),
            )
          else
            _PaymentTable(payments: payments, onTap: _openPayment),
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: theme.textTheme.titleLarge),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _PaymentTable extends StatelessWidget {
  const _PaymentTable({required this.payments, required this.onTap});

  final List<LedgerPayment> payments;
  final void Function(LedgerPayment p) onTap;

  @override
  Widget build(BuildContext context) => LedgerTable(
    headers: const ['Date', 'From', 'For', 'Source', 'Method', 'Amount'],
    empty:
        'No payments this year. Sessions marked paid on a client\'s page, '
        'paid Dunn Club sign-ups, and payments you add show up here.',
    rows: [
      for (final p in payments)
        (
          cells: [
            formatShortDate(p.date),
            p.from,
            p.description,
            p.source.label,
            p.method?.label ?? '',
            money(p.amount),
          ],
          onTap: () => onTap(p),
          action: null,
          onName: null,
          warn: false,
          widgets: null,
        ),
    ],
  );
}

class _ExpenseTable extends StatelessWidget {
  const _ExpenseTable({required this.expenses, required this.onTap});

  final List<Expense> expenses;
  final void Function(Expense e) onTap;

  @override
  Widget build(BuildContext context) => LedgerTable(
    headers: const ['Date', 'Paid to', 'Category', 'Paid with', 'Amount'],
    empty: 'No expenses this year. Add business expenses as they happen.',
    rows: [
      for (final e in expenses)
        (
          cells: [
            formatShortDate(e.date),
            e.vendor,
            e.category.label,
            e.method,
            money(e.amount),
          ],
          onTap: () => onTap(e),
          action: null,
          onName: null,
          warn: false,
          widgets: null,
        ),
    ],
  );
}

Future<bool> _confirmDelete(BuildContext context, String what) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete this $what?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;

/// Add or edit a payment that isn't from a session or the Dunn Club.
class _PaymentDialog extends ConsumerStatefulWidget {
  const _PaymentDialog({this.existing});

  final ManualPayment? existing;

  @override
  ConsumerState<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<_PaymentDialog> {
  late final _from = TextEditingController(text: widget.existing?.from ?? '');
  late final _for = TextEditingController(
    text: widget.existing?.description ?? '',
  );
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late PaymentDetails _paid = (
    method: widget.existing?.method,
    date: widget.existing?.date ?? _today(ref),
    amount: widget.existing?.amount,
    fee: widget.existing?.fee,
  );

  @override
  void dispose() {
    _from.dispose();
    _for.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final d = _paid.date;
    await ref
        .read(manualPaymentRecordsProvider.notifier)
        .save(
          ManualPayment(
            id: widget.existing?.id ?? _uuid.v4(),
            date: DateTime(d.year, d.month, d.day),
            amount: _paid.amount!,
            from: _from.text.trim(),
            description: _for.text.trim(),
            method: _paid.method,
            notes: _notes.text.trim(),
            fee: feeToRecord(_paid, ref.read(settingsProvider).business),
          ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    if (!await _confirmDelete(context, 'payment')) return;
    await ref
        .read(manualPaymentRecordsProvider.notifier)
        .remove(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.existing == null ? 'Add a payment' : 'Payment'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _from,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Received from'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _for,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'For',
                  hintText: 'e.g. Speaking fee, gift card',
                ),
              ),
              const SizedBox(height: 16),
              PaymentFields(
                initial: _paid,
                venmoFee: ref.read(settingsProvider).business.venmoFeeOn,
                onChanged: (p) => setState(() => _paid = p),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.existing != null)
          TextButton(onPressed: _delete, child: const Text('Delete')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _paid.amount == null ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Add or edit a business expense.
class _ExpenseDialog extends ConsumerStatefulWidget {
  const _ExpenseDialog({this.existing});

  final Expense? existing;

  @override
  ConsumerState<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends ConsumerState<_ExpenseDialog> {
  late final _vendor = TextEditingController(
    text: widget.existing?.vendor ?? '',
  );
  late final _amount = TextEditingController(
    text: amountText(widget.existing?.amount),
  );
  late final _method = TextEditingController(
    text: widget.existing?.method ?? '',
  );
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late ExpenseCategory _category =
      widget.existing?.category ?? ExpenseCategory.supplies;
  late DateTime _date = widget.existing?.date ?? _today(ref);

  @override
  void dispose() {
    _vendor.dispose();
    _amount.dispose();
    _method.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(_date.year + 5),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    await ref
        .read(expenseRecordsProvider.notifier)
        .save(
          Expense(
            id: widget.existing?.id ?? _uuid.v4(),
            date: DateTime(_date.year, _date.month, _date.day),
            amount: parseAmount(_amount.text)!,
            category: _category,
            vendor: _vendor.text.trim(),
            method: _method.text.trim(),
            notes: _notes.text.trim(),
          ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    if (!await _confirmDelete(context, 'expense')) return;
    await ref.read(expenseRecordsProvider.notifier).remove(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ready = parseAmount(_amount.text) != null;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.existing == null ? 'Add an expense' : 'Expense'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _vendor,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Paid to',
                  hintText: 'e.g. The Container Store, Canva',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<ExpenseCategory>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final c in ExpenseCategory.values)
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: (c) => setState(() => _category = c ?? _category),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickDate,
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Date',
                          prefixIcon: Icon(Icons.calendar_today_outlined),
                        ),
                        child: Text(formatShortDate(_date)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _amount,
                      autofocus: widget.existing == null,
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
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _method,
                decoration: const InputDecoration(
                  labelText: 'Paid with (optional)',
                  hintText: 'e.g. Business card, cash',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'What it was for',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.existing != null)
          TextButton(onPressed: _delete, child: const Text('Delete')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ready ? _save : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
