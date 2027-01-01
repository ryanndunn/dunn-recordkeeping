import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/lead.dart';
import '../../models/saved_address.dart';
import '../../services/client_jobs.dart' show ClientJobState, SessionRow;
import '../../services/club.dart' show clockTime;
import '../../services/jobs.dart' show formatClock;
import '../../state/calendar_provider.dart';
import '../../state/leads_provider.dart';
import '../../state/main_tab.dart';
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../../widgets/ledger_table.dart' show striped;
import '../../widgets/page_body.dart';
import '../../widgets/refresh_all_button.dart';
import '../clients/client_page.dart'
    show ClientPage, clientInitials, consultationDay, consultationToShow;
import '../payments/session_details_page.dart' show openSessionDetails;
import '../sessions/session_badges.dart' show bookingWhen, sessionPlaces;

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

/// A consultation coming up: a client's (waiting on it), or a lead's who
/// booked one before being made a client.
typedef UpcomingConsultation = ({
  DateTime at,
  String name,
  SavedAddress? client,
  Lead? lead,
});

/// Consultations from today on, soonest first: clients waiting on one
/// (Pending consultation or Consultation scheduled) with a booked time,
/// and open leads whose email is booked on the calendar ([booked]) and
/// isn't already a client's.
List<UpcomingConsultation> upcomingConsultations({
  required List<SavedAddress> clients,
  required List<Lead> openLeads,
  required Map<String, DateTime> booked,
  required DateTime now,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final clientEmails = {
    for (final c in clients)
      for (final p in c.everyone)
        if (p.email.trim().isNotEmpty) p.email.trim().toLowerCase(),
  };
  final out = <UpcomingConsultation>[
    for (final c in clients)
      if (consultationToShow(c) case final at? when !at.isBefore(today))
        (at: at, name: c.name, client: c, lead: null),
    for (final l in openLeads)
      if (l.email.trim().toLowerCase() case final email
          when email.isNotEmpty && !clientEmails.contains(email))
        if (booked[email] case final at?)
          (
            at: at,
            name: l.name.isEmpty ? l.email : l.name,
            client: null,
            lead: l,
          ),
  ];
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

enum _View { sessions, consultations }

/// What's coming up: booked sessions, grouped by client, or booked
/// consultations, picked with a toggle (as on Billing).
class UpcomingScreen extends ConsumerStatefulWidget {
  const UpcomingScreen({super.key});

  @override
  ConsumerState<UpcomingScreen> createState() => _UpcomingScreenState();
}

class _UpcomingScreenState extends ConsumerState<UpcomingScreen> {
  _View _view = _View.sessions;

  void _openClient(BuildContext context, SavedAddress client) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ClientPage(clientId: client.id),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final now = ref.read(clockProvider)();
    final clients = ref.watch(addressesProvider);
    final sessions = upcomingSessions(ref.watch(allSessionsProvider), now, {
      for (final c in clients) c.id,
    });
    final consultations = upcomingConsultations(
      clients: clients,
      openLeads: ref.watch(openLeadsProvider),
      booked: ref.watch(bookedConsultationsProvider),
      now: now,
    );
    final theme = Theme.of(context);
    Widget empty(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Upcoming'),
        actions: const [RefreshAllButton()],
      ),
      body: PageListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<_View>(
                key: const Key('upcomingView'),
                segments: [
                  ButtonSegment(
                    value: _View.sessions,
                    label: SegmentLabel('Sessions (${sessions.length})'),
                  ),
                  ButtonSegment(
                    value: _View.consultations,
                    label: SegmentLabel(
                      'Consultations (${consultations.length})',
                    ),
                  ),
                ],
                selected: {_view},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _view = v.first),
              ),
            ),
          ),
          if (_view == _View.sessions)
            if (sessions.isEmpty)
              empty('No sessions booked ahead.')
            else
              UpcomingSessionsList(
                rows: sessions,
                now: now,
                onOpenClient: (c) => _openClient(context, c),
              )
          else if (consultations.isEmpty)
            empty('No consultations booked.')
          else
            for (final (i, c) in consultations.indexed)
              striped(
                context,
                i,
                _ConsultationTile(
                  consultation: c,
                  now: now,
                  onTap: c.client != null
                      ? () => _openClient(context, c.client!)
                      : () => ref
                            .read(mainTabRequestProvider.notifier)
                            .open(leadsTab),
                ),
              ),
        ],
      ),
    );
  }
}

/// Upcoming sessions grouped by client: the client's name (tap to open
/// them), then each session's when, where and whether it's billed (tap
/// for its details).
class UpcomingSessionsList extends StatelessWidget {
  const UpcomingSessionsList({
    super.key,
    required this.rows,
    required this.now,
    this.onOpenClient,
  });

  final List<SessionRow> rows;
  final DateTime now;

  /// Opens a client, from their name over their sessions.
  final void Function(SavedAddress client)? onOpenClient;

  @override
  Widget build(BuildContext context) {
    var stripe = 0;
    return Column(
      key: const Key('upcomingSessions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in upcomingByClient(rows)) ...[
          _UpcomingClient(
            client: group.first.client,
            count: group.length,
            onTap: onOpenClient == null
                ? null
                : () => onOpenClient!(group.first.client),
          ),
          for (final r in group)
            striped(context, stripe++, _UpcomingTile(row: r, now: now)),
        ],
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

/// A booked consultation: when, and whose (a client, or a lead).
class _ConsultationTile extends StatelessWidget {
  const _ConsultationTile({
    required this.consultation,
    required this.now,
    required this.onTap,
  });

  final UpcomingConsultation consultation;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = consultation;
    final passed = c.at.isBefore(now);
    final when = '${consultationDay(c.at, now)} · ${clockTime(c.at)}';
    return ListTile(
      key: Key('consultation:${c.client?.id ?? c.lead!.id}'),
      leading: const Icon(Icons.event_available_outlined),
      title: Text(
        passed ? '$when (passed)' : when,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        c.lead != null ? '${c.name} · Lead' : c.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
