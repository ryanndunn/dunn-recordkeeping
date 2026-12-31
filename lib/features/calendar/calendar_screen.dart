import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/app_settings.dart';
import '../../models/saved_address.dart';
import '../../services/availability_link.dart';
import '../../services/client_jobs.dart' show SessionRow;
import '../../services/google_calendar.dart';
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../state/bookings.dart';
import '../../state/calendar_provider.dart';
import '../../state/money_provider.dart';
import '../../state/providers.dart';
import '../../state/session_calendar.dart';
import '../clients/client_page.dart';
import '../payments/session_details_page.dart' show openSessionDetails;
import '../sessions/add_session_dialog.dart';
import '../../widgets/refresh_all_button.dart';

const _hourHeight = 48.0;
const _gutter = 48.0;

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

typedef TimeSpan = ({DateTime start, DateTime end});

/// Something on the calendar: a Google event or a booked session.
class _Item {
  const _Item({
    required this.start,
    required this.end,
    required this.title,
    required this.color,
    required this.onTap,
    this.clientId,
    this.booking,
    this.pencilled = false,
  });

  final DateTime start;
  final DateTime end;
  final String title;
  final Color color;
  final VoidCallback onTap;

  /// A client session booked in the app (drawn outlined, and can be
  /// dragged to another time).
  final String? clientId;
  final ScheduledJob? booking;

  /// [booking] is time pencilled in, not a session yet (drawn faded, and
  /// can be dragged too).
  final bool pencilled;

  bool get session => booking != null;
}

/// How long to keep free around a session for the drive: the client's
/// drive time from where travel is measured, else half an hour.
Duration _driveBuffer(SavedAddress c) =>
    Duration(minutes: (c.travel?.minutes ?? 30).clamp(15, 90));

/// Busy times from [events] (timed events shown as busy, not the app's
/// own session events) and [clients]' sessions and time pencilled in,
/// with drive time around each.
List<TimeSpan> busyTimes(
  List<CalendarEvent> events,
  List<SavedAddress> clients,
) => [
  for (final e in events)
    if (!e.allDay && e.busy && e.sessionId == null)
      (start: e.start, end: e.end),
  for (final c in clients)
    if (c.status != ClientStatus.archived)
      for (final b in [...c.scheduled, ...c.holds])
        if (!b.undated)
          (
            start: b.start.subtract(_driveBuffer(c)),
            end: (b.end ?? b.start.add(const Duration(hours: 3))).add(
              _driveBuffer(c),
            ),
          ),
];

/// Open time on [day]: its open hours (from Settings) less busy times.
List<TimeSpan> openOn(DateTime day, BusinessSettings biz, List<TimeSpan> busy) {
  final hours = biz.openHours[day.weekday];
  return openings(
    day,
    hours == null ? null : (start: hours.start, end: hours.end),
    busy,
  );
}

/// The session calendar picker: calendars this account can add events
/// to. Picking one puts every upcoming session on it.
Future<void> pickSessionsCalendar(BuildContext context, WidgetRef ref) async {
  final cal = ref.read(calendarProvider);
  final current = ref.read(settingsProvider).business.sessionsCalendarId;
  final writable = [
    for (final c in cal.calendars)
      if (c.canWrite) c,
  ];
  final picked = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Put sessions on'),
      children: [
        if (writable.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Text(
              'Connect Google Calendar on the Calendar tab first. Only '
              'calendars you can add events to are listed.',
            ),
          ),
        for (final c in writable)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, c.id),
            child: Row(
              children: [
                CircleAvatar(radius: 8, backgroundColor: Color(c.color)),
                const SizedBox(width: 12),
                Expanded(child: Text(c.name)),
                if (c.id == current) const Icon(Icons.check, size: 18),
              ],
            ),
          ),
        if (current != null)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Don\'t put sessions on a calendar'),
          ),
      ],
    ),
  );
  if (picked == null) return;
  final biz = ref.read(settingsProvider).business;
  await ref
      .read(settingsProvider.notifier)
      .setBusiness(
        picked.isEmpty
            ? biz.copyWith(clearSessionsCalendar: true)
            : biz.copyWith(sessionsCalendarId: picked),
      );
  if (picked.isNotEmpty) {
    await ref.read(sessionCalendarProvider.notifier).addAllUpcoming();
  }
}

