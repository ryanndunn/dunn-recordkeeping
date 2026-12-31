import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/app_settings.dart';
import '../../services/jobs.dart' show formatClock;
import '../../state/calendar_provider.dart';
import '../../state/providers.dart';
import '../../state/session_alarms_provider.dart';
import '../calendar/calendar_screen.dart' show pickSessionsCalendar;
import '../clients/client_status.dart' show formatDollars;
import '../../widgets/place_dialog.dart';

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "5:00 PM" for [minutes] after midnight.
String clockOf(int minutes) =>
    formatClock(DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60));

/// "Mon–Fri 9:00 AM – 5:00 PM, Sat 10:00 AM – 2:00 PM": open hours, with
/// days in a row that share hours put together.
String describeOpenHours(Map<int, OpenHours> hours) {
  if (hours.isEmpty) return 'No days open';
  final parts = <String>[];
  var day = 1;
  while (day <= 7) {
    final h = hours[day];
    if (h == null) {
      day++;
      continue;
    }
    var last = day;
    while (last < 7 && hours[last + 1] == h) {
      last++;
    }
    final days = last == day
        ? _dayNames[day - 1]
        : '${_dayNames[day - 1]}–${_dayNames[last - 1]}';
    parts.add('$days ${clockOf(h.start)} – ${clockOf(h.end)}');
    day = last + 1;
  }
  return parts.join(', ');
}

/// Settings for pricing (night and weekend surcharge, travel fee) and
/// booking (the sessions calendar, open hours and the phone's reminders).
/// Synced between devices.
class BusinessSettingsSection extends ConsumerWidget {
  const BusinessSettingsSection({super.key, required this.section});

