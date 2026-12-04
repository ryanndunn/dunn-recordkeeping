import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/place.dart';
import '../services/session_alarms.dart';
import 'providers.dart';

final sessionAlarmsProvider = Provider<SessionAlarms>(SessionAlarms.new);

const _channel = AndroidNotificationDetails(
  'session_reminders',
  'Session reminders',
  channelDescription: 'Time to leave for a session, and time to wrap up',
  importance: Importance.high,
  priority: Priority.high,
  category: AndroidNotificationCategory.reminder,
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

    // Drive times not known yet, measured once and kept.
    final drives = _drives();
    final measurer = _ref.read(routeMeasurerProvider);
    final ahead = bookingsAhead(clients, now);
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

    final alarms = sessionAlarms(
      clients: clients,
      now: now,
      home: settings.home,
      driveMinutes: (a, b) => drives[_pair(a, b)],
      bufferMinutes: biz.leaveBufferMinutes,
      wrapUpMinutes: biz.wrapUpMinutes,
    );

    final plugin = await _plugin();
    final android = _android(plugin);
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
        notificationDetails: const NotificationDetails(android: _channel),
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
