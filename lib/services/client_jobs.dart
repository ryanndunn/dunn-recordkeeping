import '../models/business_settings.dart';
import '../models/job.dart';
import '../models/place.dart';
import '../models/saved_address.dart';
import '../models/team.dart';
import '../models/trip.dart';
import 'pricing.dart';
import 'start_point.dart';

enum ClientJobState { upcoming, inProgress, completed }

/// Where a session is in happening, shown beside its billing status.
enum SessionProgress {
  notScheduled('Not scheduled'),
  scheduled('Scheduled'),
  inProgress('In progress'),
  completed('Completed');

  const SessionProgress(this.label);
  final String label;
}

/// What a drive was to a client's session.
enum DriveLeg {
  /// To their first address.
  there('There'),

  /// From one of their addresses to another.
  between('Between their addresses'),

  /// To or from another stop while with them (a donation center, say).
  during('During the session'),

  /// Away from their last address.
  back('Back');

  const DriveLeg(this.label);
  final String label;
}

class SessionDrive {
  const SessionDrive(this.leg, this.trip);
  final DriveLeg leg;
  final Trip trip;
}

/// The drives in [drives] (in order) that belong to one client's session,
/// where [isClient] says whether a place is one of their addresses: the
/// drive there, any between their addresses or to other stops while with
/// them, and the drive away from their last address.
List<SessionDrive> clientDrives(
  List<Trip> drives,
  bool Function(Place place) isClient,
) {
  final first = drives.indexWhere((t) => isClient(t.to));
  if (first < 0) return const [];
  final last = drives.lastIndexWhere((t) => isClient(t.from));
  final out = <SessionDrive>[];
  for (var i = first; i <= (last < first ? first : last); i++) {
    final t = drives[i];
    final from = isClient(t.from), to = isClient(t.to);
    final leg = from && to
        ? DriveLeg.between
        : !from && to && i == first
        ? DriveLeg.there
        : from && !to && i == last
        ? DriveLeg.back
        : DriveLeg.during;
    out.add(SessionDrive(leg, t));
  }
  return out;
}

/// One job on a client's page: booked ahead (upcoming), running now, or
/// done. Also used for a bill for extra work ([charge]), so those list,
/// bill and get paid like sessions.
class ClientJobEntry {
  const ClientJobEntry({
    required this.state,
    required this.start,
    this.end,
    this.job,
    this.scheduled,
    this.miles = 0,
    double? driveMiles,
    this.otherClients = const [],
    this.places = const [],
    this.timeTracked = true,
    this.withClient,
    this.drives = const [],
    this.edit,
    this.recorded,
    this.day,
    this.charge,
  }) : driveMiles = driveMiles ?? miles;

  /// A bill for extra work (not a session), if that's what this is.
  final ClientCharge? charge;

  bool get isCharge => charge != null;

  final ClientJobState state;

  /// The booked time, the job's start, or (for trips logged before jobs
  /// were tracked) the day.
  final DateTime start;
  final DateTime? end;

  /// The tracked job, if the phone (or a trip logged by hand) recorded it.
  final Job? job;

  /// The booking, if the job was scheduled.
  final ScheduledJob? scheduled;

  /// Miles driven between clients during the session.
  final double miles;

  /// All the driving for it, including the drive there and back.
  final double driveMiles;

  /// Other clients visited in the same job.
  final List<String> otherClients;

  /// The client's other addresses visited (e.g. "Storage unit").
  final List<String> places;

  /// False for days with trips but no tracked job time.
  final bool timeTracked;

  /// Time at this client's addresses (so far, if running). For sessions
  /// recorded before visits were kept, the whole session.
  final Duration? withClient;

  /// This session's drives, each with what it was to the session.
  final List<SessionDrive> drives;

  /// Corrections made on the details page, if any.
  final SessionEdit? edit;

  /// The session as recorded (or booked), before [edit].
  final ClientJobEntry? recorded;

  /// The day its billing is filed under when it has no booking or
  /// recording (the day of the trips), if not [start]'s.
  final DateTime? day;

  /// Notes added on the details page.
  String get notes => edit?.notes ?? '';

