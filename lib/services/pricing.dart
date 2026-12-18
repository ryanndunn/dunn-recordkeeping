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

/// The travel fee for a session: [extraMinutes] of driving (see
/// [TravelMeasure.extraMinutes]) at [hourlyRate].
double travelFee(int extraMinutes, double hourlyRate) =>
    cents(extraMinutes * hourlyRate / 60);

/// What a session costs, and why: the time at the hourly rate, the night
/// and weekend surcharge, and the travel fee.
class SessionPrice {
  const SessionPrice({
    required this.time,
    required this.hourlyRate,
    this.nightMinutes = 0,
    this.surchargePerHour = 0,
    this.surchargeOn = true,
    this.extraMinutes = 0,
    this.travelOn = true,
    this.people = 1,
  });

  /// How many people go: every part of the price is charged for each, as
  /// each is working (and driving) for the time.
  final int people;

  /// The time billed.
  final Duration time;
  final double hourlyRate;

  /// Minutes of it at night or on a weekend (whether charged or not).
  final int nightMinutes;
  final double surchargePerHour;

  /// False when the surcharge was taken off this session.
  final bool surchargeOn;

  /// Minutes of driving charged: the average drive there and back, less
  /// the free drive time each way (0 for nearby clients, or when there's
  /// no travel fee for this client).
  final int extraMinutes;

  /// False when the travel fee was taken off this session.
  final bool travelOn;

  double get base => cents(time.inMinutes / 60 * hourlyRate * people);

  /// True if the session is at surcharge times, charged or not.
  bool get hasSurcharge => nightMinutes > 0 && surchargePerHour > 0;

  /// True if the client is far enough for a travel fee, charged or not.
  bool get hasTravelFee => extraMinutes > 0;

  /// The surcharge, if it applies (charged or not).
  double get surchargeAmount =>
      cents(nightMinutes / 60 * surchargePerHour * people);
  double get travelAmount =>
      cents(travelFee(extraMinutes, hourlyRate) * people);

  double get surcharge => hasSurcharge && surchargeOn ? surchargeAmount : 0;
  double get travel => hasTravelFee && travelOn ? travelAmount : 0;

  double get total => cents(base + surcharge + travel);
}
