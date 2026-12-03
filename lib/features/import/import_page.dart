// One-time import of the business's clients and history from the import
// spreadsheet. Remove this folder (and its Settings tile) once done.

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/billing.dart';
import '../../services/people_match.dart';
import '../../state/club_provider.dart';
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../../widgets/ledger_table.dart' show money;
import '../../widgets/page_body.dart';
import 'import_plan.dart';
import 'import_sheet.dart';

enum _Step { choose, working, review, saving, done }

class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  var _step = _Step.choose;
  String? _error;
  String _status = '';
  String? _fileName;
  ImportPlan? _plan;

  static const _uuid = Uuid();

  Future<void> _choose() async {
    final XFile? file;
    try {
      file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Excel spreadsheet',
            extensions: ['xlsx'],
            mimeTypes: [
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ],
            uniformTypeIdentifiers: ['org.openxmlformats.spreadsheetml.sheet'],
          ),
        ],
      );
    } catch (e) {
      setState(() => _error = 'Couldn\'t open the file picker: $e');
      return;
    }
    if (file == null) return;
    setState(() {
      _step = _Step.working;
      _error = null;
      _fileName = file!.name;
      _status = 'Reading the spreadsheet…';
    });
    try {
      final sheet = parseImport(readXlsx(await file.readAsBytes()));
      final places = ref.read(placesServiceProvider)!;
      final distance = ref.read(distanceServiceProvider);
      final plan = await planImport(
        sheet: sheet,
        existingClients: ref.read(addressesProvider),
        existingPayments: ref.read(manualPaymentsProvider),
        existingExpenses: ref.read(expensesProvider),
        existingTrips: ref.read(tripsProvider),
        existingMembers: ref.read(clubMembersProvider),
        home: ref.read(settingsProvider).home,
        lookUp: (address) async {
          final token = _uuid.v4();
          final found = await places.autocomplete(address, sessionToken: token);
          if (found.isEmpty) return null;
          return places.details(found.first.placeId, sessionToken: token);
        },
        measure: distance.drivingMiles,
        now: ref.read(clockProvider)(),
        newId: _uuid.v4,
        progress: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _step = _Step.review;
      });
    } on ImportFileException catch (e) {
      setState(() {
        _step = _Step.choose;
        _error = e.message;
      });
    } catch (e) {
      setState(() {
        _step = _Step.choose;
        _error = 'Something went wrong reading it: $e';
      });
    }
  }

  Future<void> _import() async {
    final plan = _plan!;
    setState(() => _step = _Step.saving);
    try {
      await ref.read(addressesProvider.notifier).addAll(plan.clients);
      await ref.read(manualPaymentRecordsProvider.notifier).putAll({
        for (final p in plan.payments) p.id: p.toJson(),
      });
      await ref.read(expenseRecordsProvider.notifier).putAll({
        for (final e in plan.expenses) e.id: e.toJson(),
      });
      await ref.read(tripsProvider.notifier).addAll(plan.trips);
      await ref.read(memberRecordsProvider.notifier).putAll({
        for (final m in plan.members) m.id: m.toJson(),
      });
      // Share with the other device and upload to the spreadsheet now.
      ref.read(syncProvider.notifier).syncNow().ignore();
      if (mounted) setState(() => _step = _Step.done);
    } catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.review;
          _error = 'Couldn\'t save everything: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasKey = ref.watch(placesServiceProvider) != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Import clients and history')),
      body: PageListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_error != null)
            Card(
              color: theme.colorScheme.errorContainer,
              child: ListTile(
                leading: Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.onErrorContainer,
                ),
                title: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ),
          ...switch (_step) {
            _Step.choose => _chooseView(theme, hasKey),
            _Step.working || _Step.saving => [
              const SizedBox(height: 24),
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(_step == _Step.saving ? 'Saving…' : _status),
            ],
            _Step.review => _reviewView(theme),
            _Step.done => _doneView(theme),
          },
        ],
      ),
    );
  }

  List<Widget> _chooseView(ThemeData theme, bool hasKey) => [
    const Text(
      'Adds your clients, past sessions, income, expenses and drives from '
      'the import spreadsheet (Import template.xlsx). You\'ll see what it '
      'found before anything is saved.',
    ),
    const SizedBox(height: 12),
    Text(
      'Filled it in with Google Sheets? Download it first: File → '
      'Download → Microsoft Excel (.xlsx).',
      style: theme.textTheme.bodySmall,
    ),
    const SizedBox(height: 16),
    if (!hasKey)
      Text(
        'Add the Google Maps API key in Settings first. It\'s needed to '
        'find addresses and work out miles.',
        style: TextStyle(color: theme.colorScheme.error),
      )
    else
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _choose,
          icon: const Icon(Icons.upload_file),
          label: const Text('Choose the spreadsheet'),
        ),
      ),
  ];

  List<Widget> _reviewView(ThemeData theme) {
    final plan = _plan!;
    var paid = 0, billed = 0, toBill = 0, ahead = 0;
    var paidTotal = 0.0;
    final now = ref.read(clockProvider)();
    final today = DateTime(now.year, now.month, now.day);
    for (final c in plan.clients) {
      for (final s in c.scheduled) {
        final b = c.billing[s.id];
        if (b?.status == BillingStatus.paid) {
          paid++;
          paidTotal += b!.amount ?? 0;
        } else if (!s.start.isBefore(today)) {
          ahead++;
        } else if (b?.status == BillingStatus.billed) {
          billed++;
        } else {
          toBill++;
        }
      }
    }
    final extraAddresses = plan.clients.fold(
      0,
      (n, c) => n + c.locations.length,
    );
    final contacts = plan.clients.fold(0, (n, c) => n + c.contacts.length);
    final income = plan.payments.fold(0.0, (n, p) => n + p.amount);
    final spent = plan.expenses.fold(0.0, (n, e) => n + e.amount);
    final miles = plan.trips.fold(0.0, (n, t) => n + t.miles);
    // Members who are clients too (matched by email or name).
    final everyone = [...ref.read(addressesProvider), ...plan.clients];
    final memberClients = plan.members
        .where(
          (m) =>
              matchPerson(email: m.email, name: m.name, clients: everyone) !=
              null,
        )
        .length;
    final mailing = plan.members.where((m) => m.mailingList).length;

    Widget count(IconData icon, String title, String? detail) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: detail == null ? null : Text(detail),
    );
    String plural(int n, String one, [String? many]) =>
        '$n ${n == 1 ? one : (many ?? '${one}s')}';

    return [
      Text('From $_fileName', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      if (plan.isEmpty)
        const Text('Nothing new to add.')
      else ...[
        count(
          Icons.people_outline,
          plural(plan.clients.length, 'client'),
          [
            if (extraAddresses > 0)
              plural(extraAddresses, 'other address', 'other addresses'),
            if (contacts > 0) plural(contacts, 'other contact'),
          ].join(' · ').ifEmpty(null),
        ),
        count(
          Icons.event_note_outlined,
          plural(plan.sessions, 'session'),
          [
            if (paid > 0) '$paid paid (${money(paidTotal)})',
            if (billed > 0) '$billed billed, not paid',
            if (toBill > 0) '$toBill to bill',
            if (ahead > 0) '$ahead booked ahead',
          ].join(' · ').ifEmpty(null),
        ),
        if (plan.payments.isNotEmpty)
          count(
            Icons.payments_outlined,
            plural(plan.payments.length, 'other payment'),
            money(income),
          ),
        if (plan.expenses.isNotEmpty)
          count(
            Icons.receipt_outlined,
            plural(plan.expenses.length, 'expense'),
            money(spent),
          ),
        if (plan.trips.isNotEmpty)
          count(
            Icons.directions_car_outlined,
            plural(plan.trips.length, 'drive'),
            '${miles.toStringAsFixed(1)} mi',
          ),
        if (plan.members.isNotEmpty)
          count(
            Icons.groups_outlined,
            plural(plan.members.length, 'club member'),
            [
              '$mailing on the mailing list',
              if (memberClients > 0)
                plural(memberClients, 'is a client', 'are clients'),
            ].join(' · '),
          ),
      ],
      if (plan.problems.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text(
          'Worth a look (${plan.problems.length})',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        for (final p in plan.problems)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(p)),
              ],
            ),
          ),
      ],
      if (plan.clients.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('Clients', style: theme.textTheme.titleMedium),
        for (final c in plan.clients)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: plan.notOnMap.contains(c.name)
                ? Icon(
                    Icons.wrong_location_outlined,
                    color: theme.colorScheme.error,
                  )
                : c.address.isEmpty
                ? const Icon(Icons.location_off_outlined)
                : Icon(Icons.place_outlined, color: theme.colorScheme.primary),
            title: Text(c.name),
            subtitle: Text(
              [
                plan.notOnMap.contains(c.name)
                    ? 'Not found on the map: ${c.address.isEmpty ? 'another address' : c.address}'
                    : c.address.isEmpty
                    ? 'No address'
                    : c.address,
                if (c.scheduled.isNotEmpty)
                  plural(c.scheduled.length, 'session'),
              ].join(' · '),
            ),
          ),
      ],
      if (plan.notOnMap.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Addresses not found on the map are saved as typed, but '
            'automatic trips won\'t notice you there. Fix them in the '
            'spreadsheet and choose it again, or edit the client after.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 24),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: plan.isEmpty ? null : _import,
            icon: const Icon(Icons.download_done),
            label: const Text('Import'),
          ),
          OutlinedButton(
            onPressed: () => setState(() {
              _step = _Step.choose;
              _plan = null;
              _error = null;
            }),
            child: const Text('Choose another file'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _doneView(ThemeData theme) {
    final plan = _plan!;
    return [
      Row(
        children: [
          Icon(Icons.check_circle, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Text('Imported', style: theme.textTheme.titleLarge),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        'Added ${plan.clients.length} clients and ${plan.sessions} sessions'
        '${plan.payments.isEmpty ? '' : ', ${plan.payments.length} other payments'}'
        '${plan.expenses.isEmpty ? '' : ', ${plan.expenses.length} expenses'}'
        '${plan.trips.isEmpty ? '' : ', ${plan.trips.length} drives'}'
        '${plan.members.isEmpty ? '' : ', ${plan.members.length} club members'}. '
        'They\'re syncing to your other device and the business records '
        'spreadsheet now.',
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      ),
    ];
  }
}

extension on String {
  String? ifEmpty(String? other) => isEmpty ? other : this;
}
