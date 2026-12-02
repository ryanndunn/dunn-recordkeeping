import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/place.dart';
import '../../models/saved_address.dart';
import '../../services/client_jobs.dart';
import '../../services/club.dart' show longDay;
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../../widgets/page_body.dart';
import '../../widgets/payment_fields.dart';
import '../../widgets/refresh_all_button.dart';
import '../clients/client_page.dart';
import '../clients/client_status.dart';
import 'payments_screen.dart' show money;
import 'send_bill_dialog.dart';

/// What's being changed on the details page (one thing at a time).
enum _Field { times, billedTime, miles, notes, payment }

/// Everything about one client's session: when it was booked, the time
/// with them, the drives there, between their addresses and back, and its
/// billing. Each fact with a pencil can be corrected right where it shows,
/// and the billing status is a dropdown.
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
  final _text = TextEditingController();
  PaymentDetails _paid = (method: null, date: DateTime.now(), amount: null);
  String? _error;
  final _paymentKey = GlobalKey();

  @override
  void dispose() {
    _text.dispose();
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
          _text.text = s.notes;
        case _Field.payment:
          final b = r.billing;
          _paid = (
            method: b.method,
            date: b.paidOn ?? DateTime.now(),
            amount: b.amount ?? r.amount,
          );
      }
    });
    if (f == _Field.payment) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _paymentKey.currentContext;
        if (c != null && c.mounted) Scrollable.ensureVisible(c);
      });
    }
  }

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
        return _saveEdit(s, edit(notes: _text.text.trim()));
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
            // Still the Stripe payment it was matched to.
            stripeId: r.billing.stripeId,
          ),
        );
    }
  }

  /// Need to bill and Billed save at once; Paid asks how and when.
  void _pickStatus(SessionRow r, BillingStatus status) {
    final b = r.billing;
    if (status == BillingStatus.paid) {
      _begin(_Field.payment, r);
    } else if (status != b.status) {
      _saveBilling(r.session, SessionBilling(status: status, link: b.link));
    }
  }

  Future<void> _pickTime(ClientJobEntry s, bool start) async {
    final day = (s.recorded ?? s).start;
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
        _start = at;
      } else {
        _end = at;
      }
    });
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
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
      child: Text(text, style: theme.textTheme.titleMedium),
    );
    Widget label(String text) => SizedBox(
      width: 130,
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(text, style: muted),
      ),
    );
    Widget fact(
      String name,
      String value, {
      bool edited = false,
      _Field? edit,
    }) => Padding(
      padding: EdgeInsets.symmetric(vertical: edit == null ? 3 : 0),
      child: Row(
        crossAxisAlignment: edit == null
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          label(name),
          Expanded(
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
    }) => editor(name, [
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
          isDense: true,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: number ? (_) => _save(r) : null,
      ),
    ], canReset: canReset);
    String span(DateTime a, DateTime? b) => b == null
        ? '${formatClock(a)} – now'
        : '${formatClock(a)} – ${formatClock(b)}';

    final booked = s.scheduled;
    final state = switch (s.state) {
      ClientJobState.upcoming => 'Upcoming',
      ClientJobState.inProgress => 'In progress',
      ClientJobState.completed => 'Done',
    };
    final colors = billingColors(b.status, theme.colorScheme);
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Session details'),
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
          Text(
            '${longDay(s.start)}, ${s.start.year} · $state',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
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
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
                  decoration: BoxDecoration(
                    color: colors.bg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        b.status.label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.fg,
                        ),
                      ),
                      Icon(Icons.arrow_drop_down, color: colors.fg),
                    ],
                  ),
                ),
              ),
              if (r.amount != null)
                Text(money(r.amount!), style: theme.textTheme.titleMedium),
            ],
          ),

          heading('Time'),
          if (booked != null) fact('Booked', span(booked.start, booked.end)),
          if (booked != null && booked.notes.isNotEmpty)
            fact('Booking notes', booked.notes),
          if (_editing == _Field.times)
            editor(withName, [
              Row(
                children: [
                  for (final (i, (name, at)) in [
                    ('Started', _start),
                    ('Ended', _end),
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
              ),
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
          else if (booked == null || s.state != ClientJobState.upcoming)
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

          heading('Billing'),
          fact(
            'Amount',
            r.amount == null
                ? 'Not set'
                : '${money(r.amount!)}'
                      '${b.amount == null ? ' at ${money(r.client.hourlyRate)}/hr' : ''}',
          ),
          if (_editing == _Field.payment)
            editor('Paid', [
              PaymentFields(
                initial: _paid,
                lastDate: DateTime.now(),
                onChanged: (p) => setState(() {
                  _paid = p;
                  _error = null;
                }),
              ),
            ], key: _paymentKey)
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
          ],
          if (b.stripeId != null) fact('Stripe', 'Paid through Stripe'),
          if (link != null)
            fact(
              'Payment link',
              '${money(link.amount)} · sent ${formatShortDate(link.createdOn)}'
                  '\n${link.url}',
            ),
          if (b.status != BillingStatus.paid) ...[
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => showSendBillDialog(
                  context,
                  clientId: r.client.id,
                  session: s,
                ),
                icon: const Icon(Icons.send_outlined),
                label: Text(
                  b.status == BillingStatus.billed
                      ? 'Resend bill'
                      : 'Send bill',
                ),
              ),
            ),
          ],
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

/// A small text button: "Details", which opens a session's details, or
/// another small action for a session row.
class DetailsButton extends StatelessWidget {
  const DetailsButton({
    super.key,
    required this.onPressed,
    this.label = 'Details',
  });

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 32),
      textStyle: Theme.of(context).textTheme.labelMedium,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}
