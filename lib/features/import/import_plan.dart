// Turns the import spreadsheet's rows into the app's clients, sessions,
// payments, expenses, drives and club members. One-time; remove with import_sheet.dart.

import '../../models/club_member.dart';
import '../../models/money.dart';
import '../../models/place.dart';
import '../../models/saved_address.dart';
import '../../models/trip.dart';
import '../../services/address_matcher.dart';
import '../../services/start_point.dart';
import 'import_sheet.dart';

/// What the import will add, and rows it can't use.
class ImportPlan {
  ImportPlan({
    required this.clients,
    required this.payments,
    required this.expenses,
    required this.trips,
    this.members = const [],
    required this.problems,
    required this.notOnMap,
  });

  final List<SavedAddress> clients;
  final List<ManualPayment> payments;
  final List<Expense> expenses;
  final List<Trip> trips;
  final List<ClubMember> members;
  final List<String> problems;

  /// Client names whose address (or one of them) the map couldn't find.
  final Set<String> notOnMap;

  int get sessions => clients.fold(0, (n, c) => n + c.scheduled.length);

  bool get isEmpty =>
      clients.isEmpty &&
      payments.isEmpty &&
      expenses.isEmpty &&
      trips.isEmpty &&
      members.isEmpty;
}

/// Finds [address] on the map, or null if it can't.
typedef LookUpPlace = Future<Place?> Function(String address);

/// Driving miles between two places.
typedef MeasureMiles = Future<double> Function(Place from, Place to);