  /// Builds a section heading.
  final Widget Function(String title) section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final biz = ref.watch(settingsProvider.select((s) => s.business));
    final calendars = ref.watch(calendarProvider.select((s) => s.calendars));
    Future<void> set(BusinessSettings b) =>
        ref.read(settingsProvider.notifier).setBusiness(b);
    final calendarName = biz.sessionsCalendarId == null
        ? null
        : calendars
                  .where((c) => c.id == biz.sessionsCalendarId)
                  .firstOrNull
                  ?.name ??
              'Picked (connect Google Calendar to see its name)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section('Business'),
        ListTile(
          key: const Key('businessAddress'),
          leading: Icon(
            biz.address == null || biz.address!.isVerified
                ? Icons.storefront_outlined
                : Icons.warning_amber_outlined,
          ),
          title: const Text('Business address'),
          subtitle: Text(
            biz.address == null
                ? 'Not set. Travel fees are measured from it.'
                : biz.address!.isVerified
                ? biz.address!.address
                : '${biz.address!.address}\nNot verified. Tap to pick it '
                      'from Google Maps.',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final input = await showPlaceDialog(
              context,
              title: 'Business address',
              initialName: biz.address?.label ?? 'Business',
              initialPlace: biz.address,
              nameHint: 'e.g. Office',
            );
            if (input == null) return;
            await set(biz.copyWith(address: input.place.relabel(input.name)));
          },
        ),
        ListTile(
          key: const Key('venmoHandle'),
          leading: const Icon(Icons.account_balance_wallet_outlined),
          title: const Text('Venmo'),
          subtitle: Text(
            biz.venmo.isEmpty
                ? 'Not set. Bills paid by Venmo say where to send it.'
                : biz.venmoHandle,
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final v = await _askText(
              context,
              title: 'Venmo handle',
              initial: biz.venmo,
              hint: '@Your-Business',
            );
            if (v != null) await set(biz.copyWith(venmo: v));
          },
        ),
        ListTile(
          key: const Key('venmoFeeRate'),
          leading: const Icon(Icons.percent),
          title: const Text('Venmo fee'),
          subtitle: Text(
            '${biz.venmoFeeText} per payment, paid by the business (not '
            'the client). Counted as a payment fee expense.',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final pct = await _askNumber(
              context,
              title: 'Venmo fee: percent of each payment',
              initial: biz.venmoFeePercent,
              suffix: '%',
              decimals: true,
            );
            if (pct == null || !context.mounted) return;
            final fixed = await _askNumber(
              context,
              title: 'Venmo fee: plus per payment',
              initial: biz.venmoFeeFixed,
              prefix: '\$ ',
              decimals: true,
            );
            if (fixed == null) return;
            await set(biz.copyWith(venmoFeePercent: pct, venmoFeeFixed: fixed));
          },
        ),
        ListTile(
          key: const Key('zelleTo'),
          leading: const Icon(Icons.account_balance_outlined),
          title: const Text('Zelle'),
          subtitle: Text(
            biz.zelle.isEmpty
                ? 'Not set. Bills paid by Zelle say where to send it.'
                : biz.zelle,
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final v = await _askText(
              context,
              title: 'Zelle email or phone',
              initial: biz.zelle,
              hint: 'name@example.com or 410-555-0100',
            );
            if (v != null) await set(biz.copyWith(zelle: v));
          },
        ),
        section('Pricing'),
        SwitchListTile(
          secondary: const Icon(Icons.nightlight_outlined),
          title: const Text('Night & weekend surcharge'),
          subtitle: Text(
            '${formatDollars(biz.surchargePerHour)}/hour for time after '
            '${clockOf(biz.nightFrom)} on weekdays and all day on weekends. '
            'Can be removed from any session.',
          ),
          isThreeLine: true,
          value: biz.surchargeOn,
          onChanged: (on) => set(biz.copyWith(surchargeOn: on)),
        ),
        if (biz.surchargeOn) ...[
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(72, 0, 16, 0),
            title: const Text('Surcharge per hour'),
            trailing: Text(formatDollars(biz.surchargePerHour)),
            onTap: () async {
              final v = await _askNumber(
                context,
                title: 'Surcharge per hour',
                initial: biz.surchargePerHour,
                prefix: '\$ ',
                decimals: true,
              );
              if (v != null) await set(biz.copyWith(surchargePerHour: v));
            },
          ),
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(72, 0, 16, 0),
            title: const Text('Night starts at'),
            trailing: Text(clockOf(biz.nightFrom)),
            onTap: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(
                  hour: biz.nightFrom ~/ 60,
                  minute: biz.nightFrom % 60,
                ),
              );
              if (t != null) {
                await set(biz.copyWith(nightFrom: t.hour * 60 + t.minute));
              }
            },
          ),
        ],
        SwitchListTile(
          secondary: const Icon(Icons.directions_car_outlined),
          title: const Text('Travel fee'),
          subtitle: Text(
            'Past a ${biz.freeDriveMinutes}-minute drive from the business '
            'address, each extra minute of driving is billed at the '
            'client\'s rate, each way. Can be changed on any session not '
            'billed yet, or turned off for a client.',
          ),
          isThreeLine: true,
          value: biz.travelOn,
          onChanged: (on) => set(biz.copyWith(travelOn: on)),
        ),
        if (biz.travelOn) ...[
          if (biz.address == null)
            const Padding(
              padding: EdgeInsets.fromLTRB(72, 0, 16, 8),
              child: Text(
                'Set the business address above first: drives are measured '
                'from it.',
              ),
            ),
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(72, 0, 16, 0),
            title: const Text('Free drive time'),
            trailing: Text('${biz.freeDriveMinutes} min'),
            onTap: () async {
              final v = await _askNumber(
                context,
                title: 'Free drive time',
                initial: biz.freeDriveMinutes.toDouble(),
                suffix: 'minutes',
              );
              if (v != null) {
                await set(biz.copyWith(freeDriveMinutes: v.round()));
              }
            },
          ),
          if (ref.watch(apiKeyProvider) == null)
            const Padding(
              padding: EdgeInsets.fromLTRB(72, 0, 16, 8),
              child: Text(
                'Drives are measured with Google Maps, so add the API key '
                'below first.',
              ),
            ),
        ],
        section('Booking'),
        ListTile(
          leading: const Icon(Icons.event_available_outlined),
          title: const Text('Put sessions on'),
          subtitle: Text(
            calendarName ??
                'Not picked. Sessions go on this Google calendar when '
                    'they\'re added, moved or cancelled.',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final cal = ref.read(calendarProvider);
            if (cal.calendars.isEmpty) {
              await ref.read(calendarProvider.notifier).connect();
            }
            if (context.mounted) await pickSessionsCalendar(context, ref);
          },
        ),
        ListTile(
          leading: const Icon(Icons.schedule_outlined),
          title: const Text('Open hours'),
          subtitle: Text(
            '${describeOpenHours(biz.openHours)}. The Calendar shades '
            'open time that isn\'t taken.',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final hours = await showDialog<Map<int, OpenHours>>(
              context: context,
              builder: (_) => _OpenHoursDialog(hours: biz.openHours),
            );
            if (hours != null) await set(biz.copyWith(openHours: hours));
          },
        ),
        ListTile(
          leading: const Icon(Icons.alarm_outlined),
          title: const Text('Time to leave'),
          subtitle: Text(
            'The phone says when to leave: the drive time plus '
            '${biz.leaveBufferMinutes} min.',
          ),
          trailing: Text('${biz.leaveBufferMinutes} min'),
          onTap: () async {
            final v = await _askNumber(
              context,
              title: 'Extra time before the drive',
              initial: biz.leaveBufferMinutes.toDouble(),
              suffix: 'minutes',
            );
            if (v != null) {
              await set(biz.copyWith(leaveBufferMinutes: v.round()));
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: const Text('Wrap up'),
          subtitle: Text(
            'The phone says to wrap up ${biz.wrapUpMinutes} min before a '
            'session ends.',
          ),
          trailing: Text('${biz.wrapUpMinutes} min'),
          onTap: () async {
            final v = await _askNumber(
              context,
              title: 'Wrap up before the end',
              initial: biz.wrapUpMinutes.toDouble(),
              suffix: 'minutes',
            );
            if (v != null) await set(biz.copyWith(wrapUpMinutes: v.round()));
          },
        ),
        if (Theme.of(context).platform == TargetPlatform.android)
          const _ExactAlarmsTile(),
      ],
    );
  }
}

