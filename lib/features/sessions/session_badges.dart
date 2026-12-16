import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../models/saved_address.dart';
import '../../services/client_jobs.dart';
import '../../services/jobs.dart' show formatClock;
import '../clients/client_page.dart'
    show billingColors, directionsUri, openClientLink;

/// Background and text colors for a session's status.
({Color bg, Color fg}) progressColors(SessionProgress p, ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  return switch (p) {
    SessionProgress.notScheduled => (
      bg: scheme.surfaceContainerHighest,
      fg: scheme.onSurfaceVariant,
    ),
    SessionProgress.scheduled => (
      bg: scheme.secondaryContainer,
      fg: scheme.onSecondaryContainer,
    ),
    // Amber: happening now.
    SessionProgress.inProgress =>
      dark
          ? (bg: const Color(0xFF5C4300), fg: const Color(0xFFFFE08A))
          : (bg: const Color(0xFFFFE08A), fg: const Color(0xFF5C4300)),
    // Green: done.
    SessionProgress.completed =>
      dark
          ? (bg: const Color(0xFF1E4D2B), fg: const Color(0xFFB8F0C4))
          : (bg: const Color(0xFFCDEFD5), fg: const Color(0xFF1E4D2B)),
  };
}

IconData progressIcon(SessionProgress p) => switch (p) {
  SessionProgress.notScheduled => Icons.event_busy_outlined,
  SessionProgress.scheduled => Icons.event_outlined,
  SessionProgress.inProgress => Icons.timelapse,
  SessionProgress.completed => Icons.check_circle_outline,
};

/// A small colored label, e.g. "Scheduled" or "Paid". With [dropdown], it
/// has an arrow to show it opens a menu.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.colors,
    this.icon,
    this.dropdown = false,
    this.large = false,
  });

  /// The session's status (Not scheduled · Scheduled · In progress ·
  /// Completed).
  factory StatusPill.progress(
    BuildContext context,
    SessionProgress p, {
    bool dropdown = false,
    bool large = false,
  }) => StatusPill(
    label: p.label,
    colors: progressColors(p, Theme.of(context).colorScheme),
    icon: progressIcon(p),
    dropdown: dropdown,
    large: large,
  );

  /// The session's billing status (Need to bill · Billed · Paid).
  factory StatusPill.billing(
    BuildContext context,
    BillingStatus s, {
    bool dropdown = false,
    bool large = false,
  }) => StatusPill(
    label: s.label,
    colors: billingColors(s, Theme.of(context).colorScheme),
    dropdown: dropdown,
    large: large,
  );

  final String label;
  final ({Color bg, Color fg}) colors;
  final IconData? icon;
  final bool dropdown;

  /// The bigger size, for the top of the details page.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style =
        (large ? theme.textTheme.labelLarge : theme.textTheme.labelMedium)
            ?.copyWith(color: colors.fg);
    return Container(
      padding: EdgeInsets.fromLTRB(
        large ? 10 : 8,
        large ? 3 : 2,
        dropdown ? 4 : (large ? 10 : 8),
        large ? 3 : 2,
      ),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: large ? 16 : 14, color: colors.fg),
            const SizedBox(width: 4),
          ],
          // Wraps rather than cutting off a date on a narrow screen.
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (dropdown)
            Icon(
              Icons.arrow_drop_down,
              size: large ? 24 : 18,
              color: colors.fg,
            ),
        ],
      ),
    );
  }
}

/// One of a client's addresses, as a session table shows it.
typedef SessionPlace = ({String label, String address, String? placeId});

/// What the client's main address is called ("Home", say), or its street
/// when it has no name.
String addressLabelOf(SavedAddress client) {
  final label = client.addressLabel.trim();
  if (label.isNotEmpty) return label;
  final street = client.address.split(',').first.trim();
  return street.isEmpty ? 'No address' : street;
}

/// [stop] of [client]'s (null for the main address) as a table shows it.
SessionPlace placeOfStop(SavedAddress client, ClientLocation? stop) =>
    stop == null
    ? (
        label: addressLabelOf(client),
        address: client.address,
        placeId: client.placeId,
      )
    : (label: stop.label, address: stop.address, placeId: stop.placeId);

/// Where [session] was or is going: the addresses it was booked for, and
/// any other of the client's addresses it went to (a storage unit, say);
/// else their main address.
List<SessionPlace> sessionPlaces(SavedAddress client, ClientJobEntry session) {
  final booked = session.scheduled;
  if (booked != null && booked.stops.isNotEmpty) {
    final stops = client.stopsOf(booked);
    return [
      for (final s in stops) placeOfStop(client, s),
      for (final label in session.places)
        for (final l in client.locations)
          if (l.label == label && !stops.contains(l)) placeOfStop(client, l),
    ];
  }
  final others = [
    for (final label in session.places)
      for (final l in client.locations)
        if (l.label == label)
          (label: l.label, address: l.address, placeId: l.placeId),
  ];
  if (others.isNotEmpty) return others;
  return [
    (
      label: addressLabelOf(client),
      address: client.address,
      placeId: client.placeId,
    ),
  ];
}

