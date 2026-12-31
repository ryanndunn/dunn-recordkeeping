import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/business_settings.dart';
import '../../models/place.dart';
import '../../models/saved_address.dart';
import '../../models/team.dart';
import '../../services/client_jobs.dart';
import '../../services/club.dart' show longDay;
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../state/bookings.dart';
import '../../services/stripe.dart' show StripeLink;
import '../../state/money_provider.dart';
import '../../state/stripe_provider.dart';
import '../../state/providers.dart';
import '../../state/team_provider.dart';
import '../../widgets/page_body.dart';
import '../../widgets/payment_fields.dart';
import '../../widgets/refresh_all_button.dart';
import '../clients/client_page.dart';
import '../clients/client_status.dart';
import '../../services/pricing.dart' show SessionPrice;
import '../sessions/add_session_dialog.dart' show travelHelp;
import '../sessions/session_badges.dart';
import '../sessions/session_extras.dart';
import '../sessions/team_picker.dart';
import 'payments_screen.dart' show money;
import 'send_bill_dialog.dart';

const _uuid = Uuid();

/// What's being changed on the details page (one thing at a time).
enum _Field {
  times,
  billedTime,
  miles,
  notes,
  payment,
  booking,
  payer,
  payWith,
  charge,
  travel,
}

/// Everything about one client's session: when it's booked, the time with
/// them, the drives there, between their addresses and back, who pays,
/// the price with any fees, and its billing. Each fact with a pencil can
/// be changed right where it shows, and the billing status is a dropdown.
/// Also shows a bill for extra work.
class SessionDetailsPage extends ConsumerStatefulWidget {
  const SessionDetailsPage({super.key, required this.row});

  /// The session as it was when opened; the page follows later changes.
  final SessionRow row;

  @override
  ConsumerState<SessionDetailsPage> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<SessionDetailsPage> {
  _Field? _editing;
  DateTime? _start;
  DateTime? _end;
  DateTime _day = DateTime.now();
  String? _payerId;
  PreferredPayment? _payWith;
  final _text = TextEditingController();
  final _amount = TextEditingController();
  PaymentDetails _paid = (
    method: null,
    date: DateTime.now(),
    amount: null,
    fee: null,
  );
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _amount.dispose();
    super.dispose();
  }

  /// The session now (it follows edits, syncs and Stripe matches).
  SessionRow get _row {
    final key = widget.row.session.billingKeys.first;
    return ref
            .watch(allSessionsProvider)
            .where(
              (x) =>
                  x.client.id == widget.row.client.id &&
                  x.session.billingKeys.first == key,
            )
            .firstOrNull ??
        widget.row;
  }

  void _begin(_Field f, SessionRow r) {
    final s = r.session;
    final fix = s.edit;
    setState(() {
      _editing = f;
      _error = null;
      switch (f) {
        case _Field.times:
          _start = s.timeTracked || fix?.start != null ? s.start : null;
          _end = s.end;
        case _Field.billedTime:
          _text.text = fix?.time == null ? '' : _hoursText(fix!.time!);
        case _Field.miles:
          _text.text = fix?.miles?.toStringAsFixed(1) ?? '';
        case _Field.notes:
          _text.text = s.state == ClientJobState.upcoming
              ? s.scheduled?.notes ?? ''
              : s.notes;
        case _Field.booking:
          final b = s.scheduled!;
          var start = b.start;
          var end = b.end ?? b.start.add(const Duration(hours: 3));
          if (b.undated) {
            // No date yet: start from tomorrow, at the times planned.
            final t = ref.read(clockProvider)().add(const Duration(days: 1));
            final length = end.difference(start);
            start = DateTime(t.year, t.month, t.day, start.hour, start.minute);
            end = start.add(length);
          }
          _day = DateTime(start.year, start.month, start.day);
          _start = start;
          _end = end;
        case _Field.payer:
          _payerId = payerOf(r.client, s).id;
        case _Field.payWith:
          _payWith = payMethodOf(r.client, s);
        case _Field.travel:
          _text.text = fix?.travelFee == false
              ? '0'
              : amountText(fix?.travelAmount);
        case _Field.charge:
          final c = s.charge!;
          _text.text = c.description;
          _amount.text = amountText(c.amount);
          _day = c.date;
        case _Field.payment:
          _paid = _paymentDefaults(r);
      }
    });
  }

  /// What's recorded, or else how the payer likes to pay, today, and the
  /// session's amount.
  PaymentDetails _paymentDefaults(SessionRow r) {
    final b = r.billing;
    return (
      method: b.method ?? payMethodOf(r.client, r.session)?.method,
      date: b.paidOn ?? DateTime.now(),
      amount: b.amount ?? r.amount,
      fee: b.fee,
    );
  }

  BusinessSettings get _biz => ref.read(settingsProvider).business;

  void _cancel() => setState(() {
    _editing = null;
    _error = null;
  });

  SavedAddress? _client() => ref
      .read(addressesProvider)
      .where((c) => c.id == widget.row.client.id)
      .firstOrNull;

  /// Saves [next] as the session's corrections (none, if it's empty).
  Future<void> _saveEdit(ClientJobEntry s, SessionEdit next) async {
    final client = _client();
    if (client == null) return;
    final keys = s.billingKeys;
    await ref
        .read(addressesProvider.notifier)
        .replace(
          client.copyWith(
            sessionEdits: {
              for (final e in client.sessionEdits.entries)
                if (!keys.contains(e.key)) e.key: e.value,
              if (!next.isEmpty) keys.first: next,
            },
          ),
        );
    _cancel();
  }

  Future<void> _saveBilling(ClientJobEntry s, SessionBilling next) async {
    final client = _client();
    if (client == null) return;
    await ref
        .read(addressesProvider.notifier)
        .replace(withBilling(client, s, next));
    _cancel();
  }

