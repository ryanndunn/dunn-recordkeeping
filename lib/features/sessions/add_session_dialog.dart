import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/saved_address.dart';
import '../../models/team.dart';
import '../../services/client_jobs.dart';
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../state/bookings.dart';
import '../../state/providers.dart';
import '../../state/team_provider.dart';
import '../../services/pricing.dart' show SessionPrice;
import '../../widgets/ledger_table.dart' show money;
import '../../widgets/payment_fields.dart' show amountText, parseAmount;
import '../clients/client_status.dart';
import 'session_badges.dart' show StopsPicker, placeOfStop;
import 'session_extras.dart';
import 'team_picker.dart';

const _uuid = Uuid();
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Books a session: the client ([clientId], or picked here), day, start
/// and end, who pays, and notes. Shows where it is, the rate, how the
/// payer likes to pay, and the price with any night, weekend or travel
/// fees. The drive is recorded by the phone, so isn't asked for.
///
/// Or, with "Pencil in only" ([pencil] to start that way), just marks the
/// client, day and times on the calendar, for someone who hasn't said yes
/// yet. [hold], pencilled in before for [clientId], opens it to change,
/// or (with [pencil] false) to make it a session. Returns the new
/// booking's (or hold's) ID, or null if nothing was saved.
Future<String?> showAddSessionDialog(
  BuildContext context, {
  String? clientId,
  DateTime? start,
  bool pencil = false,
  ScheduledJob? hold,
}) => showDialog<String>(
  context: context,
  builder: (_) => AddSessionDialog(
    clientId: clientId,
    initialStart: start,
    pencil: pencil,
    hold: hold,
  ),
);

class AddSessionDialog extends ConsumerStatefulWidget {
  const AddSessionDialog({
    super.key,
    this.clientId,
    this.initialStart,
    this.pencil = false,
    this.hold,
  });

  final String? clientId;
  final DateTime? initialStart;
  final bool pencil;

  /// Time pencilled in before (for [clientId]), to change or make a
  /// session.
  final ScheduledJob? hold;

  @override
  ConsumerState<AddSessionDialog> createState() => _AddSessionState();
}

class _AddSessionState extends ConsumerState<AddSessionDialog> {
  /// Length of a new booking until an end time is picked.
  static const _defaultLength = Duration(hours: 3);

  late String? _clientId = widget.clientId;

  /// Just pencil the client in on the calendar, not a session.
  late bool _pencil = widget.pencil;
  late DateTime _day = () {
    final s = widget.hold?.start ?? widget.initialStart;
    if (s != null) return DateTime(s.year, s.month, s.day);
    final tomorrow = ref.read(clockProvider)().add(const Duration(days: 1));
    return DateTime(tomorrow.year, tomorrow.month, tomorrow.day);
  }();
  late TimeOfDay _start = switch (widget.hold?.start ?? widget.initialStart) {
    final s? => TimeOfDay.fromDateTime(s),
    null => const TimeOfDay(hour: 9, minute: 0),
  };
  late TimeOfDay _end = TimeOfDay.fromDateTime(
    widget.hold?.end ?? _at(_start).add(_defaultLength),
  );
  String? _payerId;

  /// How it's to be paid, if picked (null: how the payer likes to pay).
  PreferredPayment? _payWith;

  /// The client's addresses it goes to (empty: just the main one).
  List<String> _stops = const [];
  bool _surcharge = true;

  /// A travel fee typed in. Blank: the one worked out from the drive.
  final _travel = TextEditingController();

  /// Things bought for it, billed with it.
  List<SessionExtra> _extras = const [];

  /// Who goes: those who go by default, to start.
  late List<String> _team = defaultTeam(ref.read(teamProvider));
  bool _apart = false;

  /// Planned, but the day isn't picked yet.
  bool _undated = false;
  bool _saving = false;
  late final _notes = TextEditingController(text: widget.hold?.notes ?? '');

  @override
  void dispose() {
    _notes.dispose();
    _travel.dispose();
    super.dispose();
  }

  DateTime _at(TimeOfDay t) =>
      DateTime(_day.year, _day.month, _day.day, t.hour, t.minute);

  bool get _valid => _at(_end).isAfter(_at(_start));

  /// The travel fee typed in, or null if blank.
  double? get _travelSet => parseAmount(_travel.text);

  bool get _travelBad => _travel.text.trim().isNotEmpty && _travelSet == null;

