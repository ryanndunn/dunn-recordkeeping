/// Rounds dollars to the cent.
double cents(double dollars) => (dollars * 100).round() / 100;

/// Minutes of [start]–[end] that are at night (weekdays from [nightFrom]
/// minutes after midnight until midnight) or on a weekend.
int surchargeMinutes(DateTime start, DateTime end, {required int nightFrom}) {
  var total = 0;
  var day = DateTime(start.year, start.month, start.day);
  while (day.isBefore(end)) {
    final next = DateTime(day.year, day.month, day.day + 1);
    final weekend = day.weekday >= DateTime.saturday;
    final from = weekend
        ? day
        : DateTime(day.year, day.month, day.day, 0, nightFrom);
    final a = start.isAfter(from) ? start : from;
    final b = end.isBefore(next) ? end : next;
    if (b.isAfter(a)) total += b.difference(a).inMinutes;
    day = next;
  }
  return total;
}

/// The travel fee for a session: each mile past the free drive time is a
/// minute of work at [hourlyRate], each way.
double travelFee(double extraMiles, double hourlyRate) =>
    cents(extraMiles * 2 * hourlyRate / 60);

/// One step of a Google route: how far, and how long without traffic.
typedef RouteStep = ({double meters, int seconds});

/// Miles of [steps] driven after [limitSeconds] into the drive (0 if the
/// drive is shorter), counting a step that crosses the limit by the share
/// of it after the limit.
double milesPast(List<RouteStep> steps, int limitSeconds) {
  var elapsed = 0;
  var meters = 0.0;
  for (final s in steps) {
    if (elapsed >= limitSeconds) {
      meters += s.meters;
    } else if (elapsed + s.seconds > limitSeconds) {
      final after = (elapsed + s.seconds - limitSeconds) / s.seconds;
      meters += s.meters * after;
    }
    elapsed += s.seconds;
  }
  return (meters / 1609.344 * 10).round() / 10;
}

/// What a session costs, and why: the time at the hourly rate, the night
/// and weekend surcharge, and the travel fee.
class SessionPrice {
  const SessionPrice({
    required this.time,
    required this.hourlyRate,
    this.nightMinutes = 0,
    this.surchargePerHour = 0,
    this.surchargeOn = true,
    this.extraMiles = 0,
    this.travelOn = true,
  });

  /// The time billed.
  final Duration time;
  final double hourlyRate;

  /// Minutes of it at night or on a weekend (whether charged or not).
  final int nightMinutes;
  final double surchargePerHour;

  /// False when the surcharge was taken off this session.
  final bool surchargeOn;

  /// Miles each way past the free drive time (0 for nearby clients, or
  /// when there's no travel fee for this client).
  final double extraMiles;

  /// False when the travel fee was taken off this session.
  final bool travelOn;

  double get base => cents(time.inMinutes / 60 * hourlyRate);

  /// True if the session is at surcharge times, charged or not.
  bool get hasSurcharge => nightMinutes > 0 && surchargePerHour > 0;

  /// True if the client is far enough for a travel fee, charged or not.
  bool get hasTravelFee => extraMiles > 0;

  /// The surcharge, if it applies (charged or not).
  double get surchargeAmount => cents(nightMinutes / 60 * surchargePerHour);
  double get travelAmount => travelFee(extraMiles, hourlyRate);

  double get surcharge => hasSurcharge && surchargeOn ? surchargeAmount : 0;
  double get travel => hasTravelFee && travelOn ? travelAmount : 0;

  double get total => cents(base + surcharge + travel);
}
