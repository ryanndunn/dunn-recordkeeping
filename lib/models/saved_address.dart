import 'billing.dart';
import 'place.dart';

export 'billing.dart';

/// Every address of every client you still work with (see
/// [SavedAddress.stops]). Archived clients are left out, so going there
/// isn't treated as a client visit.
List<SavedAddress> clientStops(List<SavedAddress> clients) => [
  for (final c in clients)
    if (c.status != ClientStatus.archived) ...c.stops,
];

/// Where a client is in getting started: a free consultation first
/// (booked, then held), then the policies document, which makes them
/// active.
enum ClientStatus {
  newClient('New', 'New'),
  consultation('Pending consultation', 'Consultation'),
  consultationScheduled('Consultation scheduled', 'Scheduled'),
  policyDoc('Pending policy doc', 'Policy doc'),
  active('Active', 'Active'),
  archived('Archived', 'Archived');

  const ClientStatus(this.label, this.shortLabel);

  final String label;

  /// For the list filter.
  final String shortLabel;
}

/// A session booked with a client: day, start and end time. The booked
/// time is what's billed (see [billFor]).
class ScheduledJob {
  const ScheduledJob({
    required this.id,
    required this.start,
    this.end,
    this.notes = '',
    this.undated = false,
    this.stops = const [],
    this.team = const [],
    this.droveSeparately = false,
  });

  final String id;

  /// The IDs of the team members going (see [TeamMember]). Empty for a
  /// session booked before teams, or with no team set up: priced for one
  /// person.
  final List<String> team;

  /// The team drove separately, so every phone on it records its drive
  /// (otherwise only the driver's does).
  final bool droveSeparately;

  /// The client's addresses the session goes to, in order: [mainStop] for
  /// their main address, else the ID of one of [SavedAddress.locations].
  /// Empty means just the main address.
  final List<String> stops;

  /// How [stops] lists the client's main address.
  static const mainStop = '';

  /// When the session is booked to start and end (local time). [end] is
  /// null for sessions booked before end times existed. For an [undated]
  /// session, only the times of day (and so its length) mean anything.
  final DateTime start;
  final DateTime? end;
  final String notes;

  /// Planned, but with no date yet (added without one, or postponed): not
  /// on the calendar, no reminders, until a date is picked.
  final bool undated;

  /// The booked length, if it has an end time.
  Duration? get duration => end?.difference(start);

  /// What the session bills at [hourlyRate], or null without an end time.
  double? billFor(double hourlyRate) {
    final d = duration;
    if (d == null || d.isNegative) return null;
    return (d.inMinutes / 60 * hourlyRate * 100).round() / 100;
  }

  ScheduledJob copyWith({
    DateTime? start,
    DateTime? end,
    String? notes,
    bool? undated,
    List<String>? stops,
    List<String>? team,
    bool? droveSeparately,
  }) => ScheduledJob(
    id: id,
    start: start ?? this.start,
    end: end ?? this.end,
    notes: notes ?? this.notes,
    undated: undated ?? this.undated,
    stops: stops ?? this.stops,
    team: team ?? this.team,
    droveSeparately: droveSeparately ?? this.droveSeparately,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    // Local wall-clock time, so both devices show the same time.
    'start': _localIso(start),
    if (end != null) 'end': _localIso(end!),
    if (notes.isNotEmpty) 'notes': notes,
    if (undated) 'undated': true,
    if (stops.isNotEmpty) 'stops': stops,
    if (team.isNotEmpty) 'team': team,
    if (droveSeparately) 'apart': true,
  };

  factory ScheduledJob.fromJson(Map<String, dynamic> json) => ScheduledJob(
    id: json['id'] as String,
    start: DateTime.parse(json['start'] as String),
    end: json['end'] == null ? null : DateTime.parse(json['end'] as String),
    notes: json['notes'] as String? ?? '',
    undated: json['undated'] as bool? ?? false,
    stops: [
      for (final s in json['stops'] as List? ?? const []) s as String,
      // Briefly, a booking had one other address.
      if (json['locationId'] case final String id) id,
    ],
    team: [for (final id in json['team'] as List? ?? const []) id as String],
    droveSeparately: json['apart'] as bool? ?? false,
  );
}

/// One of a client's other addresses (second home, storage unit, …),
/// always picked from Google Maps.
/// How near a client's map pin counts as being there, in meters: most
/// places, and big properties (schools, campuses, parks).
const normalSiteMeters = 150.0;
const largeSiteMeters = 300.0;

/// Something bought for a session and billed with it (bins, labels, a
/// dumpster), at what it cost.
class SessionExtra {
  const SessionExtra({
    required this.id,
    required this.description,
    required this.amount,
  });

  final String id;
  final String description;

  /// In dollars.
  final double amount;

  Map<String, dynamic> toJson() => {
    'id': id,
    'description': description,
    'amount': amount,
  };