  Duration? get duration => end?.difference(start);

  /// Keys this session's billing may be saved under, the one to save
  /// under first: the booking, the recorded session, or the day.
  List<String> get billingKeys => [
    if (charge != null) charge!.id,
    if (scheduled != null) scheduled!.id,
    if (job != null) job!.id,
    if (scheduled == null && job == null && charge == null)
      'day:${(day ?? start).year}-${(day ?? start).month}-${(day ?? start).day}',
  ];

  /// Time with the client: as corrected, as recorded, else as booked.
  Duration? get time => charge != null
      ? (charge!.minutes == null ? null : Duration(minutes: charge!.minutes!))
      : edit?.time ?? withClient ?? scheduled?.duration;

  /// True if [edit] changes the time billed.
  bool get timeEdited =>
      edit != null &&
      (edit!.time != null || edit!.start != null || edit!.end != null);

  /// This session with [e] applied (the recorded one kept in [recorded]).
  ClientJobEntry withEdit(SessionEdit e) {
    final s = e.start ?? start;
    final f = e.end ?? end;
    final retimed = (e.start != null || e.end != null) && f != null;
    return ClientJobEntry(
      state: state,
      start: s,
      end: f,
      job: job,
      scheduled: scheduled,
      miles: miles,
      driveMiles: e.miles ?? driveMiles,
      otherClients: otherClients,
      places: places,
      timeTracked: timeTracked,
      withClient: retimed && !f.isBefore(s) ? f.difference(s) : withClient,
      drives: drives,
      edit: e,
      recorded: this,
      day: day ?? start,
      charge: charge,
    );
  }

  /// Scheduled, but no trip to the client was recorded that day.
  bool get noTrips => job == null && timeTracked && scheduled != null;

  /// Booked, but with no date yet.
  bool get undated => scheduled?.undated ?? false;

  /// Not scheduled (no date yet), scheduled, in progress or completed. A
  /// bill for extra work is for work done, so completed.
  SessionProgress get progress => undated
      ? SessionProgress.notScheduled
      : switch (state) {
          ClientJobState.upcoming => SessionProgress.scheduled,
          ClientJobState.inProgress => SessionProgress.inProgress,
          ClientJobState.completed => SessionProgress.completed,
        };
}