  SavedAddress? get _client => _clientId == null
      ? null
      : ref
            .watch(addressesProvider)
            .where((c) => c.id == _clientId)
            .firstOrNull;

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(_day.year + 5),
    );
    if (picked != null) setState(() => _day = picked);
  }

  Future<void> _pickStart() async {
    final picked = await showTimePicker(context: context, initialTime: _start);
    if (picked == null) return;
    setState(() {
      // Moving the start keeps the length.
      final length = _valid
          ? _at(_end).difference(_at(_start))
          : _defaultLength;
      _start = picked;
      _end = TimeOfDay.fromDateTime(_at(picked).add(length));
    });
  }

  Future<void> _pickEnd() async {
    final picked = await showTimePicker(context: context, initialTime: _end);
    if (picked != null) setState(() => _end = picked);
  }

  /// " to Storage unit": which address the travel fee is charged on,
  /// when the session goes to more than one.
  String _farthest(SavedAddress client) {
    if (_stops.length < 2) return '';
    final f = client.farthestOf(
      ScheduledJob(id: '', start: _at(_start), stops: _stops),
    );
    return f == null ? '' : ' to ${placeOfStop(client, f.stop).label}';
  }

  Future<void> _save(SavedAddress client) async {
    setState(() => _saving = true);
    // Made from time pencilled in: the same ID, so its calendar event
    // becomes the session's.
    final id = widget.hold?.id ?? _uuid.v4();
    if (_pencil) {
      final hold = ScheduledJob(
        id: id,
        start: _at(_start),
        end: _at(_end),
        notes: _notes.text.trim(),
      );
      await saveHold(ref, clientId: client.id, hold: hold);
      if (mounted) Navigator.of(context).pop(id);
      return;
    }
    final job = ScheduledJob(
      id: id,
      start: _at(_start),
      end: _at(_end),
      notes: _notes.text.trim(),
      undated: _undated,
      stops: _stops,
      team: _team,
      droveSeparately: _team.length > 1 && _apart,
    );
    final payer = _payerId ?? client.defaultPayer.id;
    final usualWay = client.payer(payer).payment;
    await saveBooking(
      ref,
      clientId: client.id,
      job: job,
      choices: true,
      payerId: payer == client.defaultPayer.id ? null : payer,
      payWith: _payWith == usualWay ? null : _payWith,
      surcharge: _surcharge ? null : false,
      travelAmount: _travelSet,
      extras: _extras,
    );
    if (mounted) Navigator.of(context).pop(job.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final client = _client;
    final clients = [
      for (final c in ref.watch(addressesProvider))
        if (c.status != ClientStatus.archived) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final biz = ref.watch(settingsProvider.select((s) => s.business));
    final team = ref.watch(teamProvider);
    final payer = client?.payer(_payerId);
    final drive = switch (client?.travel) {
      final t? when t.from == biz.travelFrom => t,
      _ => null,
    };
    final price = client == null || !_valid || _pencil
        ? null
        : priceOf(
            client,
            ClientJobEntry(
              state: ClientJobState.upcoming,
              start: _at(_start),
              scheduled: ScheduledJob(
                id: '',
                start: _at(_start),
                end: _at(_end),
                undated: _undated,
                stops: _stops,
                team: _team,
              ),
              edit: SessionEdit(
                surcharge: _surcharge ? null : false,
                travelAmount: _travelSet,
                extras: _extras,
              ),
            ),
            biz,
          );

    return AlertDialog(
      title: Text(
        [
          _pencil
              ? (widget.hold != null ? 'Pencilled in' : 'Pencil in')
              : (widget.hold != null ? 'Make it a session' : 'Add session'),
          if (widget.clientId != null && client != null) client.name,
        ].join(' · '),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.clientId == null) ...[
                DropdownMenu<String>(
                  key: const Key('addSessionClient'),
                  initialSelection: _clientId,
                  expandedInsets: EdgeInsets.zero,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  label: const Text('Client'),
                  leadingIcon: const Icon(Icons.person_outline),
                  menuHeight: 320,
                  dropdownMenuEntries: [
                    for (final c in clients)
                      DropdownMenuEntry(value: c.id, label: c.name),
                  ],
                  onSelected: (id) => setState(() {
                    _clientId = id;
                    _payerId = null;
                    _payWith = null;
                    _stops = const [];
                  }),
                ),
                const SizedBox(height: 8),
              ],
              SwitchListTile(
                key: const Key('addSessionHold'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                secondary: const Icon(Icons.edit_calendar_outlined),
                value: _pencil,
                onChanged: (v) => setState(() {
                  _pencil = v;
                  if (v) _undated = false;
                }),
                title: const Text('Pencil in only'),
                subtitle: const Text(
                  'Just their name and time on the calendar, until they say '
                  'yes. Make it a session from the calendar later.',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                enabled: !_undated,
                leading: const Icon(Icons.calendar_today_outlined),
                title: Text(
                  _undated
                      ? 'No date yet'
                      : '${_days[_day.weekday - 1]} ${formatShortDate(_day)}',
                ),
                subtitle: const Text('Day'),
                onTap: _pickDay,
              ),
              if (!_pencil)
                CheckboxListTile(
                  key: const Key('addSessionUndated'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _undated,
                  onChanged: (v) => setState(() => _undated = v ?? false),
                  title: const Text('No date yet'),
                  subtitle: const Text(
                    'Listed as Not scheduled, off the calendar, until you '
                    'pick a day.',
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.schedule),
                      title: Text(formatClock(_at(_start))),
                      subtitle: const Text('Start time'),
                      onTap: _pickStart,
                    ),
                  ),
                  Expanded(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text(formatClock(_at(_end))),
                      subtitle: const Text('End time'),
                      onTap: _pickEnd,
                    ),
                  ),
                ],
              ),
              if (!_valid)
                Text(
                  'The end time must be after the start time.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (team.isNotEmpty && !_pencil) ...[
                const SizedBox(height: 8),
                Text('Team', style: theme.textTheme.labelLarge),
                TeamPicker(
                  team: team,
                  picked: _team,
                  droveSeparately: _apart,
                  onChanged: (p, a) => setState(() {
                    _team = p;
                    _apart = a;
                  }),
                ),
              ],
              if (client != null && !_pencil) ...[
                if (client.locations.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(client.address, style: muted),
                ] else ...[
                  const SizedBox(height: 8),
                  Text('Addresses', style: theme.textTheme.labelLarge),
                  StopsPicker(
                    client: client,
                    stops: _stops,
                    onChanged: (s) => setState(() => _stops = s),
                  ),
                ],
                Text(
                  '${formatDollars(client.hourlyRate)}/hour'
                  '${drive == null ? '' : ' · ${drive.minutes} min drive'}',
                  style: muted,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const Key('addSessionPayer'),
                  initialValue: payer!.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Paying',
                    prefixIcon: Icon(Icons.payments_outlined),
                  ),
                  items: [
                    for (final p in client.everyone)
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
                  onChanged: (id) => setState(() {
                    _payerId = id;
                    // A new payer: their own way to pay.
                    _payWith = null;
                  }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<PreferredPayment>(
                  key: ValueKey('addSessionPayWith:${payer.id}'),
                  initialValue: _payWith ?? payer.payment,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Payment method',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  hint: const Text('Pick how it\'s paid'),
                  items: [
                    for (final m in PreferredPayment.values)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          m == payer.payment
                              ? '${m.label} (how they like to pay)'
                              : m.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (m) => setState(() => _payWith = m),
                ),
                if (payer.payment == null && _payWith == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'How they like to pay isn\'t set. Pick it here, or '
                      'add it on the client\'s page.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
              if (price != null) ...[
                const SizedBox(height: 12),
                Text(
                  '${formatHours(price.time)} at '
                  '${formatDollars(client!.hourlyRate)}/hour'
                  '${price.people > 1 ? ' × ${peopleText(price.people)}' : ''}'
                  ' = ${money(price.base)}',
                ),
                if (price.hasSurcharge)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _surcharge,
                    onChanged: (v) => setState(() => _surcharge = v),
                    title: Text(
                      'Night & weekend surcharge: '
                      '${money(price.surchargeAmount)}',
                    ),
                    subtitle: Text(
                      '${formatHours(Duration(minutes: price.nightMinutes))} '
                      'at ${formatDollars(biz.surchargePerHour)}/hour'
                      '${price.people > 1 ? ' × ${price.people}' : ''}',
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('addSessionTravel'),
                  controller: _travel,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Travel fee',
                    prefixText: '\$ ',
                    hintText: amountText(price.travelWorkedOut),
                    helperText: travelHelp(price, _farthest(client)),
                    helperMaxLines: 3,
                    errorText: _travelBad ? 'Enter an amount, like 25' : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                Text('Extra expenses', style: theme.textTheme.labelLarge),
                Text(
                  'Things bought for the session, billed with it.',
                  style: theme.textTheme.bodySmall,
                ),
                SessionExtrasList(
                  extras: _extras,
                  onChanged: (x) => setState(() => _extras = x),
                ),
                const SizedBox(height: 8),
                Text(
                  'Total ${money(price.total)}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _notes,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'e.g. Garage clean-out, bring bins',
                ),
                maxLines: 2,
                minLines: 1,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: client != null && _valid && !_travelBad && !_saving
              ? () => _save(client)
              : null,
          child: Text(
            _pencil
                ? (widget.hold != null ? 'Save' : 'Pencil in')
                : (widget.hold != null ? 'Make it a session' : 'Add session'),
          ),
        ),
      ],
    );
  }
}

/// Under a session's travel fee: what was worked out from the drive (and
/// how), and that a typed amount takes its place. [where] says which
/// address it's charged on, e.g. " to Storage unit".
String travelHelp(SessionPrice price, [String where = '']) {
  final people = price.people > 1 ? ' × ${price.people}' : '';
  final worked = price.extraMinutes > 0
      ? 'Worked out: ${money(price.travelWorkedOut)} for '
            '${price.extraMinutes} min of driving$people$where.'
      : 'Nothing worked out for this address.';
  return '$worked Type an amount to change it (0 for none), or leave it '
      'blank.';
}