  /// Saves what's being edited; [reset] puts that one thing back to how it
  /// was recorded.
  Future<void> _save(SessionRow r, {bool reset = false}) async {
    final s = r.session;
    final was = s.recorded ?? s;
    final old = s.edit ?? const SessionEdit();
    SessionEdit edit({
      DateTime? Function()? start,
      DateTime? Function()? end,
      Duration? Function()? time,
      double? Function()? miles,
      String? notes,
    }) => SessionEdit(
      start: start == null ? old.start : start(),
      end: end == null ? old.end : end(),
      time: time == null ? old.time : time(),
      miles: miles == null ? old.miles : miles(),
      notes: notes ?? old.notes,
      payerId: old.payerId,
      payWith: old.payWith,
      surcharge: old.surcharge,
      travelFee: old.travelFee,
      travelAmount: old.travelAmount,
      overtimeGiven: old.overtimeGiven,
      extras: old.extras,
    );
    void fail(String message) => setState(() => _error = message);

    switch (_editing) {
      case null:
        return;
      case _Field.times:
        if (reset) {
          return _saveEdit(s, edit(start: () => null, end: () => null));
        }
        if (_start != null && _end != null && _end!.isBefore(_start!)) {
          return fail('The end is before the start.');
        }
        return _saveEdit(
          s,
          edit(
            start: () => _sameMinute(_start, was.timeTracked ? was.start : null)
                ? null
                : _start,
            end: () => _sameMinute(_end, was.end) ? null : _end,
          ),
        );
      case _Field.billedTime:
        if (reset) return _saveEdit(s, edit(time: () => null));
        final hours = _parseHours(_text.text);
        if (hours == _badHours) {
          return fail('Billed time should be hours, like 2.5 or 2:30.');
        }
        return _saveEdit(s, edit(time: () => hours));
      case _Field.miles:
        if (reset) return _saveEdit(s, edit(miles: () => null));
        final t = _text.text.trim();
        final miles = t.isEmpty ? null : double.tryParse(t);
        if (t.isNotEmpty && (miles == null || miles < 0)) {
          return fail('Miles should be a number, like 12.4.');
        }
        return _saveEdit(
          s,
          edit(
            miles: () => miles == null || (miles - was.driveMiles).abs() < 0.05
                ? null
                : miles,
          ),
        );
      case _Field.notes:
        final booked = s.scheduled;
        if (s.state == ClientJobState.upcoming && booked != null) {
          await saveBooking(
            ref,
            clientId: r.client.id,
            job: booked.copyWith(notes: _text.text.trim()),
          );
          return _cancel();
        }
        return _saveEdit(s, edit(notes: _text.text.trim()));
      case _Field.booking:
        final start = _start!, end = _end!;
        if (!end.isAfter(start)) {
          return fail('The end must be after the start.');
        }
        await saveBooking(
          ref,
          clientId: r.client.id,
          // Picking a day schedules one that had no date.
          job: s.scheduled!.copyWith(start: start, end: end, undated: false),
        );
        return _cancel();
      case _Field.payer:
        final usual = r.client.defaultPayer.id;
        return _saveEdit(
          s,
          old.withChoices(
            payerId: _payerId == usual ? null : _payerId,
            surcharge: old.surcharge,
            travelFee: old.travelFee,
          ),
        );
      case _Field.payWith:
        // The payer's own way is kept as "the usual", so it follows them.
        final usual = payerOf(r.client, s).payment;
        return _saveEdit(
          s,
          old.withChoices(
            payerId: old.payerId,
            surcharge: old.surcharge,
            travelFee: old.travelFee,
            payWith: () => _payWith == usual ? null : _payWith,
          ),
        );
      case _Field.travel:
        // Blank (or Use worked out): the fee worked out from the drive.
        final t = reset ? '' : _text.text.trim();
        final amount = t.isEmpty ? null : parseAmount(t);
        if (t.isNotEmpty && amount == null) {
          return fail('Enter an amount, like 25, or leave it blank.');
        }
        return _saveEdit(
          s,
          old.withChoices(
            payerId: old.payerId,
            surcharge: old.surcharge,
            travelFee: null,
            travelAmount: () => amount,
          ),
        );
      case _Field.charge:
        final what = _text.text.trim();
        final amount = parseAmount(_amount.text);
        if (what.isEmpty) return fail('Say what it was for.');
        if (amount == null || amount <= 0) return fail('Enter the amount.');
        final c = _client();
        if (c == null) return;
        await ref
            .read(addressesProvider.notifier)
            .replace(
              c.copyWith(
                charges: [
                  for (final x in c.charges)
                    x.id == s.charge!.id
                        ? x.copyWith(
                            description: what,
                            date: _day,
                            amount: amount,
                            // Its time no longer adds up to a new amount.
                            clearMinutes: amount != x.amount,
                          )
                        : x,
                ],
              ),
            );
        return _cancel();
      case _Field.payment:
        if (_paid.method == null) return fail('Pick how it was paid.');
        if (_paid.amount == null) return fail('Enter the amount paid.');
        final d = _paid.date;
        return _saveBilling(
          s,
          SessionBilling(
            status: BillingStatus.paid,
            method: _paid.method,
            paidOn: DateTime(d.year, d.month, d.day),
            amount: _paid.amount,
            fee: feeToRecord(_paid, _biz),
            // Still the Stripe payment it was matched to.
            stripeId: r.billing.stripeId,
          ),
        );
    }
  }

  /// Need to bill and Billed save at once; Paid asks how and when, in a
  /// box in front of the page so it's seen at any screen size.
  Future<void> _pickStatus(SessionRow r, BillingStatus status) async {
    final b = r.billing;
    if (status == BillingStatus.paid) {
      final paid = await showDialog<PaymentDetails>(
        context: context,
        builder: (_) => _MarkPaidDialog(
          initial: _paymentDefaults(r),
          venmoFee: _biz.venmoFeeOn,
        ),
      );
      if (paid == null || !mounted) return;
      final d = paid.date;
      await _saveBilling(
        r.session,
        SessionBilling(
          status: BillingStatus.paid,
          method: paid.method,
          paidOn: DateTime(d.year, d.month, d.day),
          amount: paid.amount,
          fee: feeToRecord(paid, _biz),
          stripeId: b.stripeId,
        ),
      );
    } else if (status != b.status) {
      _saveBilling(r.session, SessionBilling(status: status, link: b.link));
    }
  }

