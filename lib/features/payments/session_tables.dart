import 'package:material_ui/material_ui.dart';

import '../../models/saved_address.dart';
import '../../models/team.dart';
import '../../services/client_jobs.dart';
import '../../widgets/ledger_table.dart';
import '../../widgets/page_body.dart';
import '../clients/client_page.dart' show billingColors;
import '../clients/client_status.dart';
import '../sessions/session_badges.dart';

/// Sessions in tables by billing: upcoming (if given), to bill, billed
/// but not paid, then paid, each with its count and total. Tapping one
/// opens its details. Used by Billing (every client) and a client's page
/// (no Client column). Bills for extra work list with them.
class SessionTables extends StatelessWidget {
  const SessionTables({
    super.key,
    this.upcoming = const [],
    required this.toBill,
    required this.billed,
    required this.paid,
    required this.paidTitle,
    required this.paidEmpty,
    required this.onTap,
    required this.onSendBill,
    required this.now,
    this.onOpenClient,
    this.hideEmpty = false,
    this.paidLimit,
    this.team = const [],
  });

  /// The team: with one set up, a Team column says who's going.
  final List<TeamMember> team;

  final List<SessionRow> upcoming;
  final List<SessionRow> toBill;
  final List<SessionRow> billed;
  final List<SessionRow> paid;

  /// "Paid in 2026", and what to say when there are none.
  final String paidTitle;
  final String paidEmpty;

  /// Opens the session's details.
  final void Function(SessionRow r) onTap;
  final void Function(SessionRow r) onSendBill;

  /// For flagging upcoming sessions that aren't ready yet.
  final DateTime now;

  /// Opens the client; null leaves out the Client column (one client's
  /// page).
  final void Function(SessionRow r)? onOpenClient;

  /// Leave out sections with nothing in them.
  final bool hideEmpty;

  /// Show this many paid sessions at first.
  final int? paidLimit;

  /// "3 · $750" (and how many have no amount yet).
  static String _sum(List<SessionRow> rows) {
    final total = rows.fold<double>(0, (s, r) => s + (r.amount ?? 0));
    final unknown = rows.where((r) => r.amount == null).length;
    return [
      '${rows.length} · ${money(total)}',
      if (unknown > 0) '$unknown without an amount',
    ].join(' · ');
  }

  /// How the session's payer likes to pay, if set.
  static String _payBy(SessionRow r) =>
      payerOf(r.client, r.session).payment?.label ?? 'No preference';

  /// "Alex & Sam", or blank with no team picked (or for extra work).
  String _team(SessionRow r) {
    final b = r.session.scheduled;
    if (b == null || r.session.isCharge) return '';
    return teamNames(b, team);
  }

  static String _taxReceipt(SessionRow r) =>
      switch (payerOf(r.client, r.session).taxReceipt) {
        true => 'Yes',
        false => 'No',
        null => 'Not marked',
      };

