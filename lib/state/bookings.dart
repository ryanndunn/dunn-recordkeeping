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
/// pays and how ([payerId], [payWith]), which fees apply ([surcharge],
/// [travelFee], and a
/// travel fee typed in, [travelAmount]) and what was bought for it
/// ([extras]) when [choices]. Time pencilled in with the same ID becomes
/// this session. Then puts it on the sessions calendar and resets the
/// phone's reminders.
Future<void> saveBooking(
  WidgetRef ref, {
  required String clientId,
  required ScheduledJob job,
  bool choices = false,
  String? payerId,
  PreferredPayment? payWith,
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
          // Made from time pencilled in (same ID): no longer pencilled.
          holds: c.holds.any((h) => h.id == job.id)
              ? [
                  for (final h in c.holds)
                    if (h.id != job.id) h,
                ]
              : null,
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
                    payWith: () => payWith,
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

/// Pencils in [hold] for client [clientId] (new, or moved or changed):
/// a time on the calendar, not a session yet.
Future<void> saveHold(
  WidgetRef ref, {
  required String clientId,
  required ScheduledJob hold,
}) async {
  final c = _latest(ref, clientId);
  if (c == null) return;
  await ref
      .read(addressesProvider.notifier)
      .replace(
        c.copyWith(
          holds: [
            for (final h in c.holds)
              if (h.id != hold.id) h,
            hold,
          ]..sort((a, b) => a.start.compareTo(b.start)),
        ),
      );
  ref.read(sessionCalendarProvider.notifier).changed(hold.id).ignore();
}

/// Takes pencilled-in time [holdId] off client [clientId]'s calendar.
Future<void> removeHold(
  WidgetRef ref, {
  required String clientId,
  required String holdId,
}) async {
  final c = _latest(ref, clientId);
  if (c == null) return;
  await ref
      .read(addressesProvider.notifier)
      .replace(
        c.copyWith(
          holds: [
            for (final h in c.holds)
              if (h.id != holdId) h,
          ],
        ),
      );
  ref.read(sessionCalendarProvider.notifier).changed(holdId).ignore();
}

/// The time pencilled in for a client, found by its ID.
({SavedAddress client, ScheduledJob hold})? findHold(
  List<SavedAddress> clients,
  String holdId,
) {
  for (final c in clients) {
    for (final h in c.holds) {
      if (h.id == holdId) return (client: c, hold: h);
    }
  }
  return null;
}