/// Everything on [client]'s Jobs list. Upcoming soonest first, then the
/// job in progress, then completed newest first. [jobs] come from both
/// devices (matched to the client by their stops); [trips] are this
/// device's, for days before jobs were tracked.
List<ClientJobEntry> clientJobs({
  required SavedAddress client,
  required List<JobSummary> jobs,
  required List<Trip> trips,
  required DateTime now,
}) {
  // The client's addresses: main (no label) and others (labelled).
  final places = <(Place, String?)>[
    (client.toPlace(), null),
    for (final l in client.locations)
      (Place(label: l.label, address: l.address, placeId: l.placeId), l.label),
  ];
  (bool, String?) visitPlace(Place to) {
    for (final (p, label) in places) {
      if (isSamePlace(to, p)) return (true, label);
    }
    return (false, null);
  }

  (bool, String?) visit(Trip t) => visitPlace(t.to);
  bool isClient(Place p) => visitPlace(p).$1;

  final toClient = [
    for (final t in trips)
      if (visit(t).$1) t,
  ];
  final unmatched = [...client.scheduled];
  final covered = <Trip>{};
  final entries = <ClientJobEntry>[];

  ScheduledJob? takeBooking(DateTime day) {
    final b = unmatched
        .where((s) => !s.undated && isSameDay(s.start, day))
        .firstOrNull;
    if (b != null) unmatched.remove(b);
    return b;
  }

  for (final summary in jobs) {
    final job = summary.job;
    final running = job.isActive && isSameDay(job.start, now);
    final end = job.end ?? (running ? now : (job.lastActivity ?? job.start));
    covered.addAll([
      for (final t in toClient)
        if (!t.date.isBefore(job.start) && !t.date.isAfter(end)) t,
    ]);
    final here = [
      for (final p in summary.stops)
        if (visitPlace(p).$1) p,
    ];
    if (here.isEmpty) continue;
    // This client's part: from arriving at their first address to leaving
    // their last.
    final mine = [
      for (final v in job.visits)
        if (v.isTo(client.name)) v,
    ];
    final drives = clientDrives(summary.drives, isClient);
    entries.add(
      ClientJobEntry(
        state: running ? ClientJobState.inProgress : ClientJobState.completed,
        start: mine.isEmpty ? job.start : mine.first.arrived,
        end: running ? null : (mine.isEmpty ? end : mine.last.left ?? end),
        job: job,
        withClient:
            job.timeWith(client.name, now) ??
            (running ? now : end).difference(job.start),
        scheduled: takeBooking(job.start),
        miles: summary.miles,
        // Older app versions shared only the whole session's miles.
        driveMiles: drives.isEmpty ? summary.driveMiles : _total(drives),
        drives: drives,
        otherClients: [
          for (final c in job.clients)
            if (c != client.name && !c.startsWith('${client.name} (')) c,
        ],
        places: {
          for (final p in here)
            if (visitPlace(p).$2 case final String label) label,
        }.toList(),
      ),
    );
  }

  // Trips from before jobs were tracked: one entry per day.
  final byDay = <DateTime, List<Trip>>{};
  for (final t in toClient) {
    if (covered.contains(t)) continue;
    final l = t.date.toLocal();
    (byDay[DateTime(l.year, l.month, l.day)] ??= []).add(t);
  }
  for (final e in byDay.entries) {
    final drives = clientDrives(
      [
        for (final t in trips)
          if (isSameDay(t.date.toLocal(), e.key)) t,
      ]..sort((a, b) => a.date.compareTo(b.date)),
      isClient,
    );
    entries.add(
      ClientJobEntry(
        state: ClientJobState.completed,
        start: e.key,
        drives: drives,
        driveMiles: drives.isEmpty ? null : _total(drives),
        scheduled: takeBooking(e.key),
        miles:
            (e.value.fold<double>(0, (sum, t) => sum + t.miles) * 10).round() /
            10,
        places: {
          for (final t in e.value)
            if (visit(t).$2 case final String label) label,
        }.toList(),
        timeTracked: false,
      ),
    );
  }

  // Bookings with nothing recorded: upcoming from today on (or with no
  // date yet), else past.
  final today = DateTime(now.year, now.month, now.day);
  for (final b in unmatched) {
    entries.add(
      ClientJobEntry(
        state: b.start.isBefore(today) && !b.undated
            ? ClientJobState.completed
            : ClientJobState.upcoming,
        start: b.start,
        scheduled: b,
        places: [
          for (final l in client.stopsOf(b))
            if (l != null) l.label,
        ],
      ),
    );
  }

  // Bills for extra work.
  for (final c in client.charges) {
    entries.add(
      ClientJobEntry(
        state: ClientJobState.completed,
        start: c.date,
        charge: c,
        timeTracked: false,
      ),
    );
  }

  // Corrections and choices made on the details page (or when booked).
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    for (final k in e.billingKeys) {
      final fix = client.sessionEdits[k];
      if (fix != null) {
        entries[i] = e.withEdit(fix);
        break;
      }
    }
  }

  int order(ClientJobEntry e) => e.state.index;
  entries.sort((a, b) {
    final byState = order(a).compareTo(order(b));
    if (byState != 0) return byState;
    // Sessions with no date yet first, to be given one.
    if (a.undated != b.undated) return a.undated ? -1 : 1;
    return a.state == ClientJobState.upcoming
        ? a.start.compareTo(b.start)
        : b.start.compareTo(a.start);
  });
  return entries;
}

/// [client]'s billing record for [e] (need to bill, if none yet).
SessionBilling billingFor(SavedAddress client, ClientJobEntry e) {
  for (final k in e.billingKeys) {
    final b = client.billing[k];
    if (b != null) return b;
  }
  return SessionBilling.unbilled;
}