  factory SessionExtra.fromJson(Map<String, dynamic> json) => SessionExtra(
    id: json['id'] as String,
    description: json['description'] as String? ?? '',
    amount: (json['amount'] as num?)?.toDouble() ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      other is SessionExtra &&
      other.id == id &&
      other.description == description &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(id, description, amount);
}

/// Corrections and choices for one session, made on its details page (or
/// when it's added). Null fields keep what was recorded (or booked), or
/// the usual: the default payer, and fees charged when they apply.
class SessionEdit {
  const SessionEdit({
    this.start,
    this.end,
    this.time,
    this.miles,
    this.notes = '',
    this.payerId,
    this.payWith,
    this.surcharge,
    this.travelFee,
    this.travelAmount,
    this.overtimeGiven = false,
    this.extras = const [],
  });

  /// When the session with the client started and ended.
  final DateTime? start;
  final DateTime? end;

  /// The time to bill.
  final Duration? time;

  /// All the driving for it.
  final double? miles;
  final String notes;

  /// Who pays for it (a contact ID, [SavedAddress.primaryContactId] for
  /// the client), if not the client's default payer.
  final String? payerId;

  /// How it's to be paid, if not the way the payer likes to pay.
  final PreferredPayment? payWith;

  /// False: no night and weekend surcharge, though it's at those times.
  final bool? surcharge;

  /// False: no travel fee, though the client is far away.
  final bool? travelFee;

  /// The travel fee for the whole session, typed in instead of the one
  /// worked out from the drive (0: none). Null: as worked out.
  final double? travelAmount;

  /// It ran past its booked time and the extra time was given free.
  final bool overtimeGiven;

  /// Things bought for it, billed with it.
  final List<SessionExtra> extras;

  /// What [extras] come to.
  double get extrasTotal => extras.fold(0, (s, x) => s + x.amount);

  bool get isEmpty =>
      start == null &&
      end == null &&
      time == null &&
      miles == null &&
      notes.isEmpty &&
      payerId == null &&
      payWith == null &&
      surcharge == null &&
      travelFee == null &&
      travelAmount == null &&
      !overtimeGiven &&
      extras.isEmpty;

  /// The same, with these payer and fee choices.
  SessionEdit withChoices({
    required String? payerId,
    required bool? surcharge,
    required bool? travelFee,
    double? Function()? travelAmount,
    bool? overtimeGiven,
    List<SessionExtra>? extras,
    PreferredPayment? Function()? payWith,
  }) => SessionEdit(
    start: start,
    end: end,
    time: time,
    miles: miles,
    notes: notes,
    payerId: payerId,
    payWith: payWith == null ? this.payWith : payWith(),
    surcharge: surcharge,
    travelFee: travelFee,
    travelAmount: travelAmount == null ? this.travelAmount : travelAmount(),
    overtimeGiven: overtimeGiven ?? this.overtimeGiven,
    extras: extras ?? this.extras,
  );

  /// The same, with [extras].
  SessionEdit withExtras(List<SessionExtra> extras) => withChoices(
    payerId: payerId,
    surcharge: surcharge,
    travelFee: travelFee,
    extras: extras,
  );

  Map<String, dynamic> toJson() => {
    if (start != null) 'start': start!.toIso8601String(),
    if (end != null) 'end': end!.toIso8601String(),
    if (time != null) 'minutes': time!.inMinutes,
    if (miles != null) 'miles': miles,
    if (notes.isNotEmpty) 'notes': notes,
    if (payerId != null) 'payer': payerId,
    if (payWith != null) 'payWith': payWith!.name,
    if (surcharge != null) 'surcharge': surcharge,
    if (travelFee != null) 'travelFee': travelFee,
    if (travelAmount != null) 'travelAmount': travelAmount,
    if (overtimeGiven) 'overtimeGiven': true,
    if (extras.isNotEmpty) 'extras': [for (final x in extras) x.toJson()],
  };

  factory SessionEdit.fromJson(Map<String, dynamic> json) => SessionEdit(
    start: json['start'] == null
        ? null
        : DateTime.parse(json['start'] as String),
    end: json['end'] == null ? null : DateTime.parse(json['end'] as String),
    time: json['minutes'] == null
        ? null
        : Duration(minutes: (json['minutes'] as num).toInt()),
    miles: (json['miles'] as num?)?.toDouble(),
    notes: json['notes'] as String? ?? '',
    payerId: json['payer'] as String?,
    payWith: PreferredPayment.byName(json['payWith']),
    surcharge: json['surcharge'] as bool?,
    travelFee: json['travelFee'] as bool?,
    travelAmount: (json['travelAmount'] as num?)?.toDouble(),
    overtimeGiven: json['overtimeGiven'] as bool? ?? false,
    extras: [
      for (final x in json['extras'] as List? ?? const [])
        SessionExtra.fromJson(x as Map<String, dynamic>),
    ],
  );

  @override
  bool operator ==(Object other) =>
      other is SessionEdit &&
      other.start == start &&
      other.end == end &&
      other.time == time &&
      other.miles == miles &&
      other.notes == notes &&
      other.payerId == payerId &&
      other.payWith == payWith &&
      other.surcharge == surcharge &&
      other.travelFee == travelFee &&
      other.travelAmount == travelAmount &&
      other.overtimeGiven == overtimeGiven &&
      _sameList(other.extras, extras);

