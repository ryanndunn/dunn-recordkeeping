import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/saved_address.dart';
import '../../services/client_list.dart';
import '../../services/client_jobs.dart'
    show ClientJobState, SessionProgress, SessionRow;
import '../../services/jobs.dart' show formatClock;
import '../../state/money_provider.dart'
    show allSessionsProvider, toBillProvider, unpaidBillsProvider;
import '../../state/providers.dart';
import '../../widgets/client_dialog.dart';
import '../../widgets/page_body.dart';
import '../../widgets/ledger_table.dart' show striped;
import '../payments/session_details_page.dart' show openSessionDetails;
import '../policy_forms/policy_forms_page.dart';
import 'client_page.dart';
import 'client_status.dart';
import '../sessions/session_badges.dart';
import '../../widgets/refresh_all_button.dart';

/// The client list, and the app's first screen. Tap a client to open their
/// page. Each client's address is where appointments happen: logging a trip
/// there is one tap, and arriving there logs it on its own.
class ClientsScreen extends ConsumerStatefulWidget {
  const ClientsScreen({super.key});

  @override
  ConsumerState<ClientsScreen> createState() => _ClientsScreenState();
}

class _ClientsScreenState extends ConsumerState<ClientsScreen> {
  /// The status shown, or null for everyone not archived.
  ClientStatus? _show;
  final _search = TextEditingController();
  late ClientSort _sort =
      ClientSort.values
          .where((s) => s.name == ref.read(localStoreProvider).clientSort)
          .firstOrNull ??
      ClientSort.nameAZ;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setSort(ClientSort sort) {
    setState(() => _sort = sort);
    ref.read(localStoreProvider).setClientSort(sort.name);
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final input = await showClientDialog(context, title: 'New client');
    if (input == null) return;
    await addClient(ref.read(addressesProvider.notifier), input);
  }