/// The time [e] bills and when it falls: as corrected on the details
/// page, else as booked, else the time spent with the client. Null if
/// none is known.
({Duration time, DateTime start})? billedTime(ClientJobEntry e) {
  if (e.timeEdited && e.time != null) return (time: e.time!, start: e.start);
  final booked = e.scheduled?.duration;
  if (booked != null && !booked.isNegative) {
    return (time: booked, start: e.scheduled!.start);
  }
  final t = e.withClient;
  return t == null ? null : (time: t, start: e.start);
}

/// How [e] is priced for [client] under [biz]: the billed time at their
/// rate, plus the night and weekend surcharge and the travel fee where
/// they apply (unless taken off the session). Null for a bill for extra
/// work, or if the time isn't known.
SessionPrice? priceOf(
  SavedAddress client,
  ClientJobEntry e,
  BusinessSettings biz,
) {
  if (e.isCharge) return null;
  final t = billedTime(e);
  if (t == null) return null;
  // Charged on the farthest of the addresses it was booked for.
  // Only drives measured from the business address as it is now count.
  final far = client.farthestOf(e.scheduled)?.travel;
  final extra = far != null && far.from == biz.travelFrom
      ? far.extraMinutes
      : 0;
  return SessionPrice(
    time: t.time,
    hourlyRate: client.hourlyRate,
    // With no date yet, it's not known whether it'll be on a weekend.
    nightMinutes: biz.surchargeOn && !e.undated
        ? surchargeMinutes(
            t.start,
            t.start.add(t.time),
            nightFrom: biz.nightFrom,
          )
        : 0,
    surchargePerHour: biz.surchargePerHour,
    surchargeOn: e.edit?.surcharge ?? true,
    extraMinutes: biz.travelOn && !client.noTravelFee ? extra : 0,
    travelOn: e.edit?.travelFee ?? true,
    travelSet: e.edit?.travelAmount,
    extras: e.edit?.extrasTotal ?? 0,
    people: peopleOn(e.scheduled),
  );
}

/// What [e] bills: once paid, what was received; a bill for extra work,
/// its amount; otherwise its price (see [priceOf]). Null if unknown.
double? sessionAmount(
  SavedAddress client,
  ClientJobEntry e,
  BusinessSettings biz,
) {
  final paid = billingFor(client, e);
  if (paid.status == BillingStatus.paid && paid.amount != null) {
    return paid.amount;
  }
  if (e.charge != null) return e.charge!.amount;
  return priceOf(client, e, biz)?.total;
}

/// Who pays for [e]: as picked for it, else the client's default payer.
ClientContact payerOf(SavedAddress client, ClientJobEntry e) =>
    client.payer(e.edit?.payerId);

/// How [e] is to be paid: as picked for it, else how its payer likes to
/// pay (null: not known).
PreferredPayment? payMethodOf(SavedAddress client, ClientJobEntry e) =>
    e.edit?.payWith ?? payerOf(client, e).payment;

/// [e] is to be paid by card through Stripe, or it isn't known how: so a
/// Stripe payment may be matched to it, and its bill carries a link.
bool paysByStripe(SavedAddress client, ClientJobEntry e) {
  final m = payMethodOf(client, e);
  return m == null || m == PreferredPayment.creditCard;
}

/// How far over its booked time a finished session ran, rounded to 5
/// minutes, when that's 10 minutes or more and not yet billed or given.
/// Null otherwise (and when the billed time was corrected by hand).
Duration? overtimeOf(SavedAddress client, ClientJobEntry e) {
  if (e.state != ClientJobState.completed || e.isCharge) return null;
  final booked = e.scheduled?.duration;
  final spent = e.withClient;
  if (booked == null || spent == null || e.job == null) return null;
  if (e.edit?.time != null || (e.edit?.overtimeGiven ?? false)) return null;
  if (client.charges.any((c) => e.billingKeys.contains(c.sessionKey))) {
    return null;
  }
  final over = spent - booked;
  if (over.inMinutes < 10) return null;
  return Duration(minutes: (over.inMinutes / 5).round() * 5);
}