  @override
  int get hashCode => Object.hash(
    start,
    end,
    time,
    miles,
    notes,
    payerId,
    payWith,
    surcharge,
    travelFee,
    travelAmount,
    overtimeGiven,
    Object.hashAll(extras),
  );
}

bool _sameList<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A bill for work outside a session (looking into something for the
/// client, say), or for extra time when a session ran over.
class ClientCharge {
  const ClientCharge({
    required this.id,
    required this.date,
    required this.description,
    required this.amount,
    this.minutes,
    this.sessionKey,
  });

  final String id;

  /// The day of the work (a calendar date).
  final DateTime date;

  /// What it was for, e.g. "Researched storage units".
  final String description;

  /// What it bills, worked out when it was added (time × rate, or a set
  /// amount), so a later rate change doesn't alter it.
  final double amount;

  /// The time spent, if it was billed by time.
  final int? minutes;

  /// For extra time on a session: that session's key (see
  /// `ClientJobEntry.billingKeys`).
  final String? sessionKey;

  ClientCharge copyWith({
    DateTime? date,
    String? description,
    double? amount,
    int? minutes,
    bool clearMinutes = false,
  }) => ClientCharge(
    id: id,
    date: date ?? this.date,
    description: description ?? this.description,
    amount: amount ?? this.amount,
    minutes: clearMinutes ? null : (minutes ?? this.minutes),
    sessionKey: sessionKey,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'date': _dateOnly(date),
    'description': description,
    'amount': amount,
    if (minutes != null) 'minutes': minutes,
    if (sessionKey != null) 'session': sessionKey,
  };

  factory ClientCharge.fromJson(Map<String, dynamic> json) => ClientCharge(
    id: json['id'] as String,
    date: _parseDate(json['date'] as String),
    description: json['description'] as String? ?? '',
    amount: (json['amount'] as num?)?.toDouble() ?? 0,
    minutes: (json['minutes'] as num?)?.toInt(),
    sessionKey: json['session'] as String?,
  );
}

/// The drive to one of a client's addresses from where travel fees are
/// measured (the business address), as Google maps it.
class TravelMeasure {
  const TravelMeasure({
    required this.from,
    required this.to,
    required this.minutes,
    required this.miles,
    required this.backMinutes,
    required this.freeMinutes,
  });

  /// The addresses measured between, to tell when it needs measuring
  /// again.
  final String from;
  final String to;

  /// The drive there, in minutes, and how far it is.
  final int minutes;
  final double miles;

  /// The drive back, in minutes. Null if measured before drives back
  /// were (it's measured again).
  final int? backMinutes;

  /// The free drive time it was measured with.
  final int freeMinutes;

  /// The average of the drives there and back.
  double get averageMinutes => (minutes + (backMinutes ?? minutes)) / 2;

  /// Minutes of driving charged for a session: the average drive less the
  /// free drive time, each way (0 if within it).
  int get extraMinutes {
    final each = averageMinutes - freeMinutes;
    return each <= 0 ? 0 : (each * 2).round();
  }

  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'minutes': minutes,
    'miles': miles,
    if (backMinutes != null) 'back': backMinutes,
    'free': freeMinutes,
  };

  factory TravelMeasure.fromJson(Map<String, dynamic> json) => TravelMeasure(
    from: json['from'] as String? ?? '',
    to: json['to'] as String? ?? '',
    minutes: (json['minutes'] as num?)?.toInt() ?? 0,
    miles: (json['miles'] as num?)?.toDouble() ?? 0,
    backMinutes: (json['back'] as num?)?.toInt(),
    freeMinutes: (json['free'] as num?)?.toInt() ?? 0,
  );
}

class ClientLocation {
  const ClientLocation({
    required this.id,
    required this.label,
    required this.address,
    this.placeId,
    this.lat,
    this.lng,
    this.large = false,
    this.travel,
  });

  final String id;

  /// The drive here from where travel fees are measured, once Google has
  /// measured it.
  final TravelMeasure? travel;

  /// A big property (a school, campus or park): the phone counts you as
  /// there anywhere within [largeSiteMeters] of its map pin, not just
  /// near it.
  final bool large;

  /// What this place is to the client, e.g. "Storage unit".
  final String label;
  final String address;
  final String? placeId;
  final double? lat;
  final double? lng;

  ClientLocation copyWith({
    String? label,
    Place? place,
    bool? large,
    TravelMeasure? travel,
  }) => ClientLocation(
    id: id,
    label: label ?? this.label,
    address: place?.address ?? address,
    placeId: place == null ? placeId : place.placeId,
    lat: place == null ? lat : place.lat,
    lng: place == null ? lng : place.lng,
    large: large ?? this.large,
    travel: travel ?? this.travel,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'address': address,
    if (placeId != null) 'placeId': placeId,
    if (lat != null) 'lat': lat,
    if (lng != null) 'lng': lng,
    if (large) 'large': true,
    if (travel != null) 'travel': travel!.toJson(),
  };

