import 'package:material_ui/material_ui.dart';

import '../../models/billing.dart';
import '../../services/client_jobs.dart';
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../widgets/ledger_table.dart';
import '../clients/client_page.dart' show billingColors;
import '../clients/client_status.dart';
import 'session_details_page.dart' show DetailsButton;

/// Sessions in tables by billing: upcoming (if given), to bill, billed
/// but not paid, then paid, each with its count and total. Tap one to
/// change its billing. Used by Billing (every client) and a client's page
/// (no Client column).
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
    required this.onDetails,
    this.onOpenClient,
    this.onEditBooking,
    this.hideEmpty = false,
    this.paidLimit,
  });

  final List<SessionRow> upcoming;
  final List<SessionRow> toBill;
  final List<SessionRow> billed;
  final List<SessionRow> paid;

  /// "Paid in 2026", and what to say when there are none.
  final String paidTitle;
  final String paidEmpty;
  final void Function(SessionRow r) onTap;
  final void Function(SessionRow r) onSendBill;
  final void Function(SessionRow r) onDetails;

  /// Opens the client; null leaves out the Client column (one client's
  /// page).
  final void Function(SessionRow r)? onOpenClient;

  /// Changes or cancels a booked session; adds an Edit booking button to
  /// booked sessions that haven't happened.
  final void Function(SessionRow r)? onEditBooking;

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

  static String _when(SessionRow r) => switch (r.session.state) {
    ClientJobState.upcoming => 'Upcoming',
    ClientJobState.inProgress => 'In progress',
    ClientJobState.completed => 'Done',
  };

  /// Miles driven for it, with the drive there and back when tracked.
  static double _miles(ClientJobEntry s) =>
      s.driveMiles > 0 ? s.driveMiles : s.miles;

  static String _details(SessionRow r) {
    final s = r.session;
    final t = s.time;
    final b = r.billing;
    final booked = s.scheduled;
    return [
      if (s.state == ClientJobState.upcoming && booked != null) ...[
        booked.end == null
            ? formatClock(booked.start)
            : '${formatClock(booked.start)} – ${formatClock(booked.end!)}',
        if (booked.notes.isNotEmpty) booked.notes,
        if (b.status == BillingStatus.paid)
          b.method == null ? 'Paid' : 'Paid by ${b.method!.label}',
      ] else if (b.status == BillingStatus.paid) ...[
        if (b.method != null) b.method!.label,
        if (b.paidOn != null) 'paid ${formatShortDate(b.paidOn!)}',
      ] else ...[
        _when(r),
        if (t != null) formatHours(t),
        if (b.link != null)
          'Stripe link sent ${formatShortDate(b.link!.createdOn)}',
      ],
      if (_miles(s) > 0) '${_miles(s).toStringAsFixed(1)} mi driven',
      if (s.places.isNotEmpty) 'at ${s.places.join(', ')}',
      if (s.otherClients.isNotEmpty) 'also ${s.otherClients.join(', ')}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(
      String title,
      List<SessionRow> rows,
      String empty, {
      BillingStatus? status,
      int? limit,
    }) {
      if (hideEmpty && rows.isEmpty) return const SizedBox.shrink();
      final c = status == null
          ? (
              bg: theme.colorScheme.surfaceContainerHighest,
              fg: theme.colorScheme.onSurfaceVariant,
            )
          : billingColors(status, theme.colorScheme);
      final byClient = onOpenClient;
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
                if (byClient != null) 'Client',
                'Session',
                'Amount',
              ],
              // On a phone, one client's sessions are titled by date.
              titleColumn: byClient != null ? 1 : 0,
              limit: limit,
              empty: empty,
              rows: [
                for (final r in rows)
                  (
                    cells: [
                      formatShortDate(r.session.start),
                      if (byClient != null) r.client.name,
                      _details(r),
                      r.amount == null ? '—' : money(r.amount!),
                    ],
                    onTap: () => onTap(r),
                    onName: byClient == null ? null : () => byClient(r),
                    action: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DetailsButton(onPressed: () => onDetails(r)),
                        if (onEditBooking != null &&
                            r.session.scheduled != null &&
                            (r.session.state == ClientJobState.upcoming ||
                                r.session.noTrips))
                          DetailsButton(
                            label: 'Edit booking',
                            onPressed: () => onEditBooking!(r),
                          ),
                        if (r.status != BillingStatus.paid &&
                            r.session.state != ClientJobState.upcoming)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.send_outlined, size: 18),
                            label: Text(
                              r.status == BillingStatus.billed
                                  ? 'Resend'
                                  : 'Send bill',
                            ),
                            onPressed: () => onSendBill(r),
                          ),
                      ],
                    ),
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
        if (upcoming.isNotEmpty) section('Upcoming', upcoming, ''),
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