/// Your Google Calendar with clients' booked sessions on it, and your open
/// time (open hours less events and sessions, with drive time around
/// them) shaded, to fit sessions between personal events. Tap open time to
/// book a session there, or drag a session to move it. Consultation
/// availability (Google appointment schedules) is a button away.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late DateTime _anchor = _day(ref.read(clockProvider)());
  final _scroll = ScrollController(initialScrollOffset: 7 * _hourHeight);
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Keeps the "now" line moving.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// The first day shown: Sunday for a week, else the anchor day.
  DateTime _first(int days) => days == 7
      ? _anchor.subtract(Duration(days: _anchor.weekday % 7))
      : _anchor;

  void _move(int days) =>
      setState(() => _anchor = _anchor.add(Duration(days: days)));

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _anchor,
      firstDate: DateTime(2000),
      lastDate: DateTime(_anchor.year + 5),
    );
    if (picked != null) setState(() => _anchor = _day(picked));
  }

  String _rangeLabel(DateTime first, int days) {
    final last = first.add(Duration(days: days - 1));
    final m1 = _months[first.month - 1];
    final m2 = _months[last.month - 1];
    if (days == 1) return '${_weekdays[first.weekday - 1]}, $m1 ${first.day}';
    if (first.month == last.month) {
      return '$m1 ${first.day} – ${last.day}, ${last.year}';
    }
    return '$m1 ${first.day} – $m2 ${last.day}, ${last.year}';
  }

  Future<void> _openEvent(CalendarEvent e) async {
    final calendar = ref.read(calendarProvider).calendar(e.calendarId);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e.title, style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  e.allDay
                      ? 'All day'
                      : '${formatClock(e.start)} – ${formatClock(e.end)}',
                ),
                if (e.location.isNotEmpty) Text(e.location),
                if (calendar != null)
                  Text(
                    calendar.name,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (e.link != null) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => openClientLink(context, e.link!),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open in Google Calendar'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Opens a booked session's details (or the client, if it can't be
  /// found).
  void _openSession(String clientId, ScheduledJob b) {
    final SessionRow? row = ref
        .read(allSessionsProvider)
        .where(
          (r) => r.client.id == clientId && r.session.scheduled?.id == b.id,
        )
        .firstOrNull;
    if (row != null) {
      openSessionDetails(context, row);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ClientPage(clientId: clientId)),
      );
    }
  }

  /// A free spot was tapped: book a session there.
  Future<void> _bookAt(DateTime start) =>
      showAddSessionDialog(context, start: start);

  /// Pencils a client in, not a session yet.
  Future<void> _pencilIn() => showAddSessionDialog(context, pencil: true);

  /// Time pencilled in for a client was tapped: make it a session, change
  /// it, or take it off.
  Future<void> _openHold(SavedAddress c, ScheduledJob h) async {
    final end = h.end ?? h.start.add(const Duration(hours: 3));
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c.name} · pencilled in'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_weekdays[h.start.weekday - 1]} '
              '${h.start.month}/${h.start.day}, '
              '${formatClock(h.start)} – ${formatClock(end)}',
            ),
            if (h.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(h.notes),
            ],
            const SizedBox(height: 8),
            Text(
              'Not a session yet: nothing is billed or reminded for it.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('holdRemove'),
            onPressed: () => Navigator.pop(context, 'remove'),
            child: const Text('Remove'),
          ),
          TextButton(
            key: const Key('holdChange'),
            onPressed: () => Navigator.pop(context, 'change'),
            child: const Text('Change'),
          ),
          FilledButton(
            key: const Key('holdToSession'),
            onPressed: () => Navigator.pop(context, 'session'),
            child: const Text('Make it a session'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'session' || 'change':
        await showAddSessionDialog(
          context,
          clientId: c.id,
          hold: h,
          pencil: choice == 'change',
        );
      case 'remove':
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Remove ${c.name}\'s pencilled-in time?'),
            content: const Text('It comes off the calendar.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove'),
              ),
            ],
          ),
        );
        if (ok == true && mounted) {
          await removeHold(ref, clientId: c.id, holdId: h.id);
        }
    }
  }

  /// A session was dragged to [start] (same length): asks, then moves it.
  Future<void> _moveTo(_Item item, DateTime start) async {
    final b = item.booking!;
    final length = (b.end ?? b.start.add(const Duration(hours: 3))).difference(
      b.start,
    );
    final end = start.add(length);
    if (start == b.start) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          item.pencilled
              ? 'Move ${item.title}\'s pencilled-in time?'
              : 'Move ${item.title}\'s session?',
        ),
        content: Text(
          'To ${_weekdays[start.weekday - 1]} ${start.month}/${start.day}, '
          '${formatClock(start)} – ${formatClock(end)}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (item.pencilled) {
      return saveHold(
        ref,
        clientId: item.clientId!,
        hold: b.copyWith(start: start, end: end),
      );
    }
    await saveBooking(
      ref,
      clientId: item.clientId!,
      job: b.copyWith(start: start, end: end),
    );
  }

  Future<void> _chooseCalendars() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final state = ref.watch(calendarProvider);
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in state.calendars)
                  CheckboxListTile(
                    value: state.isShown(c),
                    onChanged: (v) => ref
                        .read(calendarProvider.notifier)
                        .setShown(c, v ?? false),
                    secondary: CircleAvatar(
                      radius: 8,
                      backgroundColor: Color(c.color),
                    ),
                    title: Text(c.name),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The next openings that fit a session, over the next four weeks.
  Future<void> _showOpenings() async {
    final now = ref.read(clockProvider)();
    final today = _day(now);
    final until = today.add(const Duration(days: 28));
    ref.read(calendarProvider.notifier).show(today, until).ignore();
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _OpeningsSheet(now: now, until: until),
    );
    if (picked != null && mounted) await _bookAt(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cal = ref.watch(calendarProvider);
    final clients = ref.watch(addressesProvider);
    final biz = ref.watch(settingsProvider.select((s) => s.business));
    final writes = ref.watch(sessionCalendarProvider);
    final signedIn = ref.watch(syncProvider.select((s) => s.signedIn));
    final canConnect = ref.watch(googleAccountServiceProvider) != null;
    final now = ref.read(clockProvider)();
    final dragByLongPress = defaultTargetPlatform == TargetPlatform.android;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Calendar'),
        actions: [
          if (cal.connected == true) ...[
            if (cal.calendars.length > 1)
              IconButton(
                tooltip: 'Calendars shown',
                icon: const Icon(Icons.checklist),
                onPressed: _chooseCalendars,
              ),
          ],
          const RefreshAllButton(),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final days = constraints.maxWidth < 600 ? 3 : 7;
          final first = _first(days);
          final end = first.add(Duration(days: days));
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) ref.read(calendarProvider.notifier).show(first, end);
          });

          // Everything on each day shown.
          final timed = List.generate(days, (_) => <_Item>[]);
          final allDay = List.generate(days, (_) => <_Item>[]);
          void place(_Item item, {required bool wholeDay}) {
            for (var i = 0; i < days; i++) {
              final d = first.add(Duration(days: i));
              final next = d.add(const Duration(days: 1));
              if (item.end.isAfter(d) && item.start.isBefore(next)) {
                (wholeDay ? allDay : timed)[i].add(item);
              }
            }
          }

          for (final e in cal.events) {
            // The app's own session events: drawn as sessions below.
            if (e.sessionId != null) continue;
            final color = Color(
              cal.calendar(e.calendarId)?.color ?? 0xFF039BE5,
            );
            place(
              _Item(
                start: e.start,
                end: e.end,
                title: e.title,
                color: color,
                onTap: () => _openEvent(e),
              ),
              wholeDay: e.allDay || e.end.difference(e.start).inHours >= 24,
            );
          }
          for (final c in clients) {
            if (c.status == ClientStatus.archived) continue;
            for (final s in c.scheduled) {
              if (s.undated) continue;
              place(
                _Item(
                  start: s.start,
                  end: s.end ?? s.start.add(const Duration(hours: 1)),
                  title: c.name,
                  color: scheme.primary,
                  clientId: c.id,
                  booking: s,
                  onTap: () => _openSession(c.id, s),
                ),
                wholeDay: false,
              );
            }
            for (final h in c.holds) {
              place(
                _Item(
                  start: h.start,
                  end: h.end ?? h.start.add(const Duration(hours: 1)),
                  title: c.name,
                  color: scheme.outline,
                  clientId: c.id,
                  booking: h,
                  pencilled: true,
                  onTap: () => _openHold(c, h),
                ),
                wholeDay: false,
              );
            }
          }
          final busy = busyTimes(cal.events, clients);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Where you are, openings, and consultation availability.
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Earlier',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _move(-days),
                    ),
                    TextButton(
                      onPressed: _pickDay,
                      child: Text(
                        _rangeLabel(first, days),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Later',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _move(days),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _anchor = _day(now)),
                      child: const Text('Today'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('pencilIn'),
                      onPressed: _pencilIn,
                      icon: const Icon(Icons.edit_calendar_outlined),
                      label: const Text('Pencil in'),
                    ),
                    FilledButton.icon(
                      onPressed: _showOpenings,
                      icon: const Icon(Icons.event_available_outlined),
                      label: const Text('Openings'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: openAvailabilityEditor,
                      icon: const Icon(Icons.edit_calendar_outlined),
                      label: const Text('Consultation Availability'),
                    ),
                  ],
                ),
              ),
              if (canConnect && cal.connected == false)
                _Notice(
                  text: signedIn
                      ? 'Connect Google Calendar to see your personal events '
                            'here, around clients\' sessions, and to put '
                            'sessions on your calendar.'
                      : 'Sign in to Google in Settings, then connect Google '
                            'Calendar to see your events here.',
                  action: signedIn
                      ? FilledButton(
                          onPressed: () =>
                              ref.read(calendarProvider.notifier).connect(),
                          child: const Text('Connect'),
                        )
                      : null,
                ),
              if (cal.connected == true && writes.readOnly)
                _Notice(
                  text:
                      'Connect Google Calendar again so the app can put '
                      'sessions on it (it could only read it before).',
                  action: FilledButton(
                    onPressed: () async {
                      await ref.read(calendarProvider.notifier).connect();
                      await ref.read(sessionCalendarProvider.notifier).flush();
                    },
                    child: const Text('Reconnect'),
                  ),
                )
              else if (cal.connected == true &&
                  biz.sessionsCalendarId == null &&
                  cal.calendars.any((c) => c.canWrite))
                _Notice(
                  text:
                      'Pick the calendar sessions go on, and every session '
                      'you add, move or cancel updates it.',
                  action: FilledButton(
                    onPressed: () => pickSessionsCalendar(context, ref),
                    child: const Text('Pick calendar'),
                  ),
                ),
              if (cal.error != null)
                _Notice(
                  text: cal.error!,
                  error: true,
                  action: TextButton(
                    onPressed: () =>
                        ref.read(calendarProvider.notifier).refresh(),
                    child: const Text('Try again'),
                  ),
                ),
              _DayHeaders(first: first, days: days, today: _day(now)),
              if (allDay.any((d) => d.isNotEmpty)) _AllDayRow(items: allDay),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: SizedBox(
                    height: 24 * _hourHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _HourLabels(),
                        for (var i = 0; i < days; i++)
                          Expanded(
                            child: Builder(
                              builder: (context) {
                                final d = first.add(Duration(days: i));
                                return _DayColumn(
                                  day: d,
                                  items: timed[i],
                                  open: openOn(d, biz, busy),
                                  nightFrom: biz.surchargeOn
                                      ? biz.nightFrom
                                      : null,
                                  now: now,
                                  onEmptyTap: _bookAt,
                                  onDrop: _moveTo,
                                  longPress: dragByLongPress,
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              _Legend(surcharge: biz.surchargeOn),
            ],
          );
        },
      ),
    );
  }
}