  void _openClient(BuildContext context, SavedAddress client) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ClientPage(clientId: client.id),
        ),
      );

  Future<bool> _confirmDelete(BuildContext context, SavedAddress c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${c.name}"?'),
        content: const Text('Trips already logged to this client are kept.'),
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
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(addressesProvider);
    final unpaid = ref.watch(unpaidBillsProvider);
    final toBill = ref.watch(toBillProvider);
    final now = ref.read(clockProvider)();
    final query = _search.text;
    // Counts follow the search, so each chip says how many match.
    final found = [
      for (final c in all)
        if (clientMatches(c, query)) c,
    ];
    int count(ClientStatus s) => found.where((c) => c.status == s).length;
    final current = found.length - count(ClientStatus.archived);
    final clients = sortClients(
      [
        for (final c in found)
          if (_show == null
              ? c.status != ClientStatus.archived
              : c.status == _show)
            c,
      ],
      _sort,
      now,
    );
    // Sessions still ahead (or on now), soonest first: at the top of
    // All clients, following the search.
    final shown = {for (final c in found) c.id};
    final upcoming = _show != null
        ? const <SessionRow>[]
        : upcomingSessions(ref.watch(allSessionsProvider), now, shown);
    final lead = upcoming.isEmpty ? 0 : 1;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Clients'),
        actions: [
          PopupMenuButton<ClientSort>(
            tooltip: 'Sort',
            icon: const Icon(Icons.sort),
            onSelected: _setSort,
            itemBuilder: (_) => [
              for (final s in ClientSort.values)
                CheckedPopupMenuItem(
                  value: s,
                  checked: s == _sort,
                  child: Text(s.label),
                ),
            ],
          ),
          const RefreshAllButton(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context, ref),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add client'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PolicyFormsBanner(),
          Expanded(
            child: all.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Add your clients and where you meet them. Trips to a '
                      'client\'s address are logged with the driving miles.',
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final small = Theme.of(context).textTheme.bodyMedium;
                      final stacked =
                          width < 480 &&
                          MediaQuery.textScalerOf(context).scale(10) > 11.5;
                      const pill = OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(28)),
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: readablePadding(
                              width,
                              const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            ),
                            // With large text on a phone, the filter and
                            // the search box each get a line.
                            child: Flex(
                              direction: stacked
                                  ? Axis.vertical
                                  : Axis.horizontal,
                              crossAxisAlignment: stacked
                                  ? CrossAxisAlignment.stretch
                                  : CrossAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: stacked
                                      ? null
                                      : width < 480
                                      ? 150
                                      : 210,
                                  child: DropdownButtonFormField<int>(
                                    initialValue: _show?.index ?? -1,
                                    isExpanded: true,
                                    style: small,
                                    decoration: const InputDecoration(
                                      border: pill,
                                      isDense: true,
                                      contentPadding: EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        8,
                                        12,
                                      ),
                                    ),
                                    // Closed, it shows the short name and count.
                                    selectedItemBuilder: (_) => [
                                      Text(
                                        'All clients ($current)',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      for (final s in ClientStatus.values)
                                        Text(
                                          '${s.shortLabel} (${count(s)})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                    items: [
                                      DropdownMenuItem(
                                        value: -1,
                                        child: Text('All clients ($current)'),
                                      ),
                                      for (final s in ClientStatus.values)
                                        DropdownMenuItem(
                                          value: s.index,
                                          child: Row(
                                            children: [
                                              Icon(statusIcon(s), size: 18),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  '${s.label} (${count(s)})',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                    onChanged: (i) => setState(
                                      () => _show = i == null || i < 0
                                          ? null
                                          : ClientStatus.values[i],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8, height: 8),
                                _expandedUnless(
                                  stacked,
                                  TextField(
                                    controller: _search,
                                    style: small,
                                    textInputAction: TextInputAction.search,
                                    decoration: InputDecoration(
                                      hintText: 'Search clients',
                                      hintStyle: small,
                                      prefixIcon: const Icon(
                                        Icons.search,
                                        size: 20,
                                      ),
                                      suffixIcon: query.isEmpty
                                          ? null
                                          : IconButton(
                                              tooltip: 'Clear search',
                                              icon: const Icon(
                                                Icons.close,
                                                size: 20,
                                              ),
                                              onPressed: () => setState(
                                                () => _search.clear(),
                                              ),
                                            ),
                                      border: pill,
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: clients.isEmpty && upcoming.isEmpty
                                ? Padding(
                                    padding: readablePadding(
                                      width,
                                      const EdgeInsets.all(24),
                                    ),
                                    child: Text(
                                      query.trim().isNotEmpty
                                          ? 'No clients match "${query.trim()}"'
                                                '${_show == null ? '' : ' in "${_show!.label}"'}.'
                                          : _show == null
                                          ? 'Everyone is archived.'
                                          : 'No clients are "${_show!.label}".',
                                    ),
                                  )
                                : ListView.separated(
                                    padding: readablePadding(
                                      width,
                                      const EdgeInsets.only(bottom: 88),
                                    ),
                                    itemCount: lead + clients.length,
                                    separatorBuilder: (_, _) =>
                                        const Divider(height: 1),
                                    itemBuilder: (context, at) {
                                      if (at < lead) {
                                        return UpcomingSessionsList(
                                          rows: upcoming,
                                          now: now,
                                          clientsHeading: clients.isNotEmpty,
                                          onOpenClient: (c) =>
                                              _openClient(context, c),
                                        );
                                      }
                                      final i = at - lead;
                                      final c = clients[i];
                                      return Dismissible(
                                        key: ValueKey(c.id),
                                        direction: DismissDirection.endToStart,
                                        background: Container(
                                          alignment: Alignment.centerRight,
                                          padding: const EdgeInsets.only(
                                            right: 16,
                                          ),
                                          color: Theme.of(context)
                                              .colorScheme
                                              .errorContainer,
                                          child: const Icon(
                                            Icons.delete_outline,
                                          ),
                                        ),
                                        confirmDismiss: (_) =>
                                            _confirmDelete(context, c),
                                        onDismissed: (_) => ref
                                            .read(addressesProvider.notifier)
                                            .remove(c.id),
                                        child: striped(
                                          context,
                                          i,
                                          _ClientTile(
                                            client: c,
                                            unpaid: unpaid[c.id],
                                            toBill: toBill[c.id],
                                            now: now,
                                            onTap: () =>
                                                _openClient(context, c),
                                            // Asks who, if several can be.
                                            onCall:
                                                reachable(
                                                  c,
                                                  ReachBy.call,
                                                ).isEmpty
                                                ? null
                                                : () => reachClient(
                                                    context,
                                                    c,
                                                    ReachBy.call,
                                                  ),
                                            onEmail:
                                                reachable(
                                                  c,
                                                  ReachBy.email,
                                                ).isEmpty
                                                ? null
                                                : () => reachClient(
                                                    context,
                                                    c,
                                                    ReachBy.email,
                                                  ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// [rows]' sessions still ahead or on now (booked for a day), of the
/// clients in [clientIds], soonest first.
List<SessionRow> upcomingSessions(
  List<SessionRow> rows,
  DateTime now,
  Set<String> clientIds,
) =>
    [
      for (final r in rows)
        if (r.session.state == ClientJobState.upcoming &&
            clientIds.contains(r.client.id) &&
            r.session.scheduled != null &&
            !r.session.scheduled!.undated &&
            (r.session.scheduled!.end ?? r.session.scheduled!.start).isAfter(
              now,
            ))
          r,
    ]..sort(
      (a, b) =>
          a.session.scheduled!.start.compareTo(b.session.scheduled!.start),
    );

/// [rows] grouped by client, in order of each client's soonest session
/// (each client's sessions soonest first, as [rows] are).
List<List<SessionRow>> upcomingByClient(List<SessionRow> rows) {
  final groups = <String, List<SessionRow>>{};
  for (final r in rows) {
    (groups[r.client.id] ??= []).add(r);
  }
  return groups.values.toList();
}

/// The upcoming sessions at the top of All clients, grouped by client:
/// the client's name (tap to open them), then each session's when, where
/// and whether it's billed (tap for its details). The first few clients
/// show, the rest on asking.
class UpcomingSessionsList extends StatefulWidget {
  const UpcomingSessionsList({
    super.key,
    required this.rows,
    required this.now,
    this.clientsHeading = true,
    this.onOpenClient,
  });

  final List<SessionRow> rows;
  final DateTime now;

  /// Puts a "Clients" heading under it, for the list that follows.
  final bool clientsHeading;

  /// Opens a client, from their name over their sessions.
  final void Function(SavedAddress client)? onOpenClient;

  /// How many clients show before "Show all".
  static const few = 5;

  @override
  State<UpcomingSessionsList> createState() => _UpcomingSessionsListState();
}

class _UpcomingSessionsListState extends State<UpcomingSessionsList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = widget.rows;
    final groups = upcomingByClient(rows);
    final shown = _all
        ? groups
        : groups.take(UpcomingSessionsList.few).toList();
    var stripe = 0;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    return Column(
      key: const Key('upcomingSessions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('Upcoming sessions (${rows.length})'),
        for (final group in shown) ...[
          _UpcomingClient(
            client: group.first.client,
            count: group.length,
            onTap: widget.onOpenClient == null
                ? null
                : () => widget.onOpenClient!(group.first.client),
          ),
          for (final r in group)
            striped(context, stripe++, _UpcomingTile(row: r, now: widget.now)),
        ],
        if (groups.length > UpcomingSessionsList.few)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(
                  _all ? 'Show fewer' : 'Show all ${groups.length} clients',
                ),
              ),
            ),
          ),
        if (widget.clientsHeading) heading('Clients'),
      ],
    );
  }
}

/// A client's name over their upcoming sessions, with how many.
class _UpcomingClient extends StatelessWidget {
  const _UpcomingClient({
    required this.client,
    required this.count,
    this.onTap,
  });

  final SavedAddress client;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      key: Key('upcomingClient:${client.id}'),
      dense: true,
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      leading: CircleAvatar(
        radius: 14,
        backgroundColor: theme.colorScheme.primaryContainer,
        child: Text(
          clientInitials(client.name),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
      ),
      title: Text(
        client.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall,
      ),
      trailing: Text(
        count == 1 ? '1 session' : '$count sessions',
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: onTap,
    );
  }
}

class _UpcomingTile extends StatelessWidget {
  const _UpcomingTile({required this.row, required this.now});

  final SessionRow row;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = row.session.scheduled!;
    final on = !b.start.isAfter(now);
    final when = on
        ? 'Now · until ${formatClock(b.end!)}'
        : [
            bookingWhen(b, now),
            if (b.end != null) formatClock(b.end!),
          ].join('–');
    final where = sessionPlaces(
      row.client,
      row.session,
    ).map((p) => p.label).join(' → ');
    final status = row.billing.status;
    final scheme = theme.colorScheme;
    final (bg, fg) = switch (status) {
      BillingStatus.paid => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      BillingStatus.billed => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      BillingStatus.needToBill => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return ListTile(
      key: Key('upcoming:${b.id}'),
      leading: Icon(on ? Icons.play_circle_outline : Icons.event),
      title: Text(when, maxLines: 2, overflow: TextOverflow.ellipsis),
      // The client's name is in the heading over it.
      subtitle: where.isEmpty
          ? null
          : Text(where, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          status == BillingStatus.paid ? 'Paid' : status.label,
          style: theme.textTheme.labelMedium?.copyWith(color: fg),
        ),
      ),
      onTap: () => openSessionDetails(context, row),
    );
  }
}

/// [child], filling the rest of a row unless [stacked] (in a column).
Widget _expandedUnless(bool stacked, Widget child) =>
    stacked ? child : Expanded(child: child);

class _ClientTile extends StatelessWidget {
  const _ClientTile({
    required this.client,
    required this.onTap,
    required this.onCall,
    required this.onEmail,
    required this.now,
    this.unpaid,
    this.toBill,
  });

  final SavedAddress client;

  /// For the next session's label.
  final DateTime now;

  /// Bills sent and not paid yet, if any.
  final ({int count, double total})? unpaid;

  /// Finished sessions not billed yet, if any.
  final ({int count, double total})? toBill;
  final VoidCallback onTap;
  final VoidCallback? onCall;
  final VoidCallback? onEmail;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = client;
    // The main contact, when it's someone other than the client (a
    // business's owner), then how to reach them.
    final contact = [
      if (c.primaryName != c.name) c.primaryName,
      c.phone,
      c.email,
    ].where((s) => s.isNotEmpty).join(' · ');
    final next = nextBooking(c, now);
    final undated = c.scheduled.where((s) => s.undated).length;
    final actions = [
      if (onCall != null)
        IconButton(
          tooltip: 'Call ${c.name}',
          icon: const Icon(Icons.phone_outlined),
          onPressed: onCall,
        ),
      if (onEmail != null)
        IconButton(
          tooltip: 'Email ${c.name}',
          icon: const Icon(Icons.email_outlined),
          onPressed: onEmail,
        ),
    ];
    // On a phone the buttons go under the text, which keeps the width.
    final narrow = isNarrow(context);
    return ListTile(
      onTap: onTap,
      leading: c.isVerified
          ? CircleAvatar(child: Text(clientInitials(c.name)))
          : CircleAvatar(
              backgroundColor: scheme.errorContainer,
              child: Icon(Icons.warning_amber, color: scheme.error),
            ),
      title: Text(c.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!c.isActive ||
              unpaid != null ||
              toBill != null ||
              next != null ||
              undated > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (!c.isActive) ClientStatusBadge(client: c),
                  // Their next session, or one waiting for a day.
                  if (next != null)
                    StatusPill(
                      label: next.start.isAfter(now)
                          ? 'Next session · ${bookingWhen(next, now)}'
                          : 'Session now · until ${formatClock(next.end!)}',
                      icon: Icons.event_available_outlined,
                      colors: progressColors(
                        next.start.isAfter(now)
                            ? SessionProgress.scheduled
                            : SessionProgress.inProgress,
                        scheme,
                      ),
                    ),
                  if (undated > 0)
                    StatusPill(
                      label: undated == 1
                          ? 'Session not scheduled'
                          : '$undated sessions not scheduled',
                      icon: progressIcon(SessionProgress.notScheduled),
                      colors: progressColors(
                        SessionProgress.notScheduled,
                        scheme,
                      ),
                    ),
                  if (toBill case final t?)
                    _BillBadge(
                      t,
                      one: 'To bill',
                      many: 'sessions to bill',
                      icon: Icons.request_quote_outlined,
                      colors: billingColors(
                        BillingStatus.needToBill,
                        Theme.of(context).colorScheme,
                      ),
                    ),
                  if (unpaid case final u?)
                    _BillBadge(
                      u,
                      one: 'Unpaid bill',
                      many: 'unpaid bills',
                      icon: Icons.receipt_long_outlined,
                      // Amber, so it stands out from the statuses.
                      colors: Theme.of(context).brightness == Brightness.dark
                          ? (
                              bg: const Color(0xFF5C4300),
                              fg: const Color(0xFFFFE08A),
                            )
                          : (
                              bg: const Color(0xFFFFE08A),
                              fg: const Color(0xFF5C4300),
                            ),
                    ),
                ],
              ),
            ),
          Text(
            [
              c.address,
              if (c.locations.isNotEmpty)
                c.locations.length == 1
                    ? '+ 1 more address'
                    : '+ ${c.locations.length} more addresses',
              if (contact.isNotEmpty) contact,
              if (!c.isVerified)
                'Address not verified. Tap to pick it from '
                    'Google Maps.',
            ].join('\n'),
          ),
          if (narrow && actions.isNotEmpty) TileActions(children: actions),
        ],
      ),
      isThreeLine: true,
      trailing: narrow || actions.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
  }
}

/// "Unpaid bill · $262.50", "2 sessions to bill · $300".
class _BillBadge extends StatelessWidget {
  const _BillBadge(
    this.totals, {
    required this.one,
    required this.many,
    required this.icon,
    required this.colors,
  });

  final ({int count, double total}) totals;
  final String one;
  final String many;
  final IconData icon;
  final ({Color bg, Color fg}) colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = colors;
    final what = totals.count == 1 ? one : '${totals.count} $many';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: c.fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              totals.total > 0
                  ? '$what · ${formatDollars(totals.total)}'
                  : what,
              style: theme.textTheme.labelMedium?.copyWith(color: c.fg),
            ),
          ),
        ],
      ),
    );
  }
}