/// On the phone: how session alarms ring, a test, and whether they ring
/// on the minute, with a button to allow it when they don't.
class _ExactAlarmsTile extends ConsumerStatefulWidget {
  const _ExactAlarmsTile();

  @override
  ConsumerState<_ExactAlarmsTile> createState() => _ExactAlarmsTileState();
}

class _ExactAlarmsTileState extends ConsumerState<_ExactAlarmsTile> {
  bool? _exact;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final exact = await ref.read(sessionAlarmsProvider).exactAllowed();
    if (mounted) setState(() => _exact = exact);
  }

  @override
  Widget build(BuildContext context) {
    final exact = _exact;
    if (exact == null) return const SizedBox.shrink();
    final alarms = ref.read(sessionAlarmsProvider);
    final on = alarms.enabled;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('sessionAlarmsOn'),
          secondary: Icon(on ? Icons.alarm_on_outlined : Icons.alarm_off),
          title: const Text('Session alarms on this phone'),
          subtitle: Text(
            on
                ? 'Time to leave and time to wrap up ring with your alarm '
                      'sound, even on silent, until you tap Stop.'
                : 'Off on this phone. Turn on for the phone that goes to '
                      'sessions; other phones aren\'t changed.',
          ),
          value: on,
          onChanged: (v) async {
            await alarms.setEnabled(v);
            if (mounted) setState(() {});
          },
        ),
        if (on)
          ListTile(
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            title: Text(
              exact
                  ? 'They ring on the minute.'
                  : 'Not allowed on the minute, so they can ring a few '
                        'minutes late. Tap to allow "Alarms & reminders".',
              style: exact ? null : TextStyle(color: scheme.error),
            ),
            trailing: TextButton(
              onPressed: () async {
                final waits = await alarms.test();
                if (waits && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Test alarm in 5 seconds. Lock the phone to try it.',
                      ),
                    ),
                  );
                }
              },
              child: const Text('Test'),
            ),
            onTap: exact
                ? null
                : () async {
                    await alarms.askExact();
                    await _check();
                  },
          ),
      ],
    );
  }
}