/// What the shading means.
class _Legend extends StatelessWidget {
  const _Legend({required this.surcharge});

  final bool surcharge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget swatch(Color c, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: c,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(text, style: theme.textTheme.labelSmall),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          swatch(_openColor(theme.colorScheme), 'Open to book'),
          if (surcharge)
            swatch(
              _nightColor(theme.colorScheme),
              'Open, night or weekend rate',
            ),
          swatch(_pencilColor(theme.colorScheme), 'Pencilled in'),
          Text(
            defaultTargetPlatform == TargetPlatform.android
                ? 'Tap open time to book · hold a session to move it'
                : 'Click open time to book · drag a session to move it',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Time pencilled in: grey, so it reads as not booked yet.
Color _pencilColor(ColorScheme s) => s.surfaceContainerHighest;

Color _openColor(ColorScheme s) => s.brightness == Brightness.dark
    ? const Color(0xFF2E7D32).withValues(alpha: 0.35)
    : const Color(0xFF43A047).withValues(alpha: 0.16);

Color _nightColor(ColorScheme s) => s.brightness == Brightness.dark
    ? const Color(0xFFF9A825).withValues(alpha: 0.30)
    : const Color(0xFFF9A825).withValues(alpha: 0.22);

/// The next openings at least as long as a session, soonest first: tap
/// one to book it.
class _OpeningsSheet extends ConsumerStatefulWidget {
  const _OpeningsSheet({required this.now, required this.until});

  final DateTime now;
  final DateTime until;

  @override
  ConsumerState<_OpeningsSheet> createState() => _OpeningsSheetState();
}

class _OpeningsSheetState extends ConsumerState<_OpeningsSheet> {
  Duration _length = const Duration(hours: 3);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cal = ref.watch(calendarProvider);
    final clients = ref.watch(addressesProvider);
    final biz = ref.watch(settingsProvider.select((s) => s.business));
    final busy = busyTimes(cal.events, clients);
    final found = <TimeSpan>[];
    for (
      var d = _day(widget.now);
      d.isBefore(widget.until) && found.length < 20;
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      for (final o in openOn(d, biz, busy)) {
        // Not in the past, and starting on the half hour.
        var start = o.start.isBefore(widget.now) ? widget.now : o.start;
        final m = start.minute % 30;
        if (m != 0 || start.second != 0) {
          start = DateTime(
            start.year,
            start.month,
            start.day,
            start.hour,
            start.minute - m + 30,
          );
        }
        if (o.end.difference(start) >= _length) {
          found.add((start: start, end: o.end));
        }
      }
    }
    final loading = cal.loading;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Openings', style: theme.textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final h in [1, 2, 3, 4])
                    ChoiceChip(
                      label: Text('$h h'),
                      selected: _length.inHours == h,
                      onSelected: (_) =>
                          setState(() => _length = Duration(hours: h)),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Text(
                'Open hours (set in Settings) less your events and sessions, '
                'with drive time around each session.'
                '${cal.connected == true ? '' : ' Connect Google Calendar to '
                          'count your own events too.'}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            Expanded(
              child: found.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        biz.openHours.isEmpty
                            ? 'No open hours are set. Set them in Settings.'
                            : 'Nothing that long is open in the next four '
                                  'weeks.',
                      ),
                    )
                  : ListView(
                      children: [
                        for (final o in found)
                          ListTile(
                            leading: const Icon(Icons.event_available_outlined),
                            title: Text(
                              '${_weekdays[o.start.weekday - 1]} '
                              '${_months[o.start.month - 1]} ${o.start.day}',
                            ),
                            subtitle: Text(
                              '${formatClock(o.start)} – ${formatClock(o.end)}'
                              ' · ${formatHours(o.end.difference(o.start))} '
                              'open',
                            ),
                            trailing: const Icon(Icons.add),
                            onTap: () => Navigator.pop(context, o.start),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action, this.error = false});

  final String text;
  final Widget? action;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: error
                      ? scheme.onErrorContainer
                      : scheme.onSecondaryContainer,
                ),
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action!],
          ],
        ),
      ),
    );
  }
}