/// A bill for [over] extra time on [e]: the time at [client]'s rate,
/// plus the surcharge for any of it at night or on a weekend.
ClientCharge overtimeCharge({
  required String id,
  required SavedAddress client,
  required ClientJobEntry e,
  required Duration over,
  required BusinessSettings biz,
}) {
  final from = e.scheduled?.end ?? e.start;
  final night = biz.surchargeOn && (e.edit?.surcharge ?? true)
      ? surchargeMinutes(from, from.add(over), nightFrom: biz.nightFrom)
      : 0;
  // Each of the team stayed on.
  final people = peopleOn(e.scheduled);
  final amount = cents(
    (over.inMinutes / 60 * client.hourlyRate +
            night / 60 * biz.surchargePerHour) *
        people,
  );
  final day = e.start;
  return ClientCharge(
    id: id,
    date: DateTime(day.year, day.month, day.day),
    description:
        'Extra time on the ${_mdy(day)} session'
        '${people > 1 ? ' (team of $people)' : ''}',
    amount: amount,
    minutes: over.inMinutes,
    sessionKey: e.billingKeys.first,
  );
}

String _mdy(DateTime d) =>
    '${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}'
    '/${(d.year % 100).toString().padLeft(2, '0')}';

/// [client] with [e]'s billing set to [billing].
SavedAddress withBilling(
  SavedAddress client,
  ClientJobEntry e,
  SessionBilling billing,
) => client.copyWith(
  billing: {
    for (final x in client.billing.entries)
      if (!e.billingKeys.contains(x.key)) x.key: x.value,
    e.billingKeys.first: billing,
  },
);

/// What an upcoming session of [client] still needs before it goes ahead:
/// the policy doc signed, and the session paid for ahead ([status]).
List<String> stillNeeded(SavedAddress client, BillingStatus status) => [
  if (client.policiesSignedOn == null && client.status != ClientStatus.active)
    'policy doc',
  if (status != BillingStatus.paid) 'pre-pay',
];

/// True for an upcoming session within [days] days of [now] that isn't
/// ready (see [stillNeeded]): time to chase it up, or postpone.
bool needsAttention(SessionRow r, DateTime now, {int days = 3}) =>
    r.session.state == ClientJobState.upcoming &&
    !r.session.undated &&
    r.session.start.isBefore(now.add(Duration(days: days))) &&
    stillNeeded(r.client, r.status).isNotEmpty;

/// Upcoming sessions' order: those with no date yet first (to be given
/// one), then soonest first.
int upcomingOrder(SessionRow a, SessionRow b) {
  if (a.session.undated != b.session.undated) {
    return a.session.undated ? -1 : 1;
  }
  return a.session.start.compareTo(b.session.start);
}

/// One session of one client, with where it is in getting paid.
class SessionRow {
  const SessionRow({
    required this.client,
    required this.session,
    required this.billing,
    this.amount,
  });

  final SavedAddress client;
  final ClientJobEntry session;
  final SessionBilling billing;

  /// What it bills (or was paid), if known.
  final double? amount;

  BillingStatus get status => billing.status;

  /// The day it was paid, or else the session's day.
  DateTime get paidDay => billing.paidOn ?? session.start;
}

/// Every session of every client (as on their pages), with its billing:
/// to bill and billed oldest first, paid newest first.
List<SessionRow> allSessions({
  required List<SavedAddress> clients,
  required List<JobSummary> jobs,
  required List<Trip> trips,
  required DateTime now,
  required BusinessSettings biz,
}) {
  final rows = [
    for (final c in clients)
      for (final e in clientJobs(client: c, jobs: jobs, trips: trips, now: now))
        SessionRow(
          client: c,
          session: e,
          billing: billingFor(c, e),
          amount: sessionAmount(c, e, biz),
        ),
  ];
  rows.sort((a, b) {
    if (a.status != b.status) return a.status.index.compareTo(b.status.index);
    final byDate = a.status == BillingStatus.paid
        ? b.paidDay.compareTo(a.paidDay)
        : a.session.start.compareTo(b.session.start);
    return byDate != 0 ? byDate : a.client.name.compareTo(b.client.name);
  });
  return rows;
}

double _total(List<SessionDrive> drives) =>
    (drives.fold<double>(0, (sum, d) => sum + d.trip.miles) * 10).round() / 10;