  Future<void> _pickTime(ClientJobEntry s, bool start) async {
    final day = _editing == _Field.booking ? _day : (s.recorded ?? s).start;
    final current = (start ? _start : _end) ?? _start ?? day;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (picked == null || !mounted) return;
    final at = DateTime(
      day.year,
      day.month,
      day.day,
      picked.hour,
      picked.minute,
    );
    setState(() {
      _error = null;
      if (start) {
        // Moving a booking's start keeps its length.
        if (_editing == _Field.booking && _start != null && _end != null) {
          _end = at.add(_end!.difference(_start!));
        }
        _start = at;
      } else {
        _end = at;
      }
    });
  }

  /// Picks the day of a booking (keeping its times) or of a bill for
  /// extras.
  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(_day.year + 5),
    );
    if (picked == null || !mounted) return;
    DateTime moved(DateTime t) =>
        DateTime(picked.year, picked.month, picked.day, t.hour, t.minute);
    setState(() {
      _day = picked;
      if (_editing == _Field.booking) {
        _start = moved(_start!);
        _end = moved(_end!);
      }
    });
  }

  /// Picks a payment link made in the Stripe dashboard that bills this
  /// session: saved on it ("Billed"), and marked paid once it's paid.
  Future<void> _useStripeLink(SessionRow r) async {
    final stripe = ref.read(stripeProvider.notifier);
    await stripe.refresh(force: true);
    if (!mounted) return;
    final links = stripe.unusedLinks;
    final picked = await showDialog<StripeLink>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which Stripe link bills this session?'),
        children: [
          if (links.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Text(
                'No payment links made in the Stripe dashboard are waiting '
                'to be paid.',
              ),
            ),
          for (final l in links)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, l),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link),
                title: Text(l.name),
                subtitle: Text(
                  [
                    l.amount == null
                        ? 'Payer picks the amount'
                        : money(l.amount!),
                    l.url,
                  ].join('\n'),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await stripe.attachLink(r.client.id, r.session, picked);
  }

  /// "Venmo · how Ann likes to pay", "Zelle" (picked for it), or not set.
  static String _payMethodText(
    SavedAddress client,
    ClientJobEntry s,
    ClientContact payer,
  ) {
    final m = payMethodOf(client, s);
    if (m == null) return 'Not set (${payer.name} has no preference)';
    return [
      m.label,
      if (s.edit?.payWith == null) 'how ${payer.name} likes to pay',
    ].join(' · ');
  }

  /// The travel fee, and how it came about.
  static String _travelText(SessionPrice price) {
    final people = price.people > 1 ? ' × ${price.people}' : '';
    final worked =
        '${price.extraMinutes} min of driving$people = '
        '${money(price.travelWorkedOut)}';
    if (!price.travelOn) return '${money(price.travelAmount)} (taken off)';
    if (price.travelSet != null) {
      return '${money(price.travelSet!)}'
          '${price.extraMinutes > 0 ? ' (worked out: $worked)' : ''}';
    }
    return price.extraMinutes > 0 ? worked : 'None';
  }

  /// Takes a fee off the session, or puts it back.
  Future<void> _setFee(SessionRow r, {bool? surcharge, bool? travelFee}) {
    final old = r.session.edit ?? const SessionEdit();
    return _saveEdit(
      r.session,
      old.withChoices(
        payerId: old.payerId,
        surcharge: surcharge == null
            ? old.surcharge
            : (surcharge ? null : false),
        travelFee: travelFee == null
            ? old.travelFee
            : (travelFee ? null : false),
      ),
    );
  }

  /// Extra time on a session: bill it (a bill for extras), or give it.
  Future<void> _overtime(SessionRow r, Duration over, {required bool bill}) {
    final s = r.session;
    final old = s.edit ?? const SessionEdit();
    if (!bill) {
      return _saveEdit(
        s,
        old.withChoices(
          payerId: old.payerId,
          surcharge: old.surcharge,
          travelFee: old.travelFee,
          overtimeGiven: true,
        ),
      );
    }
    final c = _client();
    if (c == null) return Future.value();
    final charge = overtimeCharge(
      id: _uuid.v4(),
      client: c,
      e: s,
      over: over,
      biz: ref.read(settingsProvider).business,
    );
    return ref
        .read(addressesProvider.notifier)
        .replace(c.copyWith(charges: [...c.charges, charge]));
  }

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep it'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  /// Takes a booked session off its date (and the calendar), keeping it
  /// as Not scheduled until a new day is picked.
  Future<void> _postpone(SessionRow r) async {
    final ok = await _confirm(
      'Postpone this session?',
      'It comes off the calendar and shows as Not scheduled until you pick '
          'a new day. Its booking, who pays and any payment stay.',
      'Postpone',
    );
    if (!ok || !mounted) return;
    await saveBooking(
      ref,
      clientId: r.client.id,
      job: r.session.scheduled!.copyWith(undated: true),
    );
  }

  /// Changes who goes to the session (and so its price).
  Future<void> _pickTeam(SessionRow r) async {
    final booked = r.session.scheduled!;
    final picked = await showTeamDialog(
      context,
      team: ref.read(teamProvider),
      picked: booked.team,
      droveSeparately: booked.droveSeparately,
    );
    if (picked == null || !mounted) return;
    await saveBooking(
      ref,
      clientId: r.client.id,
      job: booked.copyWith(
        team: picked.team,
        droveSeparately: picked.team.length > 1 && picked.apart,
      ),
    );
  }

  /// Changes which of the client's addresses the booking goes to.
  Future<void> _pickStops(SessionRow r) async {
    final booked = r.session.scheduled!;
    final stops = await showStopsDialog(context, r.client, booked.stops);
    if (stops == null || !mounted) return;
    await saveBooking(
      ref,
      clientId: r.client.id,
      job: booked.copyWith(stops: stops),
    );
  }

  /// The session's status menu: an upcoming booking can be postponed (no
  /// date yet) or given a date.
  void _pickProgress(SessionRow r, SessionProgress p) {
    final s = r.session;
    if (p == s.progress) return;
    if (p == SessionProgress.notScheduled) {
      _postpone(r);
    } else if (p == SessionProgress.scheduled) {
      _begin(_Field.booking, r);
    }
  }

  Future<void> _cancelSession(SessionRow r) async {
    final paid = r.status == BillingStatus.paid;
    final ok = await _confirm(
      'Cancel this session?',
      'It comes off the calendar${paid ? ', and its payment record goes '
                'too (it\'s marked paid). Refund or move the payment first '
                'if it was paid ahead' : ''}.',
      'Cancel session',
    );
    if (!ok || !mounted) return;
    await cancelBooking(
      ref,
      clientId: r.client.id,
      bookingId: r.session.scheduled!.id,
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _deleteCharge(SessionRow r) async {
    final ok = await _confirm(
      'Delete this bill?',
      '${r.session.charge!.description} · '
          '${money(r.session.charge!.amount)}',
      'Delete',
    );
    if (!ok || !mounted) return;
    final c = _client();
    if (c == null) return;
    final id = r.session.charge!.id;
    await ref
        .read(addressesProvider.notifier)
        .replace(
          c.copyWith(
            charges: [
              for (final x in c.charges)
                if (x.id != id) x,
            ],
            billing: {
              for (final e in c.billing.entries)
                if (e.key != id) e.key: e.value,
            },
            sessionEdits: {
              for (final e in c.sessionEdits.entries)
                if (e.key != id) e.key: e.value,
            },
          ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final r = _row;
    final theme = Theme.of(context);
    final s = r.session;
    final job = s.job;
    final b = r.billing;
    final fix = s.edit;
    final was = s.recorded ?? s;
    final done = s.state == ClientJobState.completed;
    final upcoming = s.state == ClientJobState.upcoming;
    final charge = s.charge;
    final biz = ref.watch(settingsProvider.select((x) => x.business));
    final team = ref.watch(teamProvider);
    final price = priceOf(r.client, s, biz);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    // A section: its title over a strong line; each fact under it is a
    // row of the table, with a line under it.
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Divider(height: 2, thickness: 2, color: theme.colorScheme.outline),
        ],
      ),
    );
    Widget tableRow(Widget child, {VoidCallback? onTap}) => DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: child,
        ),
      ),
    );
    Widget label(String text) => SizedBox(
      width: 130,
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(text, style: muted),
      ),
    );
    // On a phone each fact's name goes above it, so the value gets the
    // whole width.
    final narrow = isNarrow(context);
    Widget fact(
      String name,
      String value, {
      bool edited = false,
      _Field? edit,
      Widget? trailing,
    }) {
      final plain = edit == null && trailing == null;
      // The pencil (and any other button) right after the value, so it's
      // clear which fact it changes.
      final cell = Align(
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: plain ? 4 : 0),
                child: Text.rich(
                  TextSpan(
                    text: value,
                    children: [
                      if (edited)
                        TextSpan(
                          text: '  (edited)',
                          style: TextStyle(color: theme.colorScheme.primary),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            ?trailing,
            if (edit != null)
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: 'Edit ${name.toLowerCase()}',
                visualDensity: VisualDensity.compact,
                onPressed: _editing == null ? () => _begin(edit, r) : null,
              ),
          ],
        ),
      );
      // Tapping anywhere on an editable row edits it too.
      final onTap = edit != null && _editing == null
          ? () => _begin(edit, r)
          : null;
      if (narrow) {
        return tableRow(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: small),
              cell,
            ],
          ),
          onTap: onTap,
        );
      }
      return tableRow(
        Row(
          children: [
            label(name),
            Expanded(child: cell),
          ],
        ),
        onTap: onTap,
      );
    }

    // The fact being changed: its editor, then Save / Cancel (and, once
    // changed, a way back to what was recorded).
    Widget editor(
      String name,
      List<Widget> fields, {
      bool canReset = false,
      String resetLabel = 'Use recorded',
      Key? key,
    }) => Container(
      key: key,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.primary),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(name, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          ...fields,
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: [
              if (canReset)
                TextButton(
                  onPressed: () => _save(r, reset: true),
                  child: Text(resetLabel),
                ),
              TextButton(onPressed: _cancel, child: const Text('Cancel')),
              FilledButton(
                onPressed: () => _save(r),
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
    Widget textEditor(
      String name, {
      required String helper,
      String? hint,
      bool number = true,
      bool canReset = false,
      String resetLabel = 'Use recorded',
    }) => editor(
      name,
      [
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.multiline,
          maxLines: number ? 1 : 4,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: name,
            hintText: hint,
            helperText: helper,
            helperMaxLines: 4,
            isDense: true,
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: number ? (_) => _save(r) : null,
        ),
      ],
      canReset: canReset,
      resetLabel: resetLabel,
    );
    // Start and end buttons (and the day, for a booking).
    Widget timeButtons({bool withDay = false}) => Row(
      children: [
        if (withDay) ...[
          Expanded(
            child: OutlinedButton(
              onPressed: _pickDay,
              child: Column(
                children: [
                  Text('Day', style: small),
                  Text(formatShortDate(_day)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        for (final (i, (name, at)) in [
          (withDay ? 'Start' : 'Started', _start),
          (withDay ? 'End' : 'Ended', _end),
        ].indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: () => _pickTime(s, i == 0),
              child: Column(
                children: [
                  Text(name, style: small),
                  Text(at == null ? 'Set' : formatClock(at)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
    String span(DateTime a, DateTime? b) => b == null
        ? '${formatClock(a)} – now'
        : '${formatClock(a)} – ${formatClock(b)}';

    final booked = s.scheduled;
    final link = b.link;
    final timesEdited = fix?.start != null || fix?.end != null;
    // This client's own stops, when there was more than one.
    final visits = [
      if (job != null)
        for (final v in job.visits)
          if (v.isTo(r.client.name)) v,
    ];
    final withName = 'With ${r.client.name}';
    final usualTime =
        (_start != null && _end != null && !_end!.isBefore(_start!)
            ? _end!.difference(_start!)
            : null) ??
        (s.recorded ?? s).withClient ??
        s.scheduled?.duration;
    final payer = payerOf(r.client, s);
    final over = overtimeOf(r.client, s);
    final overtimeBill = charge != null
        ? null
        : r.client.charges
              .where((c) => s.billingKeys.contains(c.sessionKey))
              .firstOrNull;
    final needs = upcoming ? stillNeeded(r.client, r.status) : const [];
    final now = ref.read(clockProvider)();

    void openCharge(ClientCharge c) {
      final row = ref
          .read(allSessionsProvider)
          .where((x) => x.session.charge?.id == c.id)
          .firstOrNull;
      if (row != null) openSessionDetails(context, row);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(charge != null ? 'Bill for extras' : 'Session details'),
        actions: const [RefreshAllButton()],
      ),
      body: PageListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ClientPage(clientId: r.client.id),
              ),
            ),
            child: Text(
              r.client.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          if (charge == null && upcoming && booked != null)
            // A booking ahead: when it is, big and clear.
            _WhenCard(
              booked: booked,
              now: now,
              onChange: _editing == null
                  ? () => _begin(_Field.booking, r)
                  : null,
            )
          else
            Text(
              [
                s.undated
                    ? 'No date yet'
                    : '${longDay(s.start)}, ${s.start.year}',
                if (charge != null) 'Extra work',
              ].join(' · '),
              style: theme.textTheme.titleMedium,
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // The session's status: for a booking ahead, a dropdown to
              // postpone it or give it a date.
              if (charge == null)
                upcoming && booked != null
                    ? PopupMenuButton<SessionProgress>(
                        tooltip: 'Change session status',
                        enabled: _editing == null,
                        initialValue: s.progress,
                        onSelected: (v) => _pickProgress(r, v),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: SessionProgress.notScheduled,
                            child: Text(
                              s.undated
                                  ? 'Not scheduled'
                                  : 'Not scheduled (postpone)',
                            ),
                          ),
                          PopupMenuItem(
                            value: SessionProgress.scheduled,
                            child: Text(
                              s.undated
                                  ? 'Scheduled (pick a day)'
                                  : 'Scheduled',
                            ),
                          ),
                        ],
                        child: StatusPill.progress(
                          context,
                          s.progress,
                          dropdown: true,
                          large: true,
                        ),
                      )
                    : StatusPill.progress(context, s.progress, large: true),
              // The billing status: a dropdown.
              PopupMenuButton<BillingStatus>(
                tooltip: 'Change billing status',
                enabled: _editing == null,
                initialValue: b.status,
                onSelected: (v) => _pickStatus(r, v),
                itemBuilder: (_) => [
                  for (final v in BillingStatus.values)
                    PopupMenuItem(value: v, child: Text(v.label)),
                ],
                child: StatusPill.billing(
                  context,
                  b.status,
                  dropdown: true,
                  large: true,
                ),
              ),
              if (r.amount != null)
                Text(money(r.amount!), style: theme.textTheme.titleMedium),
              if (upcoming && booked != null && !booked.undated)
                Chip(
                  avatar: Icon(
                    needs.isEmpty
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 18,
                    color: needs.isEmpty
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
                  label: Text(
                    needs.isEmpty ? 'Ready' : 'Needs ${needs.join(' and ')}',
                  ),
                  backgroundColor: needsAttention(r, now)
                      ? theme.colorScheme.errorContainer
                      : null,
                ),
            ],
          ),

          // ---------------------------------------- a bill for extra work
          if (charge != null) ...[
            heading('The work'),
            if (_editing == _Field.charge)
              editor('Bill for extras', [
                TextField(
                  controller: _text,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What it was for',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _pickDay,
                        child: Column(
                          children: [
                            Text('Day', style: small),
                            Text(formatShortDate(_day)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _amount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Amount',
                          prefixText: '\$ ',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ])
            else ...[
              fact('For', charge.description, edit: _Field.charge),
              fact('Day', formatShortDate(charge.date), edit: _Field.charge),
              if (charge.minutes != null)
                fact(
                  'Time',
                  '${formatHours(Duration(minutes: charge.minutes!))} at '
                      '${money(r.client.hourlyRate)}/hr',
                ),
              fact('Amount', money(charge.amount), edit: _Field.charge),
            ],
          ],

          // ------------------------------------------------- the booking
          if (charge == null && upcoming && booked != null) ...[
            heading('Booking'),
            if (_editing == _Field.booking)
              editor('Booked', [timeButtons(withDay: true)])
            else
              fact(
                'Booked',
                '${booked.undated ? 'No date yet' : formatShortDate(booked.start)}'
                    ' · ${span(booked.start, booked.end)}',
                edit: _Field.booking,
              ),
            fact(
              r.client.stopsOf(booked).length > 1 ? 'Addresses' : 'Address',
              [
                for (final p in sessionPlaces(r.client, r.session))
                  [p.label, if (p.address.isNotEmpty) p.address].join(' · '),
              ].join('\n'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (r.client.locations.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      tooltip: 'Change addresses',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _pickStops(r),
                    ),
                  if (r.client.placeOf(booked).address.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.directions_outlined, size: 18),
                      tooltip: 'Navigate',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final places = sessionPlaces(r.client, r.session);
                        if (places.length > 1) {
                          showAddressDialog(context, r.client.name, places);
                          return;
                        }
                        final p = r.client.placeOf(booked);
                        openClientLink(
                          context,
                          directionsUri(p.address, p.placeId),
                        );
                      },
                    ),
                ],
              ),
            ),
            fact('Rate', '${money(r.client.hourlyRate)}/hr'),
            if (_editing == _Field.notes)
              textEditor('Notes', helper: 'About this session', number: false)
            else
              fact(
                'Notes',
                booked.notes.isEmpty ? 'None' : booked.notes,
                edit: _Field.notes,
              ),
          ],

          // ------------------------------------------ time with the client
          if (charge == null && !upcoming) ...[
            heading('Time'),
            if (booked != null) fact('Booked', span(booked.start, booked.end)),
            if (booked != null && booked.notes.isNotEmpty)
              fact('Booking notes', booked.notes),
            if (_editing == _Field.times)
              editor(withName, [
                timeButtons(),
                if (was.job != null && was.end != null) ...[
                  const SizedBox(height: 4),
                  Text('Recorded ${span(was.start, was.end)}', style: small),
                ],
              ], canReset: timesEdited)
            else if (job != null || timesEdited)
              fact(
                withName,
                span(s.start, s.end),
                edited: timesEdited,
                edit: done ? _Field.times : null,
              )
            else if (!s.timeTracked)
              fact(
                withName,
                'Not timed (trips only)',
                edit: done ? _Field.times : null,
              )
            else
              fact(
                withName,
                'Nothing recorded by the phone',
                edit: done ? _Field.times : null,
              ),
            if (timesEdited && was.job != null && _editing != _Field.times)
              fact('As recorded', span(was.start, was.end)),
            if (visits.length > 1)
              for (final v in visits)
                fact(
                  _placeName(v.client, r.client.name),
                  '${span(v.arrived, v.left)} · '
                  '${formatHours(v.length(job!.end ?? DateTime.now()))}',
                ),
            if (_editing == _Field.billedTime)
              textEditor(
                'Billed time, in hours',
                hint: 'e.g. 2.5 or 2:30',
                helper: usualTime == null
                    ? 'Blank: from the start and end'
                    : 'Blank: ${formatHours(usualTime)}',
                canReset: fix?.time != null,
              )
            else if (s.time != null || done)
              fact(
                'Billed time',
                s.time == null ? 'Not set' : formatHours(s.time!),
                edited: fix?.time != null,
                edit: done ? _Field.billedTime : null,
              ),
            // Ran past the booked time: bill it, or give it.
            if (over != null)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 6),
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      'Ran ${formatHours(over)} over the booked time',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                    ),
                    FilledButton(
                      onPressed: () => _overtime(r, over, bill: true),
                      child: const Text('Bill it'),
                    ),
                    TextButton(
                      onPressed: () => _overtime(r, over, bill: false),
                      child: const Text('Give it'),
                    ),
                  ],
                ),
              ),
            if (fix?.overtimeGiven ?? false)
              fact(
                'Ran over',
                'Extra time given free',
                trailing: TextButton(
                  onPressed: () {
                    final old = fix!;
                    _saveEdit(
                      s,
                      old.withChoices(
                        payerId: old.payerId,
                        surcharge: old.surcharge,
                        travelFee: old.travelFee,
                        overtimeGiven: false,
                      ),
                    );
                  },
                  child: const Text('Undo'),
                ),
              ),
            if (overtimeBill != null)
              fact(
                'Extra time',
                'Billed separately: ${money(overtimeBill.amount)}',
                trailing: TextButton(
                  onPressed: () => openCharge(overtimeBill),
                  child: const Text('Open'),
                ),
              ),
            if (_editing == _Field.notes)
              textEditor('Notes', helper: 'About this session', number: false)
            else if (s.notes.isNotEmpty || done)
              fact(
                'Notes',
                s.notes.isEmpty ? 'None' : s.notes,
                edit: done ? _Field.notes : null,
              ),

            heading('Driving'),
            if (s.drives.isNotEmpty)
              for (final d in s.drives)
                fact(
                  d.leg.label,
                  '${formatClock(d.trip.date)} · '
                  '${d.trip.miles.toStringAsFixed(1)} mi'
                  '${d.trip.estimated ? ' (estimate)' : ''}\n'
                  'From ${_where(d.trip.from)}\n'
                  'To ${_where(d.trip.to)}',
                )
            else if (job != null)
              fact(
                'Drives',
                'Each drive shows here once the phone has the latest '
                    'version of the app.',
              ),
            if (_editing == _Field.miles)
              textEditor(
                'Miles driven',
                helper:
                    'Blank: as driven (${was.driveMiles.toStringAsFixed(1)} mi)',
                canReset: fix?.miles != null,
              )
            else
              fact(
                'Total',
                s.driveMiles > 0 || fix?.miles != null
                    ? '${s.driveMiles.toStringAsFixed(1)} mi'
                    : 'No drives recorded',
                edited: fix?.miles != null,
                edit: done ? _Field.miles : null,
              ),
          ],

          heading('Billing'),
          if (_editing == _Field.payer)
            editor('Paying', [
              DropdownButtonFormField<String>(
                initialValue: _payerId,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: [
                  for (final p in r.client.everyone)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        [
                          p.name,
                          if (p.paysHow.isNotEmpty) p.paysHow,
                        ].join(' · '),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() => _payerId = id),
              ),
              const SizedBox(height: 4),
              Text(
                'Usually ${r.client.defaultPayer.name}. Set who pays on the '
                'client\'s page.',
                style: small,
              ),
            ])
          else
            fact(
              'Paying',
              [
                payer.name,
                if (payer.taxReceipt == true) 'tax receipt',
              ].join(' · '),
              edit: _Field.payer,
            ),
          if (_editing == _Field.payWith)
            editor('Payment method', [
              DropdownButtonFormField<PreferredPayment>(
                key: const Key('payWithPick'),
                initialValue: _payWith,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                hint: const Text('Pick how it\'s paid'),
                items: [
                  for (final m in PreferredPayment.values)
                    DropdownMenuItem(
                      value: m,
                      child: Text(
                        m == payer.payment
                            ? '${m.label} (how ${payer.name} likes to pay)'
                            : m.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (m) => setState(() => _payWith = m),
              ),
              const SizedBox(height: 4),
              Text(
                'Credit card: the bill carries a Stripe link, and the '
                'payment is found by itself. Venmo and Zelle: the bill says '
                'where to send it (set in Settings). Venmo, Zelle, cash and '
                'check payments are recorded by hand.',
                style: small,
              ),
            ])
          else
            fact(
              'Payment method',
              _payMethodText(r.client, s, payer),
              edited: s.edit?.payWith != null,
              edit: _Field.payWith,
            ),
          if (charge == null && s.scheduled != null && team.isNotEmpty)
            fact(
              'Team',
              s.scheduled!.team.isEmpty
                  ? 'Not picked (priced for 1 person)'
                  : '${teamNames(s.scheduled!, team)}'
                        '${s.scheduled!.team.length > 1 ? (s.scheduled!.droveSeparately ? ' · driving separately' : ' · riding together') : ''}',
              trailing: IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: 'Change team',
                visualDensity: VisualDensity.compact,
                onPressed: _editing == null ? () => _pickTeam(r) : null,
              ),
            ),
          if (price != null) ...[
            fact(
              'Time',
              '${formatHours(price.time)} at '
                  '${money(r.client.hourlyRate)}/hr'
                  '${price.people > 1 ? ' × ${peopleText(price.people)}' : ''}'
                  ' = ${money(price.base)}',
            ),
            if (price.hasSurcharge)
              fact(
                'Night & weekend',
                '${formatHours(Duration(minutes: price.nightMinutes))} at '
                    '${money(biz.surchargePerHour)}/hr'
                    '${price.people > 1 ? ' × ${price.people}' : ''} = '
                    '${money(price.surchargeAmount)}'
                    '${price.surchargeOn ? '' : ' (taken off)'}',
                trailing: Switch(
                  value: price.surchargeOn,
                  onChanged: _editing == null
                      ? (v) => _setFee(r, surcharge: v)
                      : null,
                ),
              ),
            // Can be changed until the session is billed.
            if (_editing == _Field.travel)
              textEditor(
                'Travel fee',
                hint: amountText(price.travelWorkedOut),
                helper: travelHelp(price),
                canReset: fix?.travelAmount != null || fix?.travelFee == false,
                resetLabel: 'Use worked out',
              )
            else if (price.hasTravelFee || b.status == BillingStatus.needToBill)
              fact(
                'Travel fee',
                _travelText(price),
                edited: fix?.travelAmount != null || !price.travelOn,
                edit: b.status == BillingStatus.needToBill
                    ? _Field.travel
                    : null,
              ),
          ],
          // Things bought for it, billed with it.
          if (charge == null)
            tableRow(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (narrow) Text('Extra expenses', style: small),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!narrow)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: label('Extra expenses'),
                        ),
                      Expanded(
                        child: SessionExtrasList(
                          extras: fix?.extras ?? const [],
                          enabled: true,
                          onChanged: (x) => _saveEdit(
                            s,
                            (fix ?? const SessionEdit()).withExtras(x),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (charge == null)
            fact(
              b.status == BillingStatus.paid && b.amount != null
                  ? 'Price'
                  : 'Amount',
              price == null
                  ? (r.amount == null ? 'Not set' : money(r.amount!))
                  : money(price.total),
            ),
          // Changed since the link went out: the bill sent is out of date.
          if (charge == null &&
              b.status == BillingStatus.billed &&
              link != null &&
              price != null &&
              (price.total - link.amount).abs() >= 0.005)
            Container(
              key: const Key('billOutOfDate'),
              margin: const EdgeInsets.symmetric(vertical: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'The bill sent was for ${money(link.amount)}, but the '
                      'session now comes to ${money(price.total)}. Resend the '
                      'bill to send a link for the new amount.',
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_editing == _Field.payment)
            editor('Paid', [
              PaymentFields(
                initial: _paid,
                lastDate: DateTime.now(),
                venmoFee: _biz.venmoFeeOn,
                onChanged: (p) => setState(() {
                  _paid = p;
                  _error = null;
                }),
              ),
            ])
          else if (b.status == BillingStatus.paid) ...[
            fact('Paid by', b.method?.label ?? 'Not set', edit: _Field.payment),
            fact(
              'Paid on',
              b.paidOn == null ? 'Not set' : formatShortDate(b.paidOn!),
              edit: _Field.payment,
            ),
            fact(
              'Amount paid',
              b.amount == null ? 'Not set' : money(b.amount!),
              edit: _Field.payment,
            ),
            if (b.method == PaymentMethod.venmo && b.amount != null)
              () {
                final fee = b.fee ?? _biz.venmoFeeOn(b.amount!);
                return fact(
                  'Venmo fee',
                  '${money(fee)} · you keep ${money(b.amount! - fee)}',
                  edit: _Field.payment,
                );
              }(),
          ],
          if (b.stripeId != null) fact('Stripe', 'Paid through Stripe'),
          if (link != null)
            fact(
              'Payment link',
              '${money(link.amount)} · sent ${formatShortDate(link.createdOn)}'
                  '\n${link.url}',
              trailing: b.status == BillingStatus.billed
                  ? TextButton(
                      onPressed: () => ref
                          .read(stripeProvider.notifier)
                          .detachLink(r.client.id, s),
                      child: const Text('Not this link'),
                    )
                  : null,
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (b.status != BillingStatus.paid &&
                  s.state != ClientJobState.inProgress)
                FilledButton.icon(
                  onPressed: () => showSendBillDialog(
                    context,
                    clientId: r.client.id,
                    session: s,
                  ),
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                    upcoming
                        ? (b.status == BillingStatus.billed
                              ? 'Resend pre-pay link'
                              : 'Send pre-pay link')
                        : b.status == BillingStatus.billed
                        ? 'Resend bill'
                        : 'Send bill',
                  ),
                ),
              if (b.status == BillingStatus.needToBill &&
                  ref.watch(stripeKeyProvider) != null &&
                  paysByStripe(r.client, s))
                OutlinedButton.icon(
                  onPressed: () => _useStripeLink(r),
                  icon: const Icon(Icons.link),
                  label: const Text('Use a Stripe link'),
                ),
              if (upcoming && booked != null)
                OutlinedButton.icon(
                  onPressed: _editing == null
                      ? () => booked.undated
                            ? _begin(_Field.booking, r)
                            : _postpone(r)
                      : null,
                  icon: Icon(
                    booked.undated
                        ? Icons.event_available_outlined
                        : Icons.event_repeat_outlined,
                  ),
                  label: Text(booked.undated ? 'Pick a day' : 'Postpone'),
                ),
              if (upcoming && booked != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: _editing == null ? () => _cancelSession(r) : null,
                  icon: const Icon(Icons.event_busy_outlined),
                  label: const Text('Cancel session'),
                ),
              if (charge != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: _editing == null ? () => _deleteCharge(r) : null,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete bill'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Storage unit" for a stop named "Jane Smith (Storage unit)", else the
/// client's name.
String _placeName(String stop, String client) =>
    stop.startsWith('$client (') && stop.endsWith(')')
    ? stop.substring(client.length + 2, stop.length - 1)
    : stop;

/// "Home, 25 Main St" or "Jane Smith, 1 Elm St": the place's name, then its
/// street address.
String _where(Place p) {
  final street = p.address.split(',').first.trim();
  if (street.isEmpty || street == p.label) return p.label;
  return '${p.label}, $street';
}

String _hoursText(Duration d) {
  final h = d.inMinutes / 60;
  return h == h.roundToDouble() ? '${h.round()}' : '$h';
}

const _badHours = Duration(minutes: -1);

/// "2.5" or "2:30" as a length of time; null if blank, [_badHours] if it
/// isn't one.
Duration? _parseHours(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final colon = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(t);
  if (colon != null) {
    return Duration(hours: int.parse(colon[1]!), minutes: int.parse(colon[2]!));
  }
  final h = double.tryParse(t);
  if (h == null || h < 0 || h > 24) return _badHours;
  return Duration(minutes: (h * 60).round());
}

/// Same to the minute (both unset counts as the same).
bool _sameMinute(DateTime? a, DateTime? b) => a == null || b == null
    ? a == b
    : a.millisecondsSinceEpoch ~/ 60000 == b.millisecondsSinceEpoch ~/ 60000;

/// Opens [SessionDetailsPage] for [row].
void openSessionDetails(BuildContext context, SessionRow row) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => SessionDetailsPage(row: row)));

/// When an upcoming session is booked: the day, the times and how long,
/// and how soon ("Tomorrow"), with a button to change it.
class _WhenCard extends StatelessWidget {
  const _WhenCard({
    required this.booked,
    required this.now,
    required this.onChange,
  });

  final ScheduledJob booked;
  final DateTime now;

  /// Edits the day and times; null while something else is being edited.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = progressColors(
      booked.undated ? SessionProgress.notScheduled : SessionProgress.scheduled,
      theme.colorScheme,
    );
    final end = booked.end;
    final away = booked.undated ? null : daysAway(booked.start, now);
    // A smaller icon on a phone, leaving the day and time more room.
    final narrow = isNarrow(context);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: EdgeInsets.fromLTRB(narrow ? 12 : 16, 12, 8, 12),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            booked.undated ? Icons.event_busy_outlined : Icons.event_outlined,
            size: narrow ? 24 : 32,
            color: colors.fg,
          ),
          SizedBox(width: narrow ? 12 : 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (away != null)
                  Text(
                    away,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.fg,
                    ),
                  ),
                Text(
                  booked.undated
                      ? 'No date yet'
                      : '${longDay(booked.start)}, ${booked.start.year}',
                  style: theme.textTheme.titleLarge?.copyWith(color: colors.fg),
                ),
                Text(
                  [
                    end == null
                        ? formatClock(booked.start)
                        : '${formatClock(booked.start)} – ${formatClock(end)}',
                    if (booked.duration case final d? when !d.isNegative)
                      formatHours(d),
                    if (booked.undated) 'planned',
                  ].join(' · '),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.fg,
                  ),
                ),
              ],
            ),
          ),
          if (onChange != null)
            IconButton(
              icon: Icon(Icons.edit_outlined, color: colors.fg),
              tooltip: booked.undated ? 'Pick a day' : 'Change day or time',
              onPressed: onChange,
            ),
        ],
      ),
    );
  }
}

/// How, when and how much a session was paid, asked when it's marked
/// Paid. Returns the details, or null if cancelled.
class _MarkPaidDialog extends StatefulWidget {
  const _MarkPaidDialog({required this.initial, required this.venmoFee});

  final PaymentDetails initial;
  final double Function(double amount) venmoFee;

  @override
  State<_MarkPaidDialog> createState() => _MarkPaidDialogState();
}

class _MarkPaidDialogState extends State<_MarkPaidDialog> {
  late PaymentDetails _paid = widget.initial;
  String? _error;

  void _save() {
    if (_paid.method == null) {
      return setState(() => _error = 'Pick how it was paid.');
    }
    if (_paid.amount == null) {
      return setState(() => _error = 'Enter the amount paid.');
    }
    Navigator.of(context).pop(_paid);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('markPaidDialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Text('Mark as paid'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PaymentFields(
                initial: _paid,
                lastDate: DateTime.now(),
                venmoFee: widget.venmoFee,
                onChanged: (p) => setState(() {
                  _paid = p;
                  _error = null;
                }),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