  factory ClientLocation.fromJson(Map<String, dynamic> json) => ClientLocation(
    id: json['id'] as String,
    label: json['label'] as String? ?? '',
    address: json['address'] as String,
    placeId: json['placeId'] as String?,
    lat: (json['lat'] as num?)?.toDouble(),
    lng: (json['lng'] as num?)?.toDouble(),
    large: json['large'] as bool? ?? false,
    travel: json['travel'] is Map<String, dynamic>
        ? TravelMeasure.fromJson(json['travel'] as Map<String, dynamic>)
        : null,
  );
}

/// Someone else to reach about a client (and who may pay): a spouse,
/// an adult child, a property manager, …
class ClientContact {
  const ClientContact({
    required this.id,
    required this.name,
    this.phone = '',
    this.email = '',
    this.label = '',
    this.signsPolicies = false,
    this.pays = false,
    this.payment,
    this.taxReceipt,
    this.photos,
  });

  final String id;
  final String name;
  final String phone;
  final String email;

  /// Who they are to the client, e.g. "Spouse" or "Pays". May be empty.
  final String label;

  /// They need to sign the policies form before the client is signed.
  final bool signsPolicies;

  /// They pay for sessions (some or all).
  final bool pays;

  /// How they like to pay, if they pay and it's known.
  final PreferredPayment? payment;

  /// They need receipts for their taxes: yes, no, or null (not marked).
  /// Filled in from the policies form they sign.
  final bool? taxReceipt;

  /// They allow photos of their space to be taken and posted (website,
  /// social media, …): yes, no, or null (not marked). Filled in from the
  /// policies form they sign.
  final bool? photos;

  /// "Venmo · tax receipt", or "" if nothing's known.
  String get paysHow => [
    if (payment != null) payment!.label,
    if (taxReceipt == true) 'tax receipt',
  ].join(' · ');

  ClientContact copyWith({
    String? name,
    String? phone,
    String? email,
    String? label,
    bool? signsPolicies,
    bool? pays,
    PreferredPayment? payment,
    bool clearPayment = false,
    bool? taxReceipt,
    bool clearTaxReceipt = false,
    bool? photos,
    bool clearPhotos = false,
  }) => ClientContact(
    id: id,
    name: name ?? this.name,
    phone: phone ?? this.phone,
    email: email ?? this.email,
    label: label ?? this.label,
    signsPolicies: signsPolicies ?? this.signsPolicies,
    pays: pays ?? this.pays,
    payment: clearPayment ? null : (payment ?? this.payment),
    taxReceipt: clearTaxReceipt ? null : (taxReceipt ?? this.taxReceipt),
    photos: clearPhotos ? null : (photos ?? this.photos),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (phone.isNotEmpty) 'phone': phone,
    if (email.isNotEmpty) 'email': email,
    if (label.isNotEmpty) 'label': label,
    if (signsPolicies) 'signsPolicies': true,
    if (pays) 'pays': true,
    if (payment != null) 'payment': payment!.name,
    if (taxReceipt != null) 'taxReceipt': taxReceipt,
    if (photos != null) 'photos': photos,
  };

  factory ClientContact.fromJson(Map<String, dynamic> json) => ClientContact(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    phone: json['phone'] as String? ?? '',
    email: json['email'] as String? ?? '',
    label: json['label'] as String? ?? '',
    signsPolicies: json['signsPolicies'] as bool? ?? false,
    pays: json['pays'] as bool? ?? false,
    payment: PreferredPayment.byName(json['payment']),
    taxReceipt: json['taxReceipt'] as bool?,
    photos: json['photos'] as bool?,
  );
}

/// A client: who they are, how to reach them, and where appointments are.
/// Logging a trip to a client's address is a single tap, and arriving there
/// logs the trip automatically.
class SavedAddress {
  const SavedAddress({
    required this.id,
    required this.name,
    required this.address,
    this.email = '',
    this.phone = '',
    this.placeId,
    this.lat,
    this.lng,
    this.addressLabel = '',
    this.largeSite = false,
    this.locations = const [],
    this.contacts = const [],
    this.contactName = '',
    this.contactLabel = '',
    this.primarySigns = true,
    this.primaryPays = true,
    this.primaryPayment,
    this.primaryTaxReceipt,
    this.primaryPhotos,
    this.billing = const {},
    this.sessionEdits = const {},
    this.charges = const [],
    this.hourlyRate = defaultHourlyRate,
    this.travel,
    this.noTravelFee = false,
    this.policiesSignedOn,
    this.consultationOn,
    this.consultationAt,
    this.storedStatus,
    this.scheduled = const [],
    this.holds = const [],
    this.notes = '',
    this.updatedAt,
  });

  /// Rate for new clients (and clients saved before rates existed).
  static const defaultHourlyRate = 75.0;

