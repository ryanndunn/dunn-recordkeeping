import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/lead.dart';
import '../../models/saved_address.dart';
import '../../services/client_jobs.dart' show ClientJobState, SessionRow;
import '../../services/club.dart' show longDay;
import '../../services/jobs.dart' show formatClock;
import '../../state/calendar_provider.dart';
import '../../state/leads_provider.dart';
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../sessions/session_badges.dart'
    show addressLabelOf, placesLabel, sessionPlaces;
import 'upcoming_screen.dart' show upcomingConsultations;

/// How long a consultation is taken to last (bookings only give a start).
const consultationLength = Duration(minutes: 30);

/// Where something on a day's overview stands.
enum DayItemState {
  done('Done'),
  ongoing('Ongoing'),
  next('Next'),
  later('Later');

  const DayItemState(this.label);
  final String label;
}

enum DayItemKind {
  session('Session'),
  consultation('Consultation'),
  pencilled('Pencilled in');

  const DayItemKind(this.label);
  final String label;
}

/// Something booked on a day: a session, a consultation or time pencilled
/// in for a client.
class DayItem {
  const DayItem({
    required this.kind,
    required this.start,
    required this.end,
    required this.name,
    required this.state,
    this.place = '',
    this.session,
    this.client,
    this.lead,
  });

  final DayItemKind kind;
  final DateTime start;
  final DateTime end;

  /// The client's (or lead's) name.
  final String name;
  final DayItemState state;

  /// Where, for a session or pencilled-in time.
  final String place;

  final SessionRow? session;
  final SavedAddress? client;
  final Lead? lead;

  DayItem withState(DayItemState s) => DayItem(
    kind: kind,
    start: start,
    end: end,
    name: name,
    state: s,
    place: place,
    session: session,
    client: client,
    lead: lead,
  );
}

/// The day the overview shows, with what's on it, in time order.
class DayOverview {
  const DayOverview({
    required this.day,
    required this.items,
    this.todayDone = 0,
  });

  /// Midnight of the day shown; null when nothing is booked ahead.
  final DateTime? day;
  final List<DayItem> items;

  /// When today's work is all done and the next work day is shown: how
  /// many things today had.
  final int todayDone;
}

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

/// Today, while anything on it is still ahead or ongoing (with what's
/// done, ongoing and next); otherwise the next day anything is booked.
/// Sessions count as done once recorded as finished or once their booked
/// time is over; consultations last [consultationLength].
DayOverview dayOverview({
  required List<SessionRow> sessions,
  required List<SavedAddress> clients,
  required List<({DateTime at, String name, SavedAddress? client, Lead? lead})>
  consultations,
  required DateTime now,
}) {
  final today = _dayOf(now);
  final all = <DayItem>[];

  DayItemState timed(DateTime start, DateTime end) => !now.isBefore(end)
      ? DayItemState.done
      : !now.isBefore(start)
      ? DayItemState.ongoing
      : DayItemState.later;

  for (final r in sessions) {
    final s = r.session;
    if (s.isCharge || s.undated) continue;
    final start = s.scheduled?.start ?? s.start;
    if (_dayOf(start).isBefore(today)) continue;
    final end =
        s.scheduled?.end ?? s.end ?? start.add(const Duration(hours: 1));
    all.add(
      DayItem(
        kind: DayItemKind.session,
        start: start,
        end: end,
        name: r.client.name,
        place: placesLabel(sessionPlaces(r.client, s)),
        state: switch (s.state) {
          ClientJobState.inProgress => DayItemState.ongoing,
          ClientJobState.completed => DayItemState.done,
          ClientJobState.upcoming => timed(start, end),
        },
        session: r,
        client: r.client,
      ),
    );
  }

  for (final c in clients) {
    for (final h in c.holds) {
      if (h.undated || _dayOf(h.start).isBefore(today)) continue;
      final end = h.end ?? h.start.add(const Duration(hours: 1));
      all.add(
        DayItem(
          kind: DayItemKind.pencilled,
          start: h.start,
          end: end,
          name: c.name,
          place: [for (final s in c.stopsOf(h)) s?.label ?? addressLabelOf(c)]
              .join(', '),
          state: timed(h.start, end),
          client: c,
        ),
      );
    }
  }

  for (final c in consultations) {
    if (_dayOf(c.at).isBefore(today)) continue;
    final end = c.at.add(consultationLength);
    all.add(
      DayItem(
        kind: DayItemKind.consultation,
        start: c.at,
        end: end,
        name: c.name,
        state: timed(c.at, end),
        client: c.client,
        lead: c.lead,
      ),
    );
  }

  all.sort((a, b) => a.start.compareTo(b.start));
  final todays = [
    for (final i in all)
      if (_dayOf(i.start) == today) i,
  ];
  final List<DayItem> shown;
  final DateTime? day;
  var todayDone = 0;
  if (todays.any((i) => i.state != DayItemState.done)) {
    day = today;
    shown = todays;
  } else {
    todayDone = todays.length;
    final ahead = [
      for (final i in all)
        if (_dayOf(i.start).isAfter(today)) i,
    ];
    day = ahead.isEmpty ? null : _dayOf(ahead.first.start);
    shown = [
      for (final i in ahead)
        if (_dayOf(i.start) == day) i,
    ];
  }

  // The first thing still ahead is next.
  final next = shown.indexWhere((i) => i.state == DayItemState.later);
  return DayOverview(
    day: day,
    todayDone: todayDone,
    items: [
      for (final (n, i) in shown.indexed)
        n == next ? i.withState(DayItemState.next) : i,
    ],
  );
}

