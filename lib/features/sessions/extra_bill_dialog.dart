import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/saved_address.dart';
import '../../services/jobs.dart' show formatHours;
import '../../services/pricing.dart';
import '../../state/providers.dart';
import '../../widgets/ledger_table.dart' show money;
import '../../widgets/page_body.dart';
import '../../widgets/payment_fields.dart' show parseAmount;
import '../clients/client_status.dart';

const _uuid = Uuid();

/// "2.5" or "2:30" as a length of time; null if it isn't one.
Duration? parseHours(String s) {
  final t = s.trim();
  final colon = RegExp(r'^(\d+):(\d{1,2})$').firstMatch(t);
  if (colon != null) {
    return Duration(hours: int.parse(colon[1]!), minutes: int.parse(colon[2]!));
  }
  final h = double.tryParse(t);
  if (h == null || h <= 0 || h > 100) return null;
  return Duration(minutes: (h * 60).round());
}

/// Adds a bill for extra work (looking into something for a client, say):
/// the client ([clientId], or picked here), the day, what it was for, and
/// the time spent (at their rate) or a set amount. Returns the new bill's
/// ID, or null if nothing was added.
Future<String?> showExtraBillDialog(BuildContext context, {String? clientId}) =>
    showDialog<String>(
      context: context,
      builder: (_) => ExtraBillDialog(clientId: clientId),
    );

class ExtraBillDialog extends ConsumerStatefulWidget {
  const ExtraBillDialog({super.key, this.clientId});

  final String? clientId;

  @override
  ConsumerState<ExtraBillDialog> createState() => _ExtraBillState();
}

class _ExtraBillState extends ConsumerState<ExtraBillDialog> {
  late String? _clientId = widget.clientId;
  late DateTime _day = () {
    final n = ref.read(clockProvider)();
    return DateTime(n.year, n.month, n.day);
  }();
  bool _byTime = true;
  final _what = TextEditingController();
  final _value = TextEditingController();

  @override
  void dispose() {
    _what.dispose();
    _value.dispose();
    super.dispose();
  }

  SavedAddress? get _client => _clientId == null
      ? null
      : ref
            .watch(addressesProvider)
            .where((c) => c.id == _clientId)
            .firstOrNull;

  /// The time spent (by time), and what it bills.
  ({Duration? time, double? amount}) _bill(SavedAddress? c) {
    if (_byTime) {
      final t = parseHours(_value.text);
      return (
        time: t,
        amount: t == null || c == null
            ? null
            : cents(t.inMinutes / 60 * c.hourlyRate),
      );
    }
    final a = parseAmount(_value.text);
    return (time: null, amount: a == null || a <= 0 ? null : a);
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(_day.year + 5),
    );
    if (picked != null) setState(() => _day = picked);
  }

  Future<void> _save(SavedAddress c, double amount, Duration? time) async {
    final charge = ClientCharge(
      id: _uuid.v4(),
      date: _day,
      description: _what.text.trim(),
      amount: amount,
      minutes: time?.inMinutes,
    );
    await ref
        .read(addressesProvider.notifier)
        .replace(c.copyWith(charges: [...c.charges, charge]));
    if (mounted) Navigator.of(context).pop(charge.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final client = _client;
    final clients = [
      for (final c in ref.watch(addressesProvider))
        if (c.status != ClientStatus.archived) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final bill = _bill(client);
    final ready =
        client != null && _what.text.trim().isNotEmpty && bill.amount != null;

    return AlertDialog(
      title: Text(
        widget.clientId != null && client != null
            ? 'Bill for extras · ${client.name}'
            : 'Bill for extras',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.clientId == null) ...[
                DropdownMenu<String>(
                  key: const Key('extraBillClient'),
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
                  onSelected: (id) => setState(() => _clientId = id),
                ),
                const SizedBox(height: 8),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today_outlined),
                title: Text(formatShortDate(_day)),
                subtitle: const Text('Day of the work'),
                onTap: _pickDay,
              ),
              TextField(
                controller: _what,
                autofocus: widget.clientId != null,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What it was for',
                  hintText: 'e.g. Researched storage units',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: SegmentLabel('By time')),
                  ButtonSegment(
                    value: false,
                    label: SegmentLabel('Set amount'),
                  ),
                ],
                selected: {_byTime},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() {
                  _byTime = v.first;
                  _value.clear();
                }),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('extraBillValue'),
                controller: _value,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _byTime ? 'Time spent, in hours' : 'Amount',
                  hintText: _byTime ? 'e.g. 1.5 or 1:30' : 'e.g. 50',
                  prefixText: _byTime ? null : '\$ ',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (bill.amount != null) ...[
                const SizedBox(height: 12),
                Text(
                  bill.time != null && client != null
                      ? '${formatHours(bill.time!)} at '
                            '${formatDollars(client.hourlyRate)}/hour = '
                            '${money(bill.amount!)}'
                      : money(bill.amount!),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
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
        FilledButton(
          onPressed: ready
              ? () => _save(client, bill.amount!, bill.time)
              : null,
          child: const Text('Add bill'),
        ),
      ],
    );
  }
}
