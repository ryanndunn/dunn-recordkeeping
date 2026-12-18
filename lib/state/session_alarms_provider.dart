import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data' show Int32List, Int64List;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/place.dart';
import '../models/saved_address.dart';
import '../models/team.dart';
import '../services/session_alarms.dart';
import 'providers.dart';

final sessionAlarmsProvider = Provider<SessionAlarms>(SessionAlarms.new);

/// The reminders before alarms rang; removed from the phone.
const _oldChannelId = 'session_reminders';

/// FLAG_INSISTENT: the sound repeats until the alert is stopped, swiped
/// away or tapped.
const _insistent = 4;

/// Time to leave and time to wrap up ring like an alarm: the phone's
/// alarm sound at alarm volume (so it plays when the ringer is silent or
/// on vibrate), repeating until stopped.
final _channel = AndroidNotificationDetails(
  'session_alarms_v1',
  'Session alarms',
  channelDescription:
      'Rings when it\'s time to leave for a session, and before it\'s over',
  importance: Importance.max,
  priority: Priority.max,
  category: AndroidNotificationCategory.alarm,
  playSound: true,
  sound: const UriAndroidNotificationSound(
    'content://settings/system/alarm_alert',
  ),
  audioAttributesUsage: AudioAttributesUsage.alarm,
  enableVibration: true,
  vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800]),
  additionalFlags: Int32List.fromList([_insistent]),
  visibility: NotificationVisibility.public,
  // Stops ringing on its own after 10 minutes, if it isn't stopped.
  timeoutAfter: 10 * 60 * 1000,
  actions: const [
    AndroidNotificationAction('stop', 'Stop', cancelNotification: true),
  ],
);

/// On the phone: reminders for the coming week's sessions (time to leave,
/// and time to wrap up), set again whenever bookings change.
class SessionAlarms {
  SessionAlarms(this._ref);

  final Ref _ref;
  static const _scheduledKey = 'alarms_scheduled_v1';
  static const _drivesKey = 'drive_minutes_v1';
  bool _busy = false;
  bool _again = false;

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  AndroidFlutterLocalNotificationsPlugin? _android(
    FlutterLocalNotificationsPlugin p,
  ) => p
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  Future<FlutterLocalNotificationsPlugin> _plugin() async {
    final p = FlutterLocalNotificationsPlugin();
    await p.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
      ),
    );
    return p;
  }

  /// Whether reminders can come at the exact minute (null off the phone).
  Future<bool?> exactAllowed() async {
    if (!_supported) return null;
    return _android(await _plugin())?.canScheduleExactNotifications();
  }

  /// Opens Android's "Alarms & reminders" setting for the app.
  Future<void> askExact() async {
    if (!_supported) return;
    await _android(await _plugin())?.requestExactAlarmsPermission();
    await reschedule();
  }

  /// Rings a session alarm in 5 seconds (now, if alarms can't be set on
  /// the minute), to hear what it sounds like. Returns whether it waits.
  Future<bool> test() async {
    if (!_supported) return false;
    final plugin = await _plugin();
    final android = _android(plugin);
    await android?.deleteNotificationChannel(channelId: _oldChannelId);
    const title = 'Time to leave for your session';
    const body = 'This is a test of the session alarm. Tap Stop to end it.';
    final details = NotificationDetails(android: _channel);
    if (!(await android?.canScheduleExactNotifications() ?? false)) {
      await plugin.show(
        id: _testId,
        title: title,
        body: body,
        notificationDetails: details,
      );
      return false;
    }
    await plugin.zonedSchedule(
      id: _testId,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.now(tz.UTC).add(const Duration(seconds: 5)),
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );
    return true;
  }

  static const _testId = 999999;

  /// Whether this phone rings for sessions.
  bool get enabled => _ref.read(localStoreProvider).sessionAlarmsOn;

  /// Turns this phone's session alarms on or off (only here).
  Future<void> setEnabled(bool on) async {
    await _ref.read(localStoreProvider).setSessionAlarmsOn(on);
    await reschedule();
  }

  Map<String, int> _drives() {
    final raw = _ref.read(localStoreProvider).recordsRaw(_drivesKey);
    if (raw == null) return {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries)
          e.key: (e.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  static String _pair(Place a, Place b) => '${a.address}|${b.address}';

  /// Sets the reminders for the coming week again.
  Future<void> reschedule() async {
    if (!_supported) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        await _reschedule();
      } while (_again);
    } catch (_) {
      // Tried again on the next change.
    } finally {
      _busy = false;
    }
  }

  Future<void> _reschedule() async {
    final store = _ref.read(localStoreProvider);
    final clients = _ref.read(addressesProvider);
    final settings = _ref.read(settingsProvider);
    final biz = settings.business;
    final now = _ref.read(clockProvider)();
    // Turned off on this phone: none set (and any set before cancelled).
    final on = store.sessionAlarmsOn;
    final me = store.teamMemberId;
    bool goes(ScheduledJob b) => goesTo(b, me);

    // Drive times not known yet, measured once and kept.
    final drives = _drives();
    final measurer = _ref.read(routeMeasurerProvider);
    final ahead = on
        ? [
            for (final cb in bookingsAhead(clients, now))
              if (goes(cb.$2)) cb,
          ]
        : const <(SavedAddress, ScheduledJob)>[];
    var measured = false;
    for (final (c, b) in ahead) {
      final from = driveStart(c, b, ahead, settings.home);
      if (from == null || measurer == null) continue;
      final key = _pair(from, c.placeOf(b));
      if (drives.containsKey(key)) continue;
      try {
        drives[key] = (await measurer.measure(from, c.placeOf(b))).minutes;
        measured = true;
      } catch (_) {
        // Offline: no "time to leave" for it this time.
      }
    }
    if (measured) await store.setRecordsRaw(_drivesKey, jsonEncode(drives));

    final alarms = !on
        ? const <SessionAlarm>[]
        : sessionAlarms(
            clients: clients,
            now: now,
            home: settings.home,
            driveMinutes: (a, b) => drives[_pair(a, b)],
            bufferMinutes: biz.leaveBufferMinutes,
            wrapUpMinutes: biz.wrapUpMinutes,
            goes: goes,
          );

    final plugin = await _plugin();
    final android = _android(plugin);
    await android?.deleteNotificationChannel(channelId: _oldChannelId);
    final exact = await android?.canScheduleExactNotifications() ?? false;
    final before = _scheduled();
    for (final id in before) {
      await plugin.cancel(id: id);
    }
    for (final a in alarms) {
      await plugin.zonedSchedule(
        id: a.id,
        title: a.title,
        body: a.body,
        scheduledDate: tz.TZDateTime.from(a.at.toUtc(), tz.UTC),
        notificationDetails: NotificationDetails(android: _channel),
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    await store.setRecordsRaw(
      _scheduledKey,
      jsonEncode([for (final a in alarms) a.id]),
    );
  }

  List<int> _scheduled() {
    final raw = _ref.read(localStoreProvider).recordsRaw(_scheduledKey);
    if (raw == null) return const [];
    try {
      return [for (final id in jsonDecode(raw) as List) (id as num).toInt()];
    } catch (_) {
      return const [];
    }
  }
}