Future<double?> _askNumber(
  BuildContext context, {
  required String title,
  required double initial,
  String? prefix,
  String? suffix,
  bool decimals = false,
}) async {
  final text = await _askText(
    context,
    title: title,
    initial: decimals
        ? (initial == initial.roundToDouble()
              ? initial.toStringAsFixed(0)
              : initial.toStringAsFixed(2))
        : initial.round().toString(),
    prefix: prefix,
    suffix: suffix,
    number: decimals ? 2 : 1,
  );
  if (text == null) return null;
  final v = double.tryParse(text);
  return v == null || v < 0 ? null : v;
}

/// [number]: 0 for text, 1 for whole numbers, 2 for decimals.
Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String initial,
  String? hint,
  String? prefix,
  String? suffix,
  int number = 0,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: number == 0
            ? TextInputType.text
            : TextInputType.numberWithOptions(decimal: number == 2),
        inputFormatters: number == 0
            ? null
            : [
                FilteringTextInputFormatter.allow(
                  RegExp(number == 2 ? r'[0-9.]' : r'[0-9]'),
                ),
              ],
        decoration: InputDecoration(
          hintText: hint,
          prefixText: prefix,
          suffixText: suffix,
        ),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// Open hours for each weekday: open or closed, and from when to when.
class _OpenHoursDialog extends StatefulWidget {
  const _OpenHoursDialog({required this.hours});

  final Map<int, OpenHours> hours;

  @override
  State<_OpenHoursDialog> createState() => _OpenHoursDialogState();
}

class _OpenHoursDialogState extends State<_OpenHoursDialog> {
  late final Map<int, OpenHours> _hours = {...widget.hours};

  /// The hours a day gets when it's opened: the last open day's.
  OpenHours get _usual =>
      _hours.values.firstOrNull ?? const OpenHours(9 * 60, 17 * 60);

  Future<void> _pick(int day, {required bool start}) async {
    final h = _hours[day]!;
    final m = start ? h.start : h.end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
    );
    if (t == null) return;
    final v = t.hour * 60 + t.minute;
    setState(
      () => _hours[day] = start ? OpenHours(v, h.end) : OpenHours(h.start, v),
    );
  }

  bool get _valid => _hours.values.every((h) => h.end > h.start);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Open hours'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var day = 1; day <= 7; day++)
                Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        dense: true,
                        title: Text(_dayNames[day - 1]),
                        value: _hours.containsKey(day),
                        onChanged: (on) => setState(() {
                          if (on ?? false) {
                            _hours[day] = _usual;
                          } else {
                            _hours.remove(day);
                          }
                        }),
                      ),
                    ),
                    if (_hours[day] case final h?)
                      // Shrinks a little rather than running off a narrow
                      // phone.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () => _pick(day, start: true),
                                child: Text(clockOf(h.start)),
                              ),
                              const Text('–'),
                              TextButton(
                                onPressed: () => _pick(day, start: false),
                                child: Text(clockOf(h.end)),
                              ),
                              if (h.end <= h.start)
                                Icon(
                                  Icons.error_outline,
                                  size: 18,
                                  color: theme.colorScheme.error,
                                ),
                            ],
                          ),
                        ),
                      )
                    else
                      Text(
                        'Closed',
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.pop(context, {
                  for (final d in [1, 2, 3, 4, 5, 6, 7]) d: ?_hours[d],
                })
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