  final String id;
  final String name;

  /// The main address.
  final String address;

  /// Optional contact details. Empty when not given.
  final String email;
  final String phone;

  final String? placeId;
  final double? lat;
  final double? lng;

  /// What the first address is (e.g. "Home"); may be empty.
  final String addressLabel;

  /// The first address is a big property (see [ClientLocation.large]).
  final bool largeSite;

  /// The client's other addresses. All addresses are equal in the app;
  /// the first one is kept in [address] for trips and older data.
  final List<ClientLocation> locations;

  /// Other people to reach about the client (and who may pay).
  final List<ClientContact> contacts;

  /// The main contact's name: the person you deal with, e.g. the owner
  /// when the client is a business. Empty: the client's [name] (a client
  /// who is a person, or one saved before contacts had their own names).
  final String contactName;

  /// The main contact's name, as shown and matched.
  String get primaryName => contactName.isEmpty ? name : contactName;

  /// The label on the client's own contact details (empty: "Primary").
  final String contactLabel;

  /// The client themself needs to sign the policies form (usually; not
  /// when, say, a family member signs for them).
  final bool primarySigns;

  /// The client themself pays (usually; not when, say, an adult child
  /// pays for a parent).
  final bool primaryPays;

  /// How the client likes to pay, whether they need tax receipts and
  /// whether photos may be posted (see [ClientContact]).
  final PreferredPayment? primaryPayment;
  final bool? primaryTaxReceipt;
  final bool? primaryPhotos;

  /// Who needs to sign the policies form: contact IDs, and null for the
  /// client themself.
  Set<String?> get policySigners => {
    if (primarySigns) null,
    for (final c in contacts)
      if (c.signsPolicies) c.id,
  };

  /// The client themself, as the first contact (ID [primaryContactId]).
  ClientContact get primaryContact => ClientContact(
    id: primaryContactId,
    signsPolicies: primarySigns,
    name: primaryName,
    phone: phone,
    email: email,
    label: contactLabel,
    pays: primaryPays,
    payment: primaryPayment,
    taxReceipt: primaryTaxReceipt,
    photos: primaryPhotos,
  );

  /// The same, with contact [contactId]'s (null or [primaryContactId]:
  /// the client's own) tax receipt and photo choices set.
  SavedAddress withChoicesOf(
    String? contactId, {
    required bool? taxReceipt,
    required bool? photos,
  }) => contactId == null || contactId == primaryContactId
      ? copyWith(
          primaryTaxReceipt: taxReceipt,
          clearPrimaryTaxReceipt: taxReceipt == null,
          primaryPhotos: photos,
          clearPrimaryPhotos: photos == null,
        )
      : copyWith(
          contacts: [
            for (final c in contacts)
              c.id == contactId
                  ? c.copyWith(
                      taxReceipt: taxReceipt,
                      clearTaxReceipt: taxReceipt == null,
                      photos: photos,
                      clearPhotos: photos == null,
                    )
                  : c,
          ],
        );

  static const primaryContactId = 'primary';

  /// The client, then their other contacts.
  List<ClientContact> get everyone => [primaryContact, ...contacts];

  /// Everyone who pays.
  List<ClientContact> get payers => [
    for (final p in everyone)
      if (p.pays) p,
  ];

  /// Who pays for a session unless another payer is picked: the first who
  /// pays, else the client.
  ClientContact get defaultPayer => payers.firstOrNull ?? primaryContact;

  /// The contact with [id] (null: [defaultPayer]), or [defaultPayer] if
  /// they've been removed.
  ClientContact payer(String? id) =>
      everyone.where((p) => p.id == id).firstOrNull ?? defaultPayer;

  /// Billing status of each session, by session key (see
  /// `ClientJobEntry.billingKeys`).
  final Map<String, SessionBilling> billing;

  /// Corrections to sessions, by session key (like [billing]).
  final Map<String, SessionEdit> sessionEdits;

  /// Bills for extra work, and for extra time on sessions.
  final List<ClientCharge> charges;

  /// What this client pays per hour, in dollars.
  final double hourlyRate;

  /// The drive from where travel fees are measured, once Google has
  /// measured it.
  final TravelMeasure? travel;

  /// No travel fee for this client, however far away they are.
  final bool noTravelFee;

  /// The day the client signed the policies document (a calendar date,
  /// no time). Null until they sign.
  final DateTime? policiesSignedOn;

  /// The day of the free consultation (a calendar date), once done.
  final DateTime? consultationOn;

  /// When the consultation is booked for (local time), if it was seen on
  /// the calendar.
  final DateTime? consultationAt;

  /// The status as set in the app. Null for clients saved before the
  /// five statuses existed (see [status]).
  final ClientStatus? storedStatus;

  /// Jobs booked with this client, soonest first.
  final List<ScheduledJob> scheduled;

  /// Times pencilled in for them on the calendar, not confirmed yet (just
  /// a day, times and notes), soonest first. Not sessions: nothing is
  /// billed or reminded for them until one is made a session.
  final List<ScheduledJob> holds;