class _DayHeaders extends StatelessWidget {
  const _DayHeaders({
    required this.first,
    required this.days,
    required this.today,
  });

  final DateTime first;
  final int days;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        const SizedBox(width: _gutter),
        for (var i = 0; i < days; i++)
          Expanded(
            child: Builder(
              builder: (context) {
                final d = first.add(Duration(days: i));
                final isToday = d == today;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      Text(
                        _weekdays[d.weekday - 1],
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: isToday
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isToday ? scheme.primary : null,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${d.day}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: isToday ? scheme.onPrimary : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _AllDayRow extends StatelessWidget {
  const _AllDayRow({required this.items});

  final List<List<_Item>> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _gutter,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'All day',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall,
            ),
          ),
        ),
        for (final day in items)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in day)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(1, 1, 1, 1),
                    child: Material(
                      color: item.color,
                      borderRadius: BorderRadius.circular(4),
                      child: InkWell(
                        onTap: item.onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: _onColor(item.color),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _HourLabels extends StatelessWidget {
  const _HourLabels();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return SizedBox(
      width: _gutter,
      child: Stack(
        children: [
          for (var h = 1; h < 24; h++)
            Positioned(
              top: h * _hourHeight - 7,
              right: 6,
              child: Text(
                '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}',
                style: style,
              ),
            ),
        ],
      ),
    );
  }
}

Color _onColor(Color c) =>
    c.computeLuminance() > 0.5 ? Colors.black87 : Colors.white;

/// One day's hours, with its open time shaded and its events and sessions
/// placed by time. Tapping an empty spot offers to book a session there
/// (on the half hour); a session dropped here moves to that time (on the
/// quarter hour).
class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.day,
    required this.items,
    required this.open,
    required this.nightFrom,
    required this.now,
    required this.onEmptyTap,
    required this.onDrop,
    required this.longPress,
  });