/// What happens when something on the overview is tapped.
typedef DayOverviewActions = ({
  void Function(SessionRow row) openSession,
  void Function(SavedAddress client) openClient,
  VoidCallback openLeads,
});

/// Shows the day overview (see [dayOverview]) in a dialog.
Future<void> showDayOverview(
  BuildContext context,
  WidgetRef ref,
  DayOverviewActions actions,
) {
  final now = ref.read(clockProvider)();
  final clients = ref.read(addressesProvider);
  final overview = dayOverview(
    sessions: ref.read(allSessionsProvider),
    clients: clients,
    consultations: upcomingConsultations(
      clients: clients,
      openLeads: ref.read(openLeadsProvider),
      booked: ref.read(bookedConsultationsProvider),
      now: now,
    ),
    now: now,
  );
  return showDialog<void>(
    context: context,
    builder: (dialog) => _DayOverviewDialog(
      overview: overview,
      now: now,
      onTap: (item) {
        Navigator.of(dialog).pop();
        if (item.session != null) {
          actions.openSession(item.session!);
        } else if (item.client != null) {
          actions.openClient(item.client!);
        } else {
          actions.openLeads();
        }
      },
    ),
  );
}

class _DayOverviewDialog extends StatelessWidget {
  const _DayOverviewDialog({
    required this.overview,
    required this.now,
    required this.onTap,
  });

  final DayOverview overview;
  final DateTime now;
  final void Function(DayItem item) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final day = overview.day;
    final today = _dayOf(now);
    final title = day == null
        ? 'Nothing booked'
        : day == today
        ? 'Today'
        : day == today.add(const Duration(days: 1))
        ? 'Tomorrow'
        : longDay(day);
    final done = overview.items
        .where((i) => i.state == DayItemState.done)
        .length;
    final lines = <String>[
      if (overview.todayDone > 0) 'Today is all done. Next work day:',
      if (day != null && title != longDay(day)) longDay(day),
      if (day == today && done > 0) '$done of ${overview.items.length} done',
    ];
    return AlertDialog(
      key: const Key('dayOverview'),
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                  child: Text(l, style: muted),
                ),
              if (day == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    'No sessions, consultations or pencilled-in time ahead.',
                    style: muted,
                  ),
                ),
              if (lines.isNotEmpty) const SizedBox(height: 4),
              for (final i in overview.items)
                _DayItemTile(item: i, onTap: () => onTap(i)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _DayItemTile extends StatelessWidget {
  const _DayItemTile({required this.item, required this.onTap});

  final DayItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = item.state == DayItemState.done;
    final (Color bg, Color fg, IconData icon) = switch (item.state) {
      DayItemState.done => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        Icons.check_circle_outline,
      ),
      DayItemState.ongoing => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        Icons.play_circle_outline,
      ),
      DayItemState.next => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        Icons.arrow_circle_right_outlined,
      ),
      DayItemState.later => (
        scheme.surfaceContainer,
        scheme.onSurfaceVariant,
        Icons.schedule,
      ),
    };
    // Consultations have no booked end, so just their start.
    final time = item.kind == DayItemKind.consultation
        ? formatClock(item.start)
        : '${formatClock(item.start)} – ${formatClock(item.end)}';
    final what = [
      item.kind.label,
      if (item.lead != null && item.client == null) 'Lead',
      if (item.place.isNotEmpty) item.place,
    ].join(' · ');
    return InkWell(
      key: Key('dayItem:${item.kind.name}:${item.name}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    time,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: done ? scheme.onSurfaceVariant : null,
                    ),
                  ),
                  Text(
                    item.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: done ? scheme.onSurfaceVariant : null,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  Text(
                    what,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Chip(
              avatar: Icon(icon, size: 16, color: fg),
              label: Text(item.state.label),
              labelStyle: theme.textTheme.labelMedium?.copyWith(color: fg),
              backgroundColor: bg,
              side: BorderSide.none,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }
}