/// Builds what [sheet] adds to the app. Clients already in the app (by
/// name) are left alone, with their rows; income, expenses and drives
/// already there are not added again.
Future<ImportPlan> planImport({
  required ImportSheet sheet,
  required List<SavedAddress> existingClients,
  required List<ManualPayment> existingPayments,
  required List<Expense> existingExpenses,
  required List<Trip> existingTrips,
  List<ClubMember> existingMembers = const [],
  required Place? home,
  required LookUpPlace lookUp,
  required MeasureMiles measure,
  required DateTime now,
  required String Function() newId,
  void Function(String status)? progress,
}) async {
  final problems = [...sheet.problems];
  final notOnMap = <String>{};

  // Each address looked up once.
  final found = <String, Place?>{};
  var lookedUp = 0;
  final toLookUp = {
    for (final c in sheet.clients)
      if (c.address.isNotEmpty) AddressMatcher.normalize(c.address),
    for (final a in sheet.addresses) AddressMatcher.normalize(a.address),
  }.length;
  Future<Place?> find(String address) async {
    final key = AddressMatcher.normalize(address);
    if (found.containsKey(key)) return found[key];
    progress?.call(
      'Finding addresses on the map (${++lookedUp} of '
      '${toLookUp < lookedUp ? lookedUp : toLookUp})…',
    );
    Place? place;
    try {
      place = await lookUp(address);
    } catch (e) {
      problems.add('Couldn\'t look up "$address": $e');
    }
    return found[key] = place;
  }

  final have = {for (final c in existingClients) c.name.toLowerCase()};
  final already = <String>{};
  final clients = <SavedAddress>[];
  final today = DateTime(now.year, now.month, now.day);

  // Each email belongs to one person, so payments and signed forms find
  // the right client. Repeats are left off, and listed.
  final taken = <String, String>{
    for (final c in existingClients) ...{
      if (c.email.trim().isNotEmpty) c.email.trim().toLowerCase(): c.name,
      for (final p in c.contacts)
        if (p.email.trim().isNotEmpty)
          p.email.trim().toLowerCase(): '${p.name} (${c.name}\'s contact)',
    },
  };
  String keepEmail(String email, String who, String row) {
    final e = email.trim().toLowerCase();
    if (e.isEmpty) return '';
    final owner = taken[e];
    if (owner != null) {
      problems.add(
        '$row: $email is already used by $owner, so it was left off. '
        'Each email can belong to only one person.',
      );
      return '';
    }
    taken[e] = who;
    return email.trim();
  }

  for (final c in sheet.clients) {
    if (have.contains(c.name.toLowerCase())) {
      already.add(c.name);
      continue;
    }
    Place? main;
    if (c.address.isNotEmpty) {
      main = await find(c.address);
      if (main == null) notOnMap.add(c.name);
    }
    final locations = <ClientLocation>[];
    for (final a in sheet.addresses.where((a) => a.client == c.name)) {
      final p = await find(a.address);
      if (p == null) notOnMap.add(c.name);
      locations.add(
        ClientLocation(
          id: newId(),
          label: a.label,
          address: p?.address ?? a.address,
          placeId: p?.placeId,
          lat: p?.lat,
          lng: p?.lng,
          large: a.large,
        ),
      );
    }

    final scheduled = <ScheduledJob>[];
    final billing = <String, SessionBilling>{};
    for (final s in sheet.sessions.where((s) => s.client == c.name)) {
      // Length: as given, else from the amount at their rate.
      final hours =
          s.hours ??
          (s.amount != null && c.rate > 0 ? s.amount! / c.rate : null);
      final job = ScheduledJob(
        id: newId(),
        start: s.start,
        end: hours == null
            ? null
            : s.start.add(Duration(minutes: (hours * 60).round())),
        notes: s.notes,
      );
      scheduled.add(job);
      final status =
          s.status ??
          (s.paidOn != null || s.method != null
              ? BillingStatus.paid
              : BillingStatus.needToBill);
      final ahead = !s.start.isBefore(today);
      if (status == BillingStatus.paid) {
        final amount = s.amount ?? job.billFor(c.rate);
        if (amount == null) {
          problems.add(
            'Sessions row ${s.row}: paid, but no hours or amount, so it '
            'counts as \$0.',
          );
        }
        billing[job.id] = SessionBilling(
          status: BillingStatus.paid,
          method: s.method,
          paidOn:
              s.paidOn ?? DateTime(s.start.year, s.start.month, s.start.day),
          amount: amount,
        );
      } else {
        if (s.hours != null &&
            s.amount != null &&
            (s.hours! * c.rate - s.amount!).abs() >= 0.01) {
          problems.add(
            'Sessions row ${s.row}: the amount (\$${s.amount}) isn\'t '
            '${s.hours} hours at \$${c.rate}/hr. Until it\'s paid, the '
            'app bills hours × rate.',
          );
        }
        if (s.hours == null && s.amount == null && !ahead) {
          problems.add(
            'Sessions row ${s.row}: no hours or amount, so the app '
            'can\'t say what it bills.',
          );
        }
        if (status == BillingStatus.billed) {
          billing[job.id] = const SessionBilling(status: BillingStatus.billed);
        }
      }
    }
    scheduled.sort((a, b) => a.start.compareTo(b.start));

    clients.add(
      SavedAddress(
        id: newId(),
        name: c.name,
        address: main?.address ?? c.address,
        placeId: main?.placeId,
        lat: main?.lat,
        lng: main?.lng,
        contactName: c.contactName == c.name ? '' : c.contactName,
        email: keepEmail(
          c.email,
          c.contactName.isEmpty ? c.name : c.contactName,
          'Clients row ${c.row}',
        ),
        phone: c.phone,
        addressLabel: c.addressLabel,
        largeSite: c.large,
        locations: locations,
        contacts: [
          for (final p in sheet.contacts.where((p) => p.client == c.name))
            ClientContact(
              id: newId(),
              name: p.name,
              phone: p.phone,
              email: keepEmail(
                p.email,
                '${p.name} (${c.name}\'s contact)',
                'Other contacts row ${p.row}',
              ),
              label: p.who,
              signsPolicies: p.signs,
              pays: p.pays,
              payment: p.payment,
              taxReceipt: p.taxReceipt,
            ),
        ],
        primarySigns: c.signs,
        primaryPays: c.pays,
        primaryPayment: c.payment,
        primaryTaxReceipt: c.taxReceipt,
        billing: billing,
        hourlyRate: c.rate,
        policiesSignedOn: c.policiesSignedOn,
        consultationOn: c.consultationOn,
        storedStatus: c.status,
        scheduled: scheduled,
        notes: c.notes,
        updatedAt: now.toUtc(),
      ),
    );
  }
  if (already.isNotEmpty) {
    problems.add(
      'Already in the app, so left as they are (with their addresses, '
      'contacts and sessions): ${already.join(', ')}.',
    );
  }

  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  bool sameMoney(double a, double b) => (a - b).abs() < 0.005;

  final payments = <ManualPayment>[];
  for (final i in sheet.income) {
    if (existingPayments.any(
      (p) =>
          sameDay(p.date, i.date) &&
          sameMoney(p.amount, i.amount) &&
          p.from.toLowerCase() == i.from.toLowerCase(),
    )) {
      problems.add('Other income row ${i.row}: already in the app.');
      continue;
    }
    payments.add(
      ManualPayment(
        id: newId(),
        date: i.date,
        amount: i.amount,
        from: i.from,
        description: i.what,
        method: i.method,
        notes: i.notes,
      ),
    );
  }

  final expenses = <Expense>[];
  for (final e in sheet.expenses) {
    if (existingExpenses.any(
      (x) =>
          sameDay(x.date, e.date) &&
          sameMoney(x.amount, e.amount) &&
          x.vendor.toLowerCase() == e.vendor.toLowerCase(),
    )) {
      problems.add('Expenses row ${e.row}: already in the app.');
      continue;
    }
    expenses.add(
      Expense(
        id: newId(),
        date: e.date,
        amount: e.amount,
        category: e.category,
        vendor: e.vendor,
        method: e.paidWith,
        notes: e.notes,
      ),
    );
  }

  // Drives: "Home", a client by name, or an address.
  final byName = {
    for (final c in [...existingClients, ...clients])
      c.name.toLowerCase(): c.toPlace(),
  };
  Future<Place?> stop(DriveIn d, String where) async {
    final w = where.trim();
    if (w.toLowerCase() == 'home') {
      if (home == null) {
        problems.add(
          'Mileage row ${d.row}: set your home address in Settings first. '
          'Skipped.',
        );
      }
      return home;
    }
    final client = byName[w.toLowerCase()];
    if (client != null) return client;
    final p = await find(w);
    if (p == null) {
      problems.add(
        'Mileage row ${d.row}: couldn\'t find "$w" on the map. Skipped.',
      );
    }
    return p;
  }

  final trips = <Trip>[];
  final perDay = <DateTime, int>{};
  var measured = 0;
  final toMeasure = sheet.drives.where((d) => d.miles == null).length;
  for (final d in sheet.drives) {
    final from = await stop(d, d.from);
    final to = from == null ? null : await stop(d, d.to);
    if (from == null || to == null) continue;
    if (isSamePlace(from, to)) {
      problems.add('Mileage row ${d.row}: From and To are the same. Skipped.');
      continue;
    }
    if (existingTrips.any(
      (t) =>
          sameDay(t.date, d.date) &&
          isSamePlace(t.from, from) &&
          isSamePlace(t.to, to),
    )) {
      problems.add('Mileage row ${d.row}: already in the app.');
      continue;
    }
    var miles = d.miles;
    if (miles == null) {
      progress?.call('Working out miles (${++measured} of $toMeasure)…');
      try {
        miles = await measure(from, to);
      } catch (e) {
        problems.add(
          'Mileage row ${d.row}: couldn\'t work out miles ($e). '
          'Skipped.',
        );
        continue;
      }
    }
    // Keep the sheet's order within a day: from noon, a minute apart.
    final day = DateTime(d.date.year, d.date.month, d.date.day);
    final n = perDay[day] = (perDay[day] ?? -1) + 1;
    trips.add(
      Trip(
        id: newId(),
        date: day.add(Duration(hours: 12, minutes: n)),
        from: from,
        to: to,
        miles: (miles * 10).round() / 10,
        notes: d.notes,
      ),
    );
  }

  // Club members: one per email. Ones already in the club are left alone.
  final inClub = {
    for (final m in existingMembers) m.email.trim().toLowerCase(),
  };
  final members = <ClubMember>[];
  for (final m in sheet.members) {
    if (inClub.contains(m.email.toLowerCase())) {
      problems.add(
        'Club members row ${m.row}: ${m.email} is already a member, '
        'so it was left alone.',
      );
      continue;
    }
    members.add(
      ClubMember(
        id: newId(),
        email: m.email,
        name: m.name,
        phone: m.phone,
        joined: m.joined,
        mailingList: m.mailingList,
        notes: m.notes,
      ),
    );
  }

  return ImportPlan(
    clients: clients,
    payments: payments,
    expenses: expenses,
    trips: trips,
    members: members,
    problems: problems,
    notOnMap: notOnMap,
  );
}