  final DateTime day;
  final List<_Item> items;
  final List<TimeSpan> open;

  /// When the night rate starts (minutes after midnight), if charged.
  final int? nightFrom;
  final DateTime now;
  final void Function(DateTime start) onEmptyTap;
  final void Function(_Item item, DateTime start) onDrop;

  /// Hold a session to drag it (touch), rather than drag straight away.
  final bool longPress;

  double _y(DateTime t) {
    if (t.isBefore(day)) return 0;
    final next = day.add(const Duration(days: 1));
    if (!t.isBefore(next)) return 24 * _hourHeight;
    return t.difference(day).inMinutes / 60 * _hourHeight;
  }

  /// [open] split where the night or weekend rate applies.
  List<({TimeSpan span, bool night})> _shaded() {
    final weekend = day.weekday >= DateTime.saturday;
    final night = nightFrom == null
        ? null
        : DateTime(day.year, day.month, day.day, 0, nightFrom!);
    return [
      for (final o in open)
        if (nightFrom != null && weekend)
          (span: o, night: true)
        else if (night == null || !o.end.isAfter(night))
          (span: o, night: false)
        else if (!o.start.isBefore(night))
          (span: o, night: true)
        else ...[
          (span: (start: o.start, end: night), night: false),
          (span: (start: night, end: o.end), night: true),
        ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final layout = layoutOverlaps([
      for (final i in items) (start: i.start, end: i.end),
    ]);
    final isToday = _day(now) == day;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return DragTarget<_Item>(
          onWillAcceptWithDetails: (d) => d.data.session,
          onAcceptWithDetails: (d) {
            final box = context.findRenderObject() as RenderBox?;
            if (box == null) return;
            final local = box.globalToLocal(d.offset);
            final minutes = (local.dy / _hourHeight * 60).round();
            final snapped = ((minutes / 15).round() * 15).clamp(
              0,
              24 * 60 - 15,
            );
            onDrop(d.data, day.add(Duration(minutes: snapped)));
          },
          builder: (context, candidates, _) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final minutes = (d.localPosition.dy / _hourHeight * 60).floor();
              final snapped = (minutes ~/ 30) * 30;
              onEmptyTap(day.add(Duration(minutes: snapped)));
            },
            child: Stack(
              children: [
                if (candidates.isNotEmpty)
                  Positioned.fill(
                    child: ColoredBox(
                      color: scheme.primary.withValues(alpha: 0.06),
                    ),
                  ),
                // Open time, under everything.
                for (final o in _shaded())
                  Positioned(
                    top: _y(o.span.start),
                    height: _y(o.span.end) - _y(o.span.start),
                    left: 1,
                    right: 0,
                    child: ColoredBox(
                      color: o.night ? _nightColor(scheme) : _openColor(scheme),
                    ),
                  ),
                // Hour lines and the day's left edge.
                for (var h = 0; h < 24; h++)
                  Positioned(
                    top: h * _hourHeight,
                    left: 0,
                    right: 0,
                    child: Divider(height: 1, color: scheme.outlineVariant),
                  ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  child: VerticalDivider(
                    width: 1,
                    color: scheme.outlineVariant,
                  ),
                ),
                for (var i = 0; i < items.length; i++)
                  Builder(
                    builder: (context) {
                      final item = items[i];
                      final top = _y(item.start);
                      final height = (_y(item.end) - top).clamp(
                        18.0,
                        24 * _hourHeight,
                      );
                      final colWidth = (width - 4) / layout[i].columns;
                      final fg = item.pencilled
                          ? scheme.onSurfaceVariant
                          : item.session
                          ? scheme.onPrimaryContainer
                          : _onColor(item.color);
                      Widget block({double opacity = 1}) => Opacity(
                        opacity: opacity,
                        child: Material(
                          color: item.pencilled
                              ? _pencilColor(scheme)
                              : item.session
                              ? scheme.primaryContainer
                              : item.color,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                            side: item.pencilled
                                ? BorderSide(color: scheme.outline)
                                : item.session
                                ? BorderSide(color: scheme.primary, width: 1.5)
                                : BorderSide.none,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: item.onTap,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Text(
                                [
                                  item.pencilled
                                      ? '${item.title} (pencilled in)'
                                      : item.title,
                                  if (height >= 34)
                                    '${formatClock(item.start)} – '
                                        '${formatClock(item.end)}',
                                ].join('\n'),
                                overflow: TextOverflow.fade,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: fg,
                                  fontStyle: item.pencilled
                                      ? FontStyle.italic
                                      : null,
                                  fontWeight: item.session && !item.pencilled
                                      ? FontWeight.w600
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                      final size = Size(colWidth - 2, height - 2);
                      final feedback = SizedBox.fromSize(
                        size: size,
                        child: block(opacity: 0.85),
                      );
                      return Positioned(
                        top: top + 1,
                        height: size.height,
                        left: 2 + layout[i].column * colWidth,
                        width: size.width,
                        child: !item.session
                            ? block()
                            : longPress
                            ? LongPressDraggable<_Item>(
                                data: item,
                                feedback: feedback,
                                childWhenDragging: block(opacity: 0.3),
                                child: block(),
                              )
                            : Draggable<_Item>(
                                data: item,
                                feedback: feedback,
                                childWhenDragging: block(opacity: 0.3),
                                child: block(),
                              ),
                      );
                    },
                  ),
                if (isToday)
                  Positioned(
                    top: _y(now) - 1,
                    left: 0,
                    right: 0,
                    child: Container(height: 2, color: scheme.error),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