  /// Free-form notes about the client.
  final String notes;

  /// Where the client is: as set, or for older clients, active if they
  /// signed the policies and waiting on the policy doc if not.
  ClientStatus get status =>
      storedStatus ??
      (policiesSignedOn != null ? ClientStatus.active : ClientStatus.policyDoc);

  bool get isActive => status == ClientStatus.active;

  /// When this client was last added or edited, for syncing between
  /// devices. Null for clients saved before syncing existed.
  final DateTime? updatedAt;

  /// True when the address was picked from Google Maps.
  bool get isVerified => placeId != null;

  Place toPlace() => Place(
    label: name,
    address: address,
    placeId: placeId,
    lat: lat,
    lng: lng,
  );

  /// The addresses booking [b] goes to, in order: null for the main
  /// address, else the other address. Stops whose address was removed
  /// are left out; with none left, it's the main address.
  List<ClientLocation?> stopsOf(ScheduledJob b) {
    final out = <ClientLocation?>[
      for (final id in b.stops)
        if (id == ScheduledJob.mainStop)
          null
        else if (locations.where((l) => l.id == id).firstOrNull
            case final ClientLocation l)
          l,
    ];
    return out.isEmpty ? const [null] : out;
  }

  /// [stop] (from [stopsOf]) as a place to drive to.
  Place placeAt(ClientLocation? stop) => stop == null
      ? toPlace()
      : Place(
          label: '$name (${stop.label})',
          address: stop.address,
          placeId: stop.placeId,
          lat: stop.lat,
          lng: stop.lng,
        );

  /// Where booking [b] starts: its first address.
  Place placeOf(ScheduledJob b) => placeAt(stopsOf(b).first);

  /// Where booking [b] ends: its last address.
  Place lastPlaceOf(ScheduledJob b) => placeAt(stopsOf(b).last);

  /// The drive from where travel fees are measured to [stop], if measured
  /// for its current address.
  TravelMeasure? travelTo(ClientLocation? stop) {
    final t = stop == null ? travel : stop.travel;
    final to = stop == null ? address : stop.address;
    return t != null && t.to == to ? t : null;
  }

  /// The drive to the farthest of booking [b]'s addresses (by miles from
  /// where travel fees are measured), which its travel fee is charged on.
  /// Null when none of them is measured yet.
  ({ClientLocation? stop, TravelMeasure travel})? farthestOf(ScheduledJob? b) {
    ({ClientLocation? stop, TravelMeasure travel})? best;
    for (final stop in b == null ? const [null] : stopsOf(b)) {
      final t = travelTo(stop) ?? (stop == null ? travel : null);
      if (t == null) continue;
      if (best == null ||
          t.extraMinutes > best.travel.extraMinutes ||
          (t.extraMinutes == best.travel.extraMinutes &&
              t.miles > best.travel.miles)) {
        best = (stop: stop, travel: t);
      }
    }
    return best;
  }

  /// Every place this client is visited, each as its own entry so trip
  /// search, matching and automatic trips treat them all alike: the main
  /// address (with the client's ID and name), then each other address
  /// (ID "clientId/locationId", named "Client (Label)").
  List<SavedAddress> get stops => [
    this,
    for (final l in locations)
      SavedAddress(
        id: '$id/${l.id}',
        name:
            '$name (${l.label.isEmpty ? l.address.split(',').first : l.label})',
        address: l.address,
        placeId: l.placeId,
        lat: l.lat,
        lng: l.lng,
        largeSite: l.large,
      ),
  ];

  /// Every address as a [ClientLocation], the first one (kept in
  /// [address]) with ID [mainAddressId].
  List<ClientLocation> get allAddresses => [
    ClientLocation(
      id: mainAddressId,
      label: addressLabel,
      address: address,
      placeId: placeId,
      lat: lat,
      lng: lng,
      large: largeSite,
    ),
    ...locations,
  ];

  static const mainAddressId = 'main';

  /// This client with [addresses] (at least one) as their addresses, the
  /// first becoming the one trips and older app versions use.
  SavedAddress withAddresses(List<ClientLocation> addresses) {
    final first = addresses.first;
    return SavedAddress(
      id: id,
      name: name,
      address: first.address,
      email: email,
      phone: phone,
      placeId: first.placeId,
      lat: first.lat,
      lng: first.lng,
      addressLabel: first.label,
      largeSite: first.large,
      locations: addresses.skip(1).toList(),
      contacts: contacts,
      contactName: contactName,
      contactLabel: contactLabel,
      primarySigns: primarySigns,
      primaryPays: primaryPays,
      primaryPayment: primaryPayment,
      primaryTaxReceipt: primaryTaxReceipt,
      primaryPhotos: primaryPhotos,
      billing: billing,
      sessionEdits: sessionEdits,
      charges: charges,
      hourlyRate: hourlyRate,
      // Measured again for the new main address.
      travel: travel,
      noTravelFee: noTravelFee,
      policiesSignedOn: policiesSignedOn,
      consultationOn: consultationOn,
      consultationAt: consultationAt,
      storedStatus: storedStatus,
      scheduled: scheduled,
      holds: holds,
      notes: notes,
      updatedAt: updatedAt,
    );
  }

