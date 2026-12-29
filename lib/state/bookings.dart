import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/saved_address.dart';
import 'providers.dart';
import 'session_alarms_provider.dart';
import 'session_calendar.dart';

SavedAddress? _latest(WidgetRef ref, String clientId) =>
    ref.read(addressesProvider).where((c) => c.id == clientId).firstOrNull;

/// [edits] with [key]'s entry set to [next] (removed if empty).
Map<String, SessionEdit> _withEdit(
  Map<String, SessionEdit> edits,
  String key,
  SessionEdit next,
) => {
  for (final e in edits.entries)
    if (e.key != key) e.key: e.value,
  if (!next.isEmpty) key: next,
};

/// Saves booking [job] for client [clientId] (new, or changed), with who
/// pays and which fees apply ([payerId], [surcharge], [travelFee], and a
/// travel fee typed in, [travelAmount]) and what was bought for it
/// ([extras]) when [choices]. Then puts it on the sessions calendar and
/// resets the phone's reminders.
Future<void> saveBooking(
  WidgetRef ref, {
  required String clientId,
  required ScheduledJob job,
  bool choices = false,
  String? payerId,
  bool? surcharge,
  bool? travelFee,
  double? travelAmount,
  List<SessionExtra> extras = const [],
}) async {
  final c = _latest(ref, clientId);
  if (c == null) return;
  final old = c.sessionEdits[job.id] ?? const SessionEdit();
  await ref
      .read(addressesProvider.notifier)
      .replace(
        c.copyWith(
          scheduled: [
            for (final s in c.scheduled)
              if (s.id != job.id) s,
            job,
          ]..sort((a, b) => a.start.compareTo(b.start)),
          sessionEdits: choices
              ? _withEdit(
                  c.sessionEdits,
                  job.id,
                  old.withChoices(
                    payerId: payerId,
                    surcharge: surcharge,
                    travelFee: travelFee,
                    travelAmount: () => travelAmount,
                    extras: extras,
                  ),
                )
              : null,
        ),
      );
  await _afterChange(ref, job.id);
}

/// Cancels booking [bookingId]: it, its billing and its choices go, and it
/// comes off the calendar.
Future<void> cancelBooking(
  WidgetRef ref, {
  required String clientId,
  required String bookingId,
}) async {
  final c = _latest(ref, clientId);
  if (c == null) return;
  await ref
      .read(addressesProvider.notifier)
      .replace(
        c.copyWith(
          scheduled: [
            for (final s in c.scheduled)
              if (s.id != bookingId) s,
          ],
          billing: {
            for (final e in c.billing.entries)
              if (e.key != bookingId) e.key: e.value,
          },
          sessionEdits: {
            for (final e in c.sessionEdits.entries)
              if (e.key != bookingId) e.key: e.value,
          },
        ),
      );
  await _afterChange(ref, bookingId);
}

Future<void> _afterChange(WidgetRef ref, String bookingId) async {
  // Neither may hold up the screen (both wait on the network).
  ref.read(sessionCalendarProvider.notifier).changed(bookingId).ignore();
  ref.read(sessionAlarmsProvider).reschedule().ignore();
}
