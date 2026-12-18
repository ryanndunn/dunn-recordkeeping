import 'team.dart';

/// Hours open for sessions on one weekday, in minutes after midnight.
class OpenHours {
  const OpenHours(this.start, this.end);

  final int start;
  final int end;

  Map<String, dynamic> toJson() => {'start': start, 'end': end};

  factory OpenHours.fromJson(Map<String, dynamic> json) =>
      OpenHours((json['start'] as num).toInt(), (json['end'] as num).toInt());

  @override
  bool operator ==(Object other) =>
      other is OpenHours && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// How sessions are priced and booked. Synced between devices as one
/// setting.
class BusinessSettings {
  const BusinessSettings({
    this.surchargeOn = true,
    this.surchargePerHour = 10,
    this.nightFrom = 17 * 60,
    this.travelOn = true,
    this.travelFrom = defaultTravelFrom,
    this.freeDriveMinutes = 30,
    this.sessionsCalendarId,
    this.openHours = defaultOpenHours,
    this.leaveBufferMinutes = 10,
    this.wrapUpMinutes = 15,
    this.stripeFrom,
    this.team = const [],
  });

  static const defaultTravelFrom = 'Parkville, MD';

  /// Monday to Friday, 9 to 5 (weekday numbers as in [DateTime.weekday]).
  static const defaultOpenHours = {
    DateTime.monday: OpenHours(9 * 60, 17 * 60),
    DateTime.tuesday: OpenHours(9 * 60, 17 * 60),
    DateTime.wednesday: OpenHours(9 * 60, 17 * 60),
    DateTime.thursday: OpenHours(9 * 60, 17 * 60),
    DateTime.friday: OpenHours(9 * 60, 17 * 60),
  };

  /// Charge extra for session time at night and on weekends.
  final bool surchargeOn;
  final double surchargePerHour;

  /// When night starts on weekdays, in minutes after midnight.
  final int nightFrom;

  /// Charge a travel fee for clients far from [travelFrom].
  final bool travelOn;

  /// Where travel fees are measured from (an address Google can find).
  final String travelFrom;

  /// How long a drive from [travelFrom] is free.
  final int freeDriveMinutes;

  /// The Google calendar sessions are put on, if any.
  final String? sessionsCalendarId;

  /// When sessions can be booked, by weekday. A missing day is closed.
  final Map<int, OpenHours> openHours;

  /// Extra time before the drive for the phone's "time to leave" alert.
  final int leaveBufferMinutes;

  /// How long before a session ends the phone says to wrap up.
  final int wrapUpMinutes;

  /// The day Stripe payments are read from (a date, no time). Null: from
  /// January 1 of last year. Set when the app starts being used, so
  /// payments from before then don't wait for sessions that aren't in it.
  final DateTime? stripeFrom;

  /// Who goes to sessions, in order: the first of a session's team drives.
  final List<TeamMember> team;

  BusinessSettings copyWith({
    bool? surchargeOn,
    double? surchargePerHour,
    int? nightFrom,
    bool? travelOn,
    String? travelFrom,
    int? freeDriveMinutes,
    String? sessionsCalendarId,
    bool clearSessionsCalendar = false,
    Map<int, OpenHours>? openHours,
    int? leaveBufferMinutes,
    int? wrapUpMinutes,
    DateTime? stripeFrom,
    bool clearStripeFrom = false,
    List<TeamMember>? team,
  }) => BusinessSettings(
    surchargeOn: surchargeOn ?? this.surchargeOn,
    surchargePerHour: surchargePerHour ?? this.surchargePerHour,
    nightFrom: nightFrom ?? this.nightFrom,
    travelOn: travelOn ?? this.travelOn,
    travelFrom: travelFrom ?? this.travelFrom,
    freeDriveMinutes: freeDriveMinutes ?? this.freeDriveMinutes,
    sessionsCalendarId: clearSessionsCalendar
        ? null
        : (sessionsCalendarId ?? this.sessionsCalendarId),
    openHours: openHours ?? this.openHours,
    leaveBufferMinutes: leaveBufferMinutes ?? this.leaveBufferMinutes,
    wrapUpMinutes: wrapUpMinutes ?? this.wrapUpMinutes,
    stripeFrom: clearStripeFrom ? null : (stripeFrom ?? this.stripeFrom),
    team: team ?? this.team,
  );

  Map<String, dynamic> toJson() => {
    'surchargeOn': surchargeOn,
    'surchargePerHour': surchargePerHour,
    'nightFrom': nightFrom,
    'travelOn': travelOn,
    'travelFrom': travelFrom,
    'freeDriveMinutes': freeDriveMinutes,
    if (sessionsCalendarId != null) 'sessionsCalendarId': sessionsCalendarId,
    'openHours': {
      for (final e in openHours.entries) '${e.key}': e.value.toJson(),
    },
    'leaveBufferMinutes': leaveBufferMinutes,
    'wrapUpMinutes': wrapUpMinutes,
    if (stripeFrom case final d?)
      'stripeFrom':
          '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}',
    if (team.isNotEmpty) 'team': [for (final m in team) m.toJson()],
  };

  factory BusinessSettings.fromJson(Map<String, dynamic> json) {
    const d = BusinessSettings();
    final hours = json['openHours'];
    return BusinessSettings(
      surchargeOn: json['surchargeOn'] as bool? ?? d.surchargeOn,
      surchargePerHour:
          (json['surchargePerHour'] as num?)?.toDouble() ?? d.surchargePerHour,
      nightFrom: (json['nightFrom'] as num?)?.toInt() ?? d.nightFrom,
      travelOn: json['travelOn'] as bool? ?? d.travelOn,
      travelFrom: json['travelFrom'] as String? ?? d.travelFrom,
      freeDriveMinutes:
          (json['freeDriveMinutes'] as num?)?.toInt() ?? d.freeDriveMinutes,
      sessionsCalendarId: json['sessionsCalendarId'] as String?,
      openHours: hours is Map<String, dynamic>
          ? {
              for (final e in hours.entries)
                if (int.tryParse(e.key) case final int day)
                  day: OpenHours.fromJson(e.value as Map<String, dynamic>),
            }
          : d.openHours,
      leaveBufferMinutes:
          (json['leaveBufferMinutes'] as num?)?.toInt() ?? d.leaveBufferMinutes,
      wrapUpMinutes:
          (json['wrapUpMinutes'] as num?)?.toInt() ?? d.wrapUpMinutes,
      stripeFrom: DateTime.tryParse(json['stripeFrom'] as String? ?? ''),
      team: [
        for (final m in json['team'] as List? ?? const [])
          TeamMember.fromJson(m as Map<String, dynamic>),
      ],
    );
  }
}