  Widget? _sendButton(SessionRow r) {
    if (r.status == BillingStatus.paid) return null;
    final upcoming = r.session.state == ClientJobState.upcoming;
    return TextButton.icon(
      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
      icon: const Icon(Icons.send_outlined, size: 18),
      label: Text(
        upcoming
            ? (r.status == BillingStatus.billed
                  ? 'Resend pre-pay'
                  : 'Send pre-pay link')
            : r.status == BillingStatus.billed
            ? 'Resend'
            : 'Send bill',
      ),
      onPressed: () => onSendBill(r),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byClient = onOpenClient;
    Widget section(
      String title,
      List<SessionRow> rows,
      String empty, {
      BillingStatus? status,
      int? limit,
      bool ahead = false,
    }) {
      if (hideEmpty && rows.isEmpty) return const SizedBox.shrink();
      final c = status == null
          ? (
              bg: theme.colorScheme.surfaceContainerHighest,
              fg: theme.colorScheme.onSurfaceVariant,
            )
          : billingColors(status, theme.colorScheme);
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.bg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(color: c.fg),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    _sum(rows),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LedgerTable(
              headers: [
                'Date',
                'Status',
                'Billing status',
                if (byClient != null) 'Client',
                'Address',
                'Rate',
                'Pays by',
                'Tax receipt',
                if (team.isNotEmpty) 'Team',
              ],
              // On a phone, rows are titled by client on Billing, by date
              // on one client's page.
              titleColumn: byClient != null ? 3 : 0,
              nameColumn: 3,
              amountColumn: false,
              limit: limit,
              empty: empty,
              rows: [
                for (final r in rows)
                  (
                    cells: [
                      // Blank (sorted last) when there's no date yet.
                      r.session.undated ? '' : formatShortDate(r.session.start),
                      r.session.isCharge
                          ? 'Extra work'
                          : r.session.progress.label,
                      r.status.label,
                      if (byClient != null) r.client.name,
                      placesLabel(sessionPlaces(r.client, r.session)),
                      '${formatDollars(r.client.hourlyRate)}/hr',
                      _payBy(r),
                      _taxReceipt(r),
                      if (team.isNotEmpty) _team(r),
                    ],
                    onTap: () => onTap(r),
                    // The client cell has its own links.
                    onName: null,
                    // Upcoming ones get a pre-pay link to send.
                    action: r.session.state == ClientJobState.inProgress
                        ? null
                        : _sendButton(r),
                    warn:
                        r.session.state == ClientJobState.upcoming &&
                        needsAttention(r, now),
                    widgets: {
                      if (r.session.undated)
                        0: Text(
                          'No date yet',
                          style: const TextStyle(fontStyle: FontStyle.italic),
                        ),
                      1: r.session.isCharge
                          ? Tooltip(
                              message: r.session.charge!.description,
                              child: StatusPill(
                                label: 'Extra work',
                                icon: Icons.add_card_outlined,
                                colors: progressColors(
                                  SessionProgress.completed,
                                  Theme.of(context).colorScheme,
                                ),
                              ),
                            )
                          : StatusPill.progress(context, r.session.progress),
                      2: StatusPill.billing(context, r.status),
                      if (byClient != null)
                        3: _ClientCell(
                          name: r.client.name,
                          onEditClient: () => byClient(r),
                          onEditSession: () => onTap(r),
                        ),
                      (byClient != null ? 4 : 3): _AddressLink(
                        r.client.name,
                        sessionPlaces(r.client, r.session),
                      ),
                    },
                  ),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (upcoming.isNotEmpty) section('Upcoming', upcoming, '', ahead: true),
        section(
          'Need to bill',
          toBill,
          'Nothing to bill. Every session is billed or paid.',
          status: BillingStatus.needToBill,
        ),
        section(
          'Billed, not paid',
          billed,
          'Nothing waiting on payment.',
          status: BillingStatus.billed,
        ),
        section(
          paidTitle,
          paid,
          paidEmpty,
          status: BillingStatus.paid,
          limit: paidLimit,
        ),
      ],
    );
  }
}

/// Where the session was, by name ("Home"), opening the full address
/// and directions when tapped.
class _AddressLink extends StatelessWidget {
  const _AddressLink(this.clientName, this.places);

  final String clientName;
  final List<SessionPlace> places;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Full address and directions',
      child: InkWell(
        onTap: () => showAddressDialog(context, clientName, places),
        borderRadius: BorderRadius.circular(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.place_outlined, size: 16, color: scheme.primary),
            const SizedBox(width: 2),
            Flexible(
              child: Text(
                placesLabel(places),
                // A phone's card has room for a second line.
                maxLines: isNarrow(context) ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.primary,
                  decoration: TextDecoration.underline,
                  decorationColor: scheme.primary.withValues(alpha: 0.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The client's name, with small "Edit client" and "Edit session" links
/// under it.
class _ClientCell extends StatelessWidget {
  const _ClientCell({
    required this.name,
    required this.onEditClient,
    required this.onEditSession,
  });

  final String name;
  final VoidCallback onEditClient;
  final VoidCallback onEditSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget link(String label, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: theme.colorScheme.primary.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(name),
        Wrap(
          spacing: 12,
          children: [
            link('Edit client', onEditClient),
            link('Edit session', onEditSession),
          ],
        ),
      ],
    );
  }
}