  SavedAddress copyWith({
    String? name,
    String? address,
    String? email,
    String? phone,
    String? placeId,
    double? lat,
    double? lng,
    String? addressLabel,
    bool? largeSite,
    List<ClientLocation>? locations,
    List<ClientContact>? contacts,
    String? contactName,
    String? contactLabel,
    bool? primarySigns,
    bool? primaryPays,
    PreferredPayment? primaryPayment,
    bool clearPrimaryPayment = false,
    bool? primaryTaxReceipt,
    bool clearPrimaryTaxReceipt = false,
    bool? primaryPhotos,
    bool clearPrimaryPhotos = false,
    Map<String, SessionBilling>? billing,
    Map<String, SessionEdit>? sessionEdits,
    List<ClientCharge>? charges,
    double? hourlyRate,
    TravelMeasure? travel,
    bool? noTravelFee,
    DateTime? policiesSignedOn,
    bool clearPoliciesSigned = false,
    DateTime? consultationOn,
    bool clearConsultation = false,
    DateTime? consultationAt,
    bool clearConsultationAt = false,
    ClientStatus? status,
    List<ScheduledJob>? scheduled,
    List<ScheduledJob>? holds,
    String? notes,
    DateTime? updatedAt,
  }) => SavedAddress(
    id: id,
    name: name ?? this.name,
    address: address ?? this.address,
    email: email ?? this.email,
    phone: phone ?? this.phone,
    placeId: placeId ?? this.placeId,
    lat: lat ?? this.lat,
    lng: lng ?? this.lng,
    addressLabel: addressLabel ?? this.addressLabel,
    largeSite: largeSite ?? this.largeSite,
    locations: locations ?? this.locations,
    contacts: contacts ?? this.contacts,
    contactName: contactName ?? this.contactName,
    contactLabel: contactLabel ?? this.contactLabel,
    primarySigns: primarySigns ?? this.primarySigns,
    primaryPays: primaryPays ?? this.primaryPays,
    primaryPayment: clearPrimaryPayment
        ? null
        : (primaryPayment ?? this.primaryPayment),
    primaryTaxReceipt: clearPrimaryTaxReceipt
        ? null
        : (primaryTaxReceipt ?? this.primaryTaxReceipt),
    primaryPhotos: clearPrimaryPhotos
        ? null
        : (primaryPhotos ?? this.primaryPhotos),
    billing: billing ?? this.billing,
    sessionEdits: sessionEdits ?? this.sessionEdits,
    charges: charges ?? this.charges,
    hourlyRate: hourlyRate ?? this.hourlyRate,
    travel: travel ?? this.travel,
    noTravelFee: noTravelFee ?? this.noTravelFee,
    policiesSignedOn: clearPoliciesSigned
        ? null
        : policiesSignedOn ?? this.policiesSignedOn,
    consultationOn: clearConsultation
        ? null
        : consultationOn ?? this.consultationOn,
    consultationAt: clearConsultationAt
        ? null
        : consultationAt ?? this.consultationAt,
    storedStatus: status ?? storedStatus,
    scheduled: scheduled ?? this.scheduled,
    holds: holds ?? this.holds,
    notes: notes ?? this.notes,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// [withTime] false leaves out [updatedAt] (the sync file keeps it
  /// alongside instead).
  Map<String, dynamic> toJson({bool withTime = true}) => {
    'id': id,
    'name': name,
    'address': address,
    if (email.isNotEmpty) 'email': email,
    if (phone.isNotEmpty) 'phone': phone,
    if (placeId != null) 'placeId': placeId,
    if (lat != null) 'lat': lat,
    if (lng != null) 'lng': lng,
    if (addressLabel.isNotEmpty) 'addressLabel': addressLabel,
    if (largeSite) 'largeSite': true,
    if (locations.isNotEmpty)
      'locations': [for (final l in locations) l.toJson()],
    if (contacts.isNotEmpty) 'contacts': [for (final c in contacts) c.toJson()],
    if (contactName.isNotEmpty) 'contactName': contactName,
    if (contactLabel.isNotEmpty) 'contactLabel': contactLabel,
    if (!primarySigns) 'primarySigns': false,
    if (!primaryPays) 'primaryPays': false,
    if (primaryPayment != null) 'primaryPayment': primaryPayment!.name,
    if (primaryTaxReceipt != null) 'primaryTaxReceipt': primaryTaxReceipt,
    if (primaryPhotos != null) 'primaryPhotos': primaryPhotos,
    if (billing.isNotEmpty)
      'billing': {for (final e in billing.entries) e.key: e.value.toJson()},
    if (sessionEdits.isNotEmpty)
      'sessionEdits': {
        for (final e in sessionEdits.entries) e.key: e.value.toJson(),
      },
    if (charges.isNotEmpty) 'charges': [for (final c in charges) c.toJson()],
    if (travel != null) 'travel': travel!.toJson(),
    if (noTravelFee) 'noTravelFee': true,
    // Left out at the default, so clients saved before rates existed
    // sync unchanged.
    if (hourlyRate != defaultHourlyRate) 'hourlyRate': hourlyRate,
    if (policiesSignedOn != null)
      'policiesSignedOn': _dateOnly(policiesSignedOn!),
    if (consultationOn != null) 'consultationOn': _dateOnly(consultationOn!),
    if (consultationAt != null) 'consultationAt': _localIso(consultationAt!),
    // Left out for older clients until changed, so they sync unchanged.
    if (storedStatus != null) 'status': storedStatus!.name,
    if (scheduled.isNotEmpty)
      'scheduled': [for (final j in scheduled) j.toJson()],
    if (holds.isNotEmpty) 'holds': [for (final j in holds) j.toJson()],
    if (notes.isNotEmpty) 'notes': notes,
    if (withTime && updatedAt != null)
      'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  factory SavedAddress.fromJson(Map<String, dynamic> json) => SavedAddress(
    id: json['id'] as String,
    name: json['name'] as String,
    address: json['address'] as String,
    email: json['email'] as String? ?? '',
    phone: json['phone'] as String? ?? '',
    placeId: json['placeId'] as String?,
    lat: (json['lat'] as num?)?.toDouble(),
    lng: (json['lng'] as num?)?.toDouble(),
    addressLabel: json['addressLabel'] as String? ?? '',
    largeSite: json['largeSite'] as bool? ?? false,
    locations: [
      for (final l in (json['locations'] as List?) ?? const [])
        ClientLocation.fromJson(l as Map<String, dynamic>),
    ],
    contacts: [
      for (final c in (json['contacts'] as List?) ?? const [])
        ClientContact.fromJson(c as Map<String, dynamic>),
    ],
    contactName: json['contactName'] as String? ?? '',
    contactLabel: json['contactLabel'] as String? ?? '',
    primarySigns: json['primarySigns'] as bool? ?? true,
    primaryPays: json['primaryPays'] as bool? ?? true,
    primaryPayment: PreferredPayment.byName(json['primaryPayment']),
    primaryTaxReceipt: json['primaryTaxReceipt'] as bool?,
    primaryPhotos: json['primaryPhotos'] as bool?,
    billing: {
      for (final e
          in ((json['billing'] as Map<String, dynamic>?) ?? const {}).entries)
        e.key: SessionBilling.fromJson(e.value as Map<String, dynamic>),
    },
    sessionEdits: {
      for (final e
          in ((json['sessionEdits'] as Map<String, dynamic>?) ?? const {})
              .entries)
        e.key: SessionEdit.fromJson(e.value as Map<String, dynamic>),
    },
    charges: [
      for (final c in (json['charges'] as List?) ?? const [])
        ClientCharge.fromJson(c as Map<String, dynamic>),
    ],
    hourlyRate: (json['hourlyRate'] as num?)?.toDouble() ?? defaultHourlyRate,
    travel: json['travel'] is Map<String, dynamic>
        ? TravelMeasure.fromJson(json['travel'] as Map<String, dynamic>)
        : null,
    noTravelFee: json['noTravelFee'] as bool? ?? false,
    policiesSignedOn: json['policiesSignedOn'] == null
        ? null
        : _parseDate(json['policiesSignedOn'] as String),
    consultationOn: json['consultationOn'] == null
        ? null
        : _parseDate(json['consultationOn'] as String),
    consultationAt: json['consultationAt'] == null
        ? null
        : DateTime.parse(json['consultationAt'] as String),
    storedStatus: ClientStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull,
    scheduled: [
      for (final j in (json['scheduled'] as List?) ?? const [])
        ScheduledJob.fromJson(j as Map<String, dynamic>),
    ]..sort((a, b) => a.start.compareTo(b.start)),
    holds: [
      for (final j in (json['holds'] as List?) ?? const [])
        ScheduledJob.fromJson(j as Map<String, dynamic>),
    ]..sort((a, b) => a.start.compareTo(b.start)),
    notes: json['notes'] as String? ?? '',
    updatedAt: json['updatedAt'] == null
        ? null
        : DateTime.parse(json['updatedAt'] as String),
  );
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "2026-11-17": a calendar date that reads the same in any time zone.
String _dateOnly(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

DateTime _parseDate(String s) {
  final d = DateTime.parse(s);
  return DateTime(d.year, d.month, d.day);
}

/// "2026-11-17T09:30:00": local time with no zone.
String _localIso(DateTime d) {
  final l = d.isUtc ? d.toLocal() : d;
  return '${_dateOnly(l)}T${_two(l.hour)}:${_two(l.minute)}:00';
}

/// How near [stop] (a client address) counts as being there.
double siteRadius(SavedAddress stop) =>
    stop.largeSite ? largeSiteMeters : normalSiteMeters;