/// The names of [places], for a table cell.
String placesLabel(List<SessionPlace> places) =>
    places.map((p) => p.label).join(', ');

/// The full addresses of [places] (a client's), each with buttons to copy
/// it and get directions.
Future<void> showAddressDialog(
  BuildContext context,
  String clientName,
  List<SessionPlace> places,
) => showDialog<void>(
  context: context,
  builder: (dialog) {
    void copy(String address) {
      Clipboard.setData(ClipboardData(text: address));
      Navigator.of(dialog).pop();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Address copied.')));
    }

    void navigate(SessionPlace p) {
      Navigator.of(dialog).pop();
      openClientLink(context, directionsUri(p.address, p.placeId));
    }

    final one = places.length == 1 ? places.single : null;
    return AlertDialog(
      title: Text(one == null ? clientName : '$clientName · ${one.label}'),
      content: one != null
          ? SelectableText(
              one.address.isEmpty ? 'No address saved.' : one.address,
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final p in places)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.label),
                    subtitle: SelectableText(p.address),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          tooltip: 'Copy',
                          onPressed: () => copy(p.address),
                        ),
                        IconButton(
                          icon: const Icon(Icons.directions),
                          tooltip: 'Navigate',
                          onPressed: () => navigate(p),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
      actions: [
        if (one != null && one.address.isNotEmpty)
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy'),
            onPressed: () => copy(one.address),
          ),
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Close'),
        ),
        if (one != null && one.address.isNotEmpty)
          FilledButton.icon(
            icon: const Icon(Icons.directions, size: 18),
            label: const Text('Navigate'),
            onPressed: () => navigate(one),
          ),
      ],
    );
  },
);

/// [stops] (a booking's) in the order of [client]'s addresses, the main
/// one first; empty when that's just the main address.
List<String> orderStops(SavedAddress client, Iterable<String> stops) {
  final picked = stops.toSet();
  final out = [
    if (picked.contains(ScheduledJob.mainStop)) ScheduledJob.mainStop,
    for (final l in client.locations)
      if (picked.contains(l.id)) l.id,
  ];
  return out.length == 1 && out.single == ScheduledJob.mainStop
      ? const []
      : out;
}

/// Checkboxes for which of [client]'s addresses a session goes to: their
/// main address and each other one (a storage unit, say), each with its
/// drive from where travel fees are measured. At least one stays checked.
class StopsPicker extends StatelessWidget {
  const StopsPicker({
    super.key,
    required this.client,
    required this.stops,
    required this.onChanged,
  });

  final SavedAddress client;

  /// As a booking keeps them (empty for just the main address).
  final List<String> stops;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final picked = {
      for (final s in stops)
        if (s == ScheduledJob.mainStop ||
            client.locations.any((l) => l.id == s))
          s,
    };
    if (picked.isEmpty) picked.add(ScheduledJob.mainStop);
    Widget box(String id, ClientLocation? l) {
      final p = placeOfStop(client, l);
      final t = client.travelTo(l);
      final on = picked.contains(id);
      return CheckboxListTile(
        key: Key('stop:${id.isEmpty ? 'main' : id}'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        value: on,
        // The last one checked can't be unchecked.
        onChanged: on && picked.length == 1
            ? null
            : (v) => onChanged(
                orderStops(
                  client,
                  v ?? false ? {...picked, id} : ({...picked}..remove(id)),
                ),
              ),
        title: Text(p.label),
        subtitle: Text(
          [
            if (p.address.isNotEmpty) p.address,
            if (t != null)
              '${t.minutes} min · ${t.miles.toStringAsFixed(1)} mi',
          ].join(' · '),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        box(ScheduledJob.mainStop, null),
        for (final l in client.locations) box(l.id, l),
      ],
    );
  }
}

/// Lets the addresses booking [stops] goes to be changed. Returns the new
/// stops, or null if cancelled.
Future<List<String>?> showStopsDialog(
  BuildContext context,
  SavedAddress client,
  List<String> stops,
) => showDialog<List<String>>(
  context: context,
  builder: (dialog) {
    var picked = stops;
    return StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Addresses'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: StopsPicker(
              client: client,
              stops: picked,
              onChanged: (s) => setState(() => picked = s),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(picked),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  },
);

const _shortWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _shortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Fri, Dec 5".
String shortDay(DateTime d) =>
    '${_shortWeekdays[d.weekday - 1]}, ${_shortMonths[d.month - 1]} ${d.day}';

/// How far off [day] is from [now]: "Today", "Tomorrow", "In 3 days",
/// or null when it's past.
String? daysAway(DateTime day, DateTime now) {
  final d = DateTime(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  return switch (d) {
    < 0 => null,
    0 => 'Today',
    1 => 'Tomorrow',
    _ => 'In $d days',
  };
}

/// When [b] is, for a label: "Today · 9:00 AM", "Tomorrow · 9:00 AM",
/// else "Fri, Dec 5 · 9:00 AM".
String bookingWhen(ScheduledJob b, DateTime now) {
  final away = daysAway(b.start, now);
  final day = away == 'Today' || away == 'Tomorrow' ? away! : shortDay(b.start);
  return '$day · ${formatClock(b.start)}';
}
