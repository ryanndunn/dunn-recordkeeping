import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mileage_log/features/payments/send_bill_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:mileage_log/app.dart';
import 'package:mileage_log/models/app_settings.dart';
import 'package:mileage_log/models/job.dart';
import 'package:mileage_log/models/lead.dart';
import 'package:mileage_log/state/leads_provider.dart';
import 'package:mileage_log/models/money.dart';
import 'package:mileage_log/state/money_provider.dart';
import 'package:mileage_log/state/policy_forms_provider.dart';
import 'package:mileage_log/services/client_jobs.dart';
import 'package:mileage_log/services/routes_distance_service.dart';
import 'package:mileage_log/state/travel_measures.dart';
import 'package:mileage_log/services/stripe.dart';
import 'package:mileage_log/state/stripe_provider.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/models/trip.dart';
import 'package:mileage_log/services/distance_service.dart';
import 'package:mileage_log/services/google_account.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:mileage_log/services/tracking_log.dart';
import 'package:mileage_log/services/mileage_sheet.dart';
import 'package:mileage_log/services/secret_store.dart';
import 'package:mileage_log/services/google_calendar.dart';
import 'package:mileage_log/services/settings_sync.dart';
import 'package:mileage_log/state/session_calendar.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:mileage_log/state/club_provider.dart';
import 'package:mileage_log/models/club_member.dart';
import 'package:mileage_log/models/webinar.dart';

import 'fakes.dart';

/// Stands in for the hidden Drive file both devices share.
class FakeRemote implements SettingsRemote {
  SyncDoc? stored;
  int writes = 0;

  /// Thrown by the next reads (e.g. an expired sign-in).
  Object? failWith;

  @override
  Future<SyncDoc?> read() async {
    if (failWith case final e?) throw e;
    return stored == null ? null : decodeDoc(encodeDoc(stored!));
  }

  @override
  Future<void> write(SyncDoc doc) async {
    stored = decodeDoc(encodeDoc(doc));
    writes++;
  }

  @override
  Future<String?> accountEmail() async => 'me@example.com';
}

class FakeAccount implements GoogleAccountService {
  bool signedIn = false;

  /// The account picked at the next sign-in.
  String email = 'me@example.com';

  @override
  Future<GoogleSession?> restore() async =>
      signedIn ? GoogleSession(client: http.Client(), email: email) : null;

  /// The next sign-in is backed out of.
  bool cancelNext = false;

  @override
  Future<GoogleSession> signIn() async {
    if (cancelNext) {
      cancelNext = false;
      throw const GoogleAccountException('Cancelled.', cancelled: true);
    }
    signedIn = true;
    return GoogleSession(client: http.Client(), email: email);
  }

  @override
  Future<void> signOut() async => signedIn = false;

  /// Extra permissions given (calendar).
  final granted = <String>{};

  @override
  Future<http.Client> grantAccess(String scope) async {
    granted.add(scope);
    return http.Client();
  }

  @override
  Future<http.Client?> access(String scope) async =>
      granted.contains(scope) ? http.Client() : null;
}

/// Per-device storage (test SharedPreferences is one shared instance, so
/// it can't stand in for two devices).
class MemoryLocalStore implements LocalStore {
  List<SavedAddress> _addresses = [];
  List<Trip> _trips = [];
  String? _settingsJson;
  final _distances = <String, double>{};
  Set<String> _pendingDeletes = {};
  bool _autoTrips = false;
  String? _email;
  String? _styledSheet;

  @override
  String? get styledSheetId => _styledSheet;
  @override
  Future<void> setStyledSheetId(String id) async => _styledSheet = id;

  @override
  bool get autoTripsEnabled => _autoTrips;
  @override
  Future<void> setAutoTripsEnabled(bool on) async => _autoTrips = on;
  bool _alarmsOn = true;
  String? _teamMember;
  bool _teamAsked = false;
  @override
  String? get teamMemberId => _teamMember;
  @override
  bool get teamMemberAsked => _teamAsked;
  @override
  Future<void> setTeamMemberId(String? id) async {
    _teamAsked = true;
    _teamMember = id;
  }

  @override
  bool get sessionAlarmsOn => _alarmsOn;
  @override
  Future<void> setSessionAlarmsOn(bool on) async => _alarmsOn = on;
  @override
  String? get googleEmail => _email;
  @override
  Future<void> setGoogleEmail(String? email) async => _email = email;

  @override
  Set<String> loadPendingDeletes() => {..._pendingDeletes};
  @override
  Future<void> savePendingDeletes(Set<String> ids) async =>
      _pendingDeletes = {...ids};

  List<SavedAddress> _donations = [];
  Map<String, DateTime> _donationDeletions = {};
  List<Job> _jobs = [];
  PlaceVisit? _lastStop;
  PlaceVisit? _lastDeparture;

  @override
  List<SavedAddress> loadDonationCenters() => [..._donations];
  @override
  Future<void> saveDonationCenters(List<SavedAddress> c) async =>
      _donations = [...c];
  @override
  Map<String, DateTime> loadDonationDeletions() => {..._donationDeletions};
  @override
  Future<void> saveDonationDeletions(Map<String, DateTime> d) async =>
      _donationDeletions = {...d};
  @override
  Future<void> reload() async {}
  @override
  List<TrackingEvent> loadTrackingLog() => const [];
  @override
  Future<void> clearTrackingLog() async {}
  String? _sort;
  @override
  String? get clientSort => _sort;

  final _records = <String, String>{};
  @override
  String? recordsRaw(String key) => _records[key];
  @override
  Future<void> setRecordsRaw(String key, String raw) async =>
      _records[key] = raw;

  String? _calendarsShown;
  @override
  String? get calendarsShownRaw => _calendarsShown;
  @override
  Future<void> setCalendarsShownRaw(String raw) async => _calendarsShown = raw;

  String? _signatures;
  String? _signatureDecisions;
  @override
  String? get policySignaturesRaw => _signatures;
  @override
  Future<void> setPolicySignaturesRaw(String raw) async => _signatures = raw;
  @override
  String? get signatureDecisionsRaw => _signatureDecisions;
  @override
  Future<void> setSignatureDecisionsRaw(String raw) async =>
      _signatureDecisions = raw;

  String? _leads;
  String? _leadStates;
  @override
  String? get leadsRaw => _leads;
  @override
  Future<void> setLeadsRaw(String raw) async => _leads = raw;
  @override
  String? get leadStatesRaw => _leadStates;
  @override
  Future<void> setLeadStatesRaw(String raw) async => _leadStates = raw;
  @override
  Future<void> setClientSort(String sort) async => _sort = sort;
  String? _otherJobs;
  @override
  String? get otherDeviceJobsRaw => _otherJobs;
  @override
  Future<void> setOtherDeviceJobsRaw(String raw) async => _otherJobs = raw;
  @override
  List<Job> loadJobs() => [..._jobs];
  @override
  Future<void> saveJobs(List<Job> jobs) async => _jobs = [...jobs];
  @override
  PlaceVisit? get lastStop => _lastStop;
  @override
  Future<void> setLastStop(PlaceVisit v) async => _lastStop = v;
  @override
  PlaceVisit? get lastDeparture => _lastDeparture;
  @override
  Future<void> setLastDeparture(PlaceVisit v) async => _lastDeparture = v;

  Map<String, DateTime> _clientDeletions = {};
  @override
  Map<String, DateTime> loadClientDeletions() => {..._clientDeletions};
  @override
  Future<void> saveClientDeletions(Map<String, DateTime> d) async =>
      _clientDeletions = {...d};

  @override
  List<SavedAddress> loadAddresses() => [..._addresses];
  @override
  Future<void> saveAddresses(List<SavedAddress> a) async => _addresses = [...a];
  @override
  List<Trip> loadTrips() => [..._trips];
  @override
  Future<void> saveTrips(List<Trip> t) async => _trips = [...t];
  @override
  AppSettings loadSettings() => _settingsJson == null
      ? const AppSettings()
      : AppSettings.fromJson(
          jsonDecode(_settingsJson!) as Map<String, dynamic>,
        );
  @override
  Future<void> saveSettings(AppSettings s) async =>
      _settingsJson = jsonEncode(s.toJson());
  String? _stripePayments;
  DateTime? _stripeKeyChanged;
  @override
  String? get stripePaymentsRaw => _stripePayments;
  @override
  Future<void> setStripePaymentsRaw(String? raw) async => _stripePayments = raw;
  @override
  DateTime? get stripeKeyChangedAt => _stripeKeyChanged;
  @override
  Future<void> setStripeKeyChangedAt(DateTime? at) async =>
      _stripeKeyChanged = at;

  String? _dataAccount;
  @override
  String? get dataAccount => _dataAccount;
  @override
  Future<void> setDataAccount(String email) async => _dataAccount = email;

  @override
  Future<void> forgetAccount({required bool keepData}) async {
    final s = loadSettings();
    await saveSettings(
      AppSettings(
        home: s.home,
        navApp: s.navApp,
        ratePerMile: s.ratePerMile,
        bookingUrl: s.bookingUrl,
        changedAt: {...s.changedAt}..remove(SyncedField.spreadsheetId),
      ),
    );
    _dataAccount = null;
    _styledSheet = null;
    _pendingDeletes = {};
    _otherJobs = null;
    _leads = null;
    _leadStates = null;
    _calendarsShown = null;
    _signatures = null;
    _signatureDecisions = null;
    _stripePayments = null;
    _stripeKeyChanged = null;
    for (final k in [
      LocalStore.clubRegistrationsKey,
      LocalStore.clubSeatsKey,
      LocalStore.recordsSheetKey,
      LocalStore.ledgerWrittenKey,
      LocalStore.stripeDecisionsKey,
      if (!keepData) ...[LocalStore.manualPaymentsKey, LocalStore.expensesKey],
    ]) {
      _records.remove(k);
    }
    if (!keepData) {
      _addresses = [];
      _clientDeletions = {};
      _trips = [];
      _jobs = [];
      _lastStop = null;
      _lastDeparture = null;
    }
  }

  @override
  double? cachedMiles(String key) => _distances[key];
  @override
  Future<void> cacheMiles(String key, double miles) async =>
      _distances[key] = miles;
}

/// Stands in for the user's spreadsheet(s): rows keyed by trip ID.
class FakeSheet implements MileageSheet {
  final sheets = <String, Map<String, Trip>>{};

  /// The linked form's responses tab, per spreadsheet (header first).
  final formResponses = <String, List<List<String>>>{};

  /// A second linked form (Dunn Club sign-ups), per spreadsheet.
  final clubResponses = <String, List<List<String>>>{};

  /// Policies forms' tabs (by tab name), per spreadsheet.
  final policyResponses = <String, Map<String, List<List<String>>>>{};

  /// The spreadsheet's time zone (null: not set).
  String? timeZone;

  @override
  Future<String?> readTimeZone(String id) async => timeZone;

  @override
  Future<Map<String, List<List<String>>>> readFormTabs(String id) async {
    if (offline) throw const SheetException('offline');
    return {
      'Form Responses 1': ?formResponses[id],
      'Form Responses 2': ?clubResponses[id],
      ...?policyResponses[id],
    };
  }

  /// Spreadsheets made into business records.
  final upgraded = <String>{};

  /// The Payments and Expenses tabs' rows, per spreadsheet.
  final paymentRowsBySheet = <String, List<List<Object>>>{};
  final expenseRowsBySheet = <String, List<List<Object>>>{};
  int ledgerWrites = 0;

  @override
  Future<void> upgradeToRecords(String id) async {
    if (offline) throw const SheetException('offline');
    upgraded.add(id);
  }

  @override
  Future<void> writeLedger(
    String id, {
    required List<List<Object>> payments,
    required List<List<Object>> expenses,
  }) async {
    if (offline) throw const SheetException('offline');
    ledgerWrites++;
    paymentRowsBySheet[id] = payments;
    expenseRowsBySheet[id] = expenses;
  }

  int created = 0;
  bool offline = false;

  @override
  Future<String> create({double? ratePerMile}) async {
    if (offline) throw const SheetException('offline');
    created++;
    final id = 'sheet-$created';
    sheets[id] = {};
    return id;
  }

  @override
  Future<void> addTrips(String id, List<Trip> trips) async {
    if (offline) throw const SheetException('offline');
    final rows = sheets[id];
    if (rows == null) throw const SheetException('gone', missing: true);
    for (final t in trips) {
      rows[t.id] = t;
    }
  }

  @override
  Future<void> deleteTrips(String id, Set<String> tripIds) async {
    if (offline) throw const SheetException('offline');
    final rows = sheets[id];
    if (rows == null) throw const SheetException('gone', missing: true);
    rows.removeWhere((k, _) => tripIds.contains(k));
  }

  /// Job rows by spreadsheet, keyed by job ID (with miles).
  final jobRows = <String, Map<String, JobRecord>>{};

  @override
  Future<void> addJobs(String id, List<JobRecord> jobs) async {
    if (offline) throw const SheetException('offline');
    if (!sheets.containsKey(id)) {
      throw const SheetException('gone', missing: true);
    }
    final rows = jobRows[id] ??= {};
    for (final j in jobs) {
      rows[j.job.id] = j;
    }
  }

  /// Spreadsheet IDs restyled, in order.
  final restyled = <String>[];

  @override
  Future<void> restyle(String id) async {
    if (offline) throw const SheetException('offline');
    if (!sheets.containsKey(id)) {
      throw const SheetException('gone', missing: true);
    }
    restyled.add(id);
  }
}

/// One simulated device: its own storage, the shared remote.
/// Signed PDFs "in Drive".
Future<ProviderContainer> device(
  FakeRemote remote, {
  required DateTime Function() clock,
  FakeSheet? sheet,
  DistanceService? distance,
  FakeAccount? account,

  /// The Drive sync file of whichever account is signed in (default:
  /// [remote]).
  FakeRemote Function()? remoteOf,
  FakeStripe? stripe,
  RouteMeasurer? measurer,

  /// Writes sessions to the calendar (default: Google's).
  SessionEventWriter? calendarWriter,
}) async {
  final container = ProviderContainer(
    overrides: [
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      secretStoreProvider.overrideWithValue(MemorySecretStore()),
      googleAccountServiceProvider.overrideWithValue(account ?? FakeAccount()),
      settingsRemoteFactoryProvider.overrideWithValue(
        (_) => remoteOf?.call() ?? remote,
      ),
      mileageSheetFactoryProvider.overrideWithValue(
        (_) => sheet ?? FakeSheet(),
      ),
      distanceServiceProvider.overrideWithValue(
        distance ?? const DemoDistanceService(),
      ),
      clockProvider.overrideWithValue(clock),
      stripeSourceFactoryProvider.overrideWithValue(
        (key) => (stripe ?? FakeStripe())..keysUsed.add(key),
      ),
      if (measurer != null) routeMeasurerProvider.overrideWithValue(measurer),
      if (calendarWriter != null)
        sessionEventWriterFactoryProvider.overrideWithValue(
          (_) => calendarWriter,
        ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Stands in for Stripe: the payments it has, and a key it rejects.
class FakeStripe implements StripeSource {
  final payments = <StripePayment>[];
  final keysUsed = <String>[];
  String? rejectKey;
  int reads = 0;

  @override
  Future<List<StripePayment>> paymentsSince(DateTime since) async {
    if (keysUsed.isNotEmpty && keysUsed.last == rejectKey) {
      throw const StripeException('Invalid API Key provided', badKey: true);
    }
    reads++;
    return [
      for (final p in payments)
        if (!p.at.isBefore(since)) p,
    ];
  }

  /// Links made, by ID; false once turned off.
  final links =
      <
        String,
        ({
          double amount,
          String name,
          String clientId,
          String sessionKey,
          bool active,
        })
      >{};

  /// A key that can read but not make links.
  String? readOnlyKey;

  @override
  Future<({String id, String url})> createPaymentLink({
    required double amount,
    required String name,
    required String clientId,
    required String sessionKey,
  }) async {
    if (keysUsed.isNotEmpty && keysUsed.last == readOnlyKey) {
      throw const StripeException(
        'The provided key does not have the required permissions for this '
        'endpoint.',
        badKey: true,
      );
    }
    final id = 'plink_${links.length + 1}';
    links[id] = (
      amount: amount,
      name: name,
      clientId: clientId,
      sessionKey: sessionKey,
      active: true,
    );
    return (id: id, url: 'https://buy.stripe.com/test_$id');
  }

  @override
  Future<void> deactivatePaymentLink(String id) async {
    final l = links[id]!;
    links[id] = (
      amount: l.amount,
      name: l.name,
      clientId: l.clientId,
      sessionKey: l.sessionKey,
      active: false,
    );
  }

  /// Payment links made in the Stripe dashboard that can still be paid.
  final dashboardLinks = <StripeLink>[];

  @override
  Future<List<StripeLink>> openLinks() async => [...dashboardLinks];

  /// Someone pays dashboard link [l] on [at]: it's used up.
  void payDashboard(StripeLink l, DateTime at, {String email = ''}) {
    dashboardLinks.remove(l);
    payments.add(
      StripePayment(
        id: 'cs_${l.id}',
        at: at,
        amount: l.amount!,
        email: email,
        paymentLink: l.id,
      ),
    );
  }

  /// Someone pays link [id] on [at], as Stripe reports it.
  void pay(String id, DateTime at, {String email = '', String name = ''}) {
    final l = links[id]!;
    payments.add(
      StripePayment(
        id: 'cs_$id',
        at: at,
        amount: l.amount,
        fee: (l.amount * 0.03 * 100).round() / 100,
        email: email,
        name: name,
        paymentLink: id,
        clientId: l.clientId,
        sessionKey: l.sessionKey,
      ),
    );
  }
}

void main() {
  const home = Place(label: 'Home', address: '1 Home Rd', placeId: 'h');

  group('merge rules', () {
    final t1 = DateTime.utc(2026, 11, 15, 9);
    final t2 = DateTime.utc(2026, 11, 15, 10);

    test('newer change wins field by field', () {
      final local = {
        'apiKey': SyncField('new-key', t2),
        'ratePerMile': SyncField(0.5, t1),
      };
      final remote = {
        'apiKey': SyncField('old-key', t1),
        'ratePerMile': SyncField(0.7, t2),
        'home': SyncField(home.toJson(), t1),
      };
      final merged = mergeDocs(local, remote);
      expect(merged['apiKey']!.value, 'new-key');
      expect(merged['ratePerMile']!.value, 0.7);
      expect(merged['home']!.value, home.toJson());
    });

    test('values from before syncing existed lose to any later change', () {
      final local = docFromLocal(const AppSettings(home: home), 'legacy-key');
      expect(local['home']!.at, legacyTime);
      expect(local['apiKey']!.at, legacyTime);
      // Default nav app with no change time is not offered at all.
      expect(local.containsKey('navApp'), isFalse);

      final merged = mergeDocs(local, {'apiKey': SyncField('their-key', t1)});
      expect(merged['apiKey']!.value, 'their-key');
      expect(merged['home']!.value, home.toJson());
    });

    test('a removed key (null) that is newer removes it elsewhere', () {
      final applied = applyDoc(
        {'apiKey': SyncField(null, t2)},
        AppSettings(changedAt: {'apiKey': t1}),
        'old-key',
      );
      expect(applied.apiKey, isNull);
      expect(applied.apiKeyChanged, isTrue);
    });

    test('clients round-trip through the sync file', () {
      final jane = SavedAddress(
        id: 'j',
        name: 'Jane Smith',
        address: '9 Elm St',
        email: 'jane@example.com',
        phone: '555-0142',
        placeId: 'elm',
        lat: 40.7,
        lng: -89.6,
        updatedAt: t1,
      );
      final doc = decodeDoc(
        encodeDoc(clientDocFromLocal([jane], {'gone': t2})),
      );
      final back = clientsFromDoc(doc);
      final c = back.clients.single;
      expect(
        (c.id, c.name, c.email, c.phone, c.placeId, c.lat, c.updatedAt),
        ('j', 'Jane Smith', 'jane@example.com', '555-0142', 'elm', 40.7, t1),
      );
      expect(back.deletions, {'gone': t2});
    });

    test('the same client added on both devices is kept once', () {
      Map<String, dynamic> jane(String id) => {
        'id': id,
        'name': 'Jane Smith ',
        'address': '9 Elm',
        'placeId': 'elm',
      };
      final doc = dedupeClients({
        'client:a': SyncField(jane('a'), t1),
        'client:b': SyncField(jane('b'), t2),
        'client:c': SyncField({
          'id': 'c',
          'name': 'Bob',
          'address': '9 Elm',
          'placeId': 'elm',
        }, t1),
      });
      // Newest copy kept; the older one is marked deleted after its own
      // change, so it can't come back. A different client at the same
      // place is untouched.
      expect(doc['client:b']!.value, isNotNull);
      expect(doc['client:a']!.value, isNull);
      expect(doc['client:a']!.at.isAfter(t1), isTrue);
      expect(doc['client:c']!.value, isNotNull);
      // Running it again changes nothing.
      expect(docsEqual(dedupeClients(doc), doc), isTrue);
    });

    test('file format round-trips', () {
      final doc = {
        'home': SyncField(home.toJson(), t1),
        'navApp': SyncField('waze', t2),
        'apiKey': SyncField(null, t2),
      };
      expect(docsEqual(decodeDoc(encodeDoc(doc)), doc), isTrue);
    });
  });

  group('two devices', () {
    test(
      'key set on the Mac reaches the phone; phone home reaches the Mac',
      () async {
        final remote = FakeRemote();
        var now = DateTime.utc(2026, 11, 15, 9);
        DateTime clock() => now;

        final mac = await device(remote, clock: clock);
        final phone = await device(remote, clock: clock);

        // Mac: sign in, enter the key.
        await mac.read(syncProvider.notifier).signIn();
        await mac.read(apiKeyProvider.notifier).set('mac-entered-key');
        await mac.read(syncProvider.notifier).syncNow();
        expect(remote.stored!['apiKey']!.value, 'mac-entered-key');

        // Phone: set home first (before signing in), then sign in.
        now = now.add(const Duration(minutes: 5));
        await phone.read(settingsProvider.notifier).setHome(home);
        await phone.read(syncProvider.notifier).signIn();

        expect(phone.read(apiKeyProvider), 'mac-entered-key');
        expect(phone.read(settingsProvider).home, home);
        expect(phone.read(syncProvider).phase, SyncPhase.ready);
        expect(phone.read(syncProvider).email, 'me@example.com');

        // Mac picks up the phone's home on its next sync.
        await mac.read(syncProvider.notifier).syncNow();
        expect(mac.read(settingsProvider).home, home);
        expect(mac.read(apiKeyProvider), 'mac-entered-key');
      },
    );

    test('a later change on either device wins', () async {
      final remote = FakeRemote();
      var now = DateTime.utc(2026, 11, 15, 9);
      DateTime clock() => now;
      final mac = await device(remote, clock: clock);
      final phone = await device(remote, clock: clock);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();

      await mac.read(settingsProvider.notifier).setNavApp(NavApp.waze);
      await mac.read(syncProvider.notifier).syncNow();
      now = now.add(const Duration(minutes: 1));
      await phone.read(settingsProvider.notifier).setRatePerMile(0.7);
      await phone.read(syncProvider.notifier).syncNow();
      now = now.add(const Duration(minutes: 1));
      await mac.read(settingsProvider.notifier).setRatePerMile(0.65);
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();

      for (final d in [mac, phone]) {
        expect(d.read(settingsProvider).navApp, NavApp.waze);
        expect(d.read(settingsProvider).ratePerMile, 0.65);
      }
    });

    test('nothing is written when already in sync', () async {
      final remote = FakeRemote();
      final mac = await device(remote, clock: () => DateTime.utc(2026, 11, 15));
      await mac.read(syncProvider.notifier).signIn();
      await mac.read(apiKeyProvider.notifier).set('k');
      await mac.read(syncProvider.notifier).syncNow();
      final writes = remote.writes;
      await mac.read(syncProvider.notifier).syncNow();
      expect(remote.writes, writes);
    });

    testWidgets('Settings: sign in shows the account and sync time', (
      tester,
    ) async {
      final remote = FakeRemote();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(FakeAccount()),
            settingsRemoteFactoryProvider.overrideWithValue((_) => remote),
            mileageSheetFactoryProvider.overrideWithValue((_) => FakeSheet()),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('openSettings')).hitTestable().first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Sign in with Google'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.text('me@example.com'), findsOneWidget);
      expect(find.textContaining('Synced at'), findsOneWidget);
      expect(remote.stored, isNotNull);

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in with Google'), findsOneWidget);
    });

    testWidgets('Settings: Switch account asks first, then starts fresh', (
      tester,
    ) async {
      final account = FakeAccount()..email = 'test@example.com';
      final store = MemoryLocalStore();
      await store.saveAddresses([
        const SavedAddress(
          id: 'c1',
          name: 'Pretend Client',
          address: '2 Main St',
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(account),
            settingsRemoteFactoryProvider.overrideWithValue(
              (_) => FakeRemote(),
            ),
            mileageSheetFactoryProvider.overrideWithValue((_) => FakeSheet()),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('openSettings')).hitTestable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('test@example.com'), findsOneWidget);

      await tester.tap(find.text('Switch account'));
      await tester.pumpAndSettle();
      // Nothing happens until a choice is made.
      final go = find.widgetWithText(FilledButton, 'Switch account');
      expect(tester.widget<FilledButton>(go).onPressed, isNull);
      await tester.tap(find.text('Start fresh'));
      await tester.pumpAndSettle();
      account.email = 'business@example.com';
      await tester.tap(find.widgetWithText(FilledButton, 'Erase and switch'));
      await tester.pumpAndSettle();

      expect(find.text('business@example.com'), findsOneWidget);
      expect(store.loadAddresses(), isEmpty);
    });

    testWidgets('Settings: when the old sign-in no longer works (new '
        'sign-in IDs), Switch account can still start fresh', (tester) async {
      // Signed in to the test account before; that sign-in can't be
      // restored now.
      final account = FakeAccount()..email = 'business@example.com';
      final store = MemoryLocalStore();
      await store.saveAddresses([
        const SavedAddress(
          id: 'c1',
          name: 'Pretend Client',
          address: '2 Main St',
        ),
      ]);
      await store.setDataAccount('test@example.com');
      await store.setGoogleEmail('test@example.com');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(account),
            settingsRemoteFactoryProvider.overrideWithValue(
              (_) => FakeRemote(),
            ),
            mileageSheetFactoryProvider.overrideWithValue((_) => FakeSheet()),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('openSettings')).hitTestable().first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign in again'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Switch account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start fresh'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Erase and switch'));
      await tester.pumpAndSettle();

      expect(find.text('business@example.com'), findsOneWidget);
      expect(store.loadAddresses(), isEmpty);
      expect(store.dataAccount, 'business@example.com');
    });

    test('signing out stops syncing', () async {
      final remote = FakeRemote();
      final mac = await device(remote, clock: () => DateTime.utc(2026, 11, 15));
      await mac.read(syncProvider.notifier).signIn();
      await mac.read(syncProvider.notifier).signOut();
      await mac.read(apiKeyProvider.notifier).set('after-sign-out');
      await mac.read(syncProvider.notifier).syncNow();
      expect(remote.stored?['apiKey']?.value, isNot('after-sign-out'));
      expect(mac.read(syncProvider).phase, SyncPhase.signedOut);
    });
  });

  group('clients on two devices', () {
    const elm = Place(
      label: '9 Elm St',
      address: '9 Elm St, Peoria, IL',
      placeId: 'elm',
      lat: 40.69,
      lng: -89.59,
    );
    const oak = Place(
      label: '5 Oak Ave',
      address: '5 Oak Ave, Peoria, IL',
      placeId: 'oak',
      lat: 40.7,
      lng: -89.6,
    );

    test('donation centers sync too, kept apart from clients', () async {
      final remote = FakeRemote();
      var now = DateTime.utc(2026, 11, 15, 9);
      DateTime clock() => now;
      final mac = await device(remote, clock: clock);
      final phone = await device(remote, clock: clock);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();

      final goodwill = await mac
          .read(donationCentersProvider.notifier)
          .add(name: 'Goodwill', place: elm);
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(donationCentersProvider).single.name, 'Goodwill');
      expect(phone.read(addressesProvider), isEmpty);

      now = now.add(const Duration(minutes: 1));
      await phone.read(donationCentersProvider.notifier).remove(goodwill.id);
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(donationCentersProvider), isEmpty);
    });

    test('added, edited and deleted clients reach the other device', () async {
      final remote = FakeRemote();
      var now = DateTime.utc(2026, 11, 15, 9);
      DateTime clock() => now;
      final mac = await device(remote, clock: clock);
      final phone = await device(remote, clock: clock);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();

      // Added on the Mac.
      final jane = await mac
          .read(addressesProvider.notifier)
          .add(name: 'Jane Smith', place: elm, phone: '555-0142');
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      final onPhone = phone.read(addressesProvider).single;
      expect(
        (onPhone.id, onPhone.name, onPhone.phone, onPhone.lat),
        (jane.id, 'Jane Smith', '555-0142', 40.69),
      );

      // Edited on the phone.
      now = now.add(const Duration(minutes: 1));
      await phone
          .read(addressesProvider.notifier)
          .replace(onPhone.copyWith(email: 'jane@example.com'));
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(addressesProvider).single.email, 'jane@example.com');

      // Deleted on the Mac.
      now = now.add(const Duration(minutes: 1));
      await mac.read(addressesProvider.notifier).remove(jane.id);
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(addressesProvider), isEmpty);

      // And it stays deleted after more syncing both ways.
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(addressesProvider), isEmpty);
    });

    test(
      'clients saved on both before syncing are combined, once each',
      () async {
        final remote = FakeRemote();
        final now = DateTime.utc(2026, 11, 15, 9);
        final mac = await device(remote, clock: () => now);
        final phone = await device(
          remote,
          clock: () => now.add(const Duration(minutes: 3)),
        );
        await mac
            .read(addressesProvider.notifier)
            .add(name: 'Jane', place: elm);
        await phone
            .read(addressesProvider.notifier)
            .add(name: 'Jane', place: elm, email: 'jane@example.com');
        await phone
            .read(addressesProvider.notifier)
            .add(name: 'Bob', place: oak);

        await mac.read(syncProvider.notifier).signIn();
        await phone.read(syncProvider.notifier).signIn();
        await mac.read(syncProvider.notifier).syncNow();

        for (final d in [mac, phone]) {
          final clients = d.read(addressesProvider);
          expect(clients.map((c) => c.name), ['Bob', 'Jane']);
          // The newer copy (the phone's, with the email) is the one kept.
          expect(clients.last.email, 'jane@example.com');
        }
      },
    );

    test('a client added here during a sync is not lost', () async {
      final remote = FakeRemote();
      final now = DateTime.utc(2026, 11, 15, 9);
      final mac = await device(remote, clock: () => now);
      await mac.read(syncProvider.notifier).signIn();
      final phone = await device(remote, clock: () => now);
      await phone.read(addressesProvider.notifier).add(name: 'Bob', place: oak);
      await phone.read(syncProvider.notifier).signIn();

      // Mac adds Jane, then a sync brings Bob in: both remain.
      await mac.read(addressesProvider.notifier).add(name: 'Jane', place: elm);
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(addressesProvider).map((c) => c.name), ['Bob', 'Jane']);
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(addressesProvider).map((c) => c.name), ['Bob', 'Jane']);
    });
  });

  group('trips to the spreadsheet', () {
    const clinic = Place(label: 'Clinic', address: '2 Main St', placeId: 'c');
    const dentist = Place(label: 'Dentist', address: '3 Oak Ave', placeId: 'd');
    final now = DateTime(2026, 11, 15, 9);

    test(
      'first sign-in creates one spreadsheet and uploads earlier trips',
      () async {
        final remote = FakeRemote();
        final sheet = FakeSheet();
        final mac = await device(remote, clock: () => now, sheet: sheet);
        await mac.read(settingsProvider.notifier).setHome(home);
        final trip = await mac.read(tripsProvider.notifier).logTripTo(clinic);

        await mac.read(syncProvider.notifier).signIn();

        expect(sheet.created, 1);
        expect(sheet.sheets['sheet-1']!.keys, [trip.id]);
        expect(mac.read(tripsProvider).single.synced, isTrue);
        expect(mac.read(settingsProvider).spreadsheetId, 'sheet-1');
        expect(remote.stored!['spreadsheetId']!.value, 'sheet-1');
        expect(mac.read(syncProvider).phase, SyncPhase.ready);
      },
    );

    test('the second device adds to the same spreadsheet', () async {
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final mac = await device(remote, clock: () => now, sheet: sheet);
      final phone = await device(remote, clock: () => now, sheet: sheet);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();
      expect(sheet.created, 1);
      expect(phone.read(settingsProvider).spreadsheetId, 'sheet-1');

      await phone.read(settingsProvider.notifier).setHome(home);
      final trip = await phone.read(tripsProvider.notifier).logTripTo(dentist);
      await phone.read(syncProvider.notifier).syncNow();
      expect(sheet.sheets['sheet-1']!.keys, contains(trip.id));
    });

    test('an older spreadsheet gets its trip rows restyled once', () async {
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final mac = await device(remote, clock: () => now, sheet: sheet);
      final phone = await device(remote, clock: () => now, sheet: sheet);
      await mac.read(syncProvider.notifier).signIn();
      expect(sheet.restyled, isEmpty, reason: 'new sheets start styled');

      // The phone finds the existing spreadsheet: repair it, once.
      await phone.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      expect(sheet.restyled, ['sheet-1']);
    });

    test(
      'deleting an uploaded trip removes its row; Undo brings it back',
      () async {
        final sheet = FakeSheet();
        final mac = await device(FakeRemote(), clock: () => now, sheet: sheet);
        await mac.read(settingsProvider.notifier).setHome(home);
        await mac.read(syncProvider.notifier).signIn();
        final trips = mac.read(tripsProvider.notifier);
        final trip = await trips.logTripTo(clinic);
        await mac.read(syncProvider.notifier).syncNow();
        expect(sheet.sheets['sheet-1']!.keys, [trip.id]);

        await trips.remove(trip.id);
        await mac.read(syncProvider.notifier).syncNow();
        expect(sheet.sheets['sheet-1'], isEmpty);

        await trips.restore(trip);
        expect(mac.read(tripsProvider).single.synced, isFalse);
        await mac.read(syncProvider.notifier).syncNow();
        expect(sheet.sheets['sheet-1']!.keys, [trip.id]);
      },
    );

    test('a finished session goes to the Sessions tab with the miles '
        'between clients', () async {
      const garage = Place(label: 'Garage', address: '4 Elm St', placeId: 'g');
      var t = now;
      final sheet = FakeSheet();
      final mac = await device(
        FakeRemote(),
        clock: () => t,
        sheet: sheet,
        distance: FakeDistanceService(miles: 8),
      );
      await mac.read(settingsProvider.notifier).setHome(home);
      final c = await mac
          .read(addressesProvider.notifier)
          .add(name: 'Clinic', place: clinic);
      final g = await mac
          .read(addressesProvider.notifier)
          .add(name: 'Garage', place: garage);
      await mac.read(syncProvider.notifier).signIn();

      // A trip to a client starts a session; it uploads once it ends.
      await mac.read(tripsProvider.notifier).logTripTo(c.toPlace());
      expect(mac.read(jobsProvider).single.isActive, isTrue);
      await mac.read(syncProvider.notifier).syncNow();
      expect(sheet.jobRows['sheet-1'], isNull, reason: 'still running');

      t = t.add(const Duration(hours: 2));
      await mac.read(tripsProvider.notifier).logTripTo(g.toPlace());
      t = t.add(const Duration(hours: 2));
      await mac.read(tripsProvider.notifier).logTripTo(home);
      expect(mac.read(jobsProvider).single.isActive, isFalse);
      await mac.read(syncProvider.notifier).syncNow();
      final row = sheet.jobRows['sheet-1']!.values.single;
      expect(row.miles, 8, reason: 'Clinic → Garage only');
      expect(row.job.clients, ['Clinic', 'Garage']);
      expect(mac.read(jobsProvider).single.synced, isTrue);
    });

    test(
      'a session recorded on the phone shows on the Mac, uploaded once',
      () async {
        const garage = Place(
          label: 'Garage',
          address: '4 Elm St',
          placeId: 'g',
        );
        var t = now;
        final remote = FakeRemote();
        final sheet = FakeSheet();
        final phone = await device(
          remote,
          clock: () => t,
          sheet: sheet,
          distance: FakeDistanceService(miles: 8),
        );
        final mac = await device(remote, clock: () => t, sheet: sheet);
        await phone.read(syncProvider.notifier).signIn();
        await mac.read(syncProvider.notifier).signIn();

        await phone.read(settingsProvider.notifier).setHome(home);
        final c = await phone
            .read(addressesProvider.notifier)
            .add(name: 'Clinic', place: clinic);
        final g = await phone
            .read(addressesProvider.notifier)
            .add(name: 'Garage', place: garage);
        await phone.read(tripsProvider.notifier).logTripTo(c.toPlace());
        t = t.add(const Duration(hours: 2));
        await phone.read(tripsProvider.notifier).logTripTo(g.toPlace());
        await phone.read(syncProvider.notifier).syncNow();
        await mac.read(syncProvider.notifier).syncNow();

        // Running on the phone: the Mac sees it, but has no trips of its own.
        final onMac = mac.read(allJobSummariesProvider).single;
        expect(onMac.job.isActive, isTrue);
        expect(onMac.miles, 8);
        expect([for (final p in onMac.stops) p.label], ['Clinic', 'Garage']);
        expect(mac.read(jobsProvider), isEmpty);

        // Ended on the phone: the Mac gets the finished session.
        t = t.add(const Duration(hours: 2));
        await phone.read(tripsProvider.notifier).logTripTo(home);
        await phone.read(syncProvider.notifier).syncNow();
        await mac.read(syncProvider.notifier).syncNow();
        final ended = mac.read(allJobSummariesProvider).single;
        expect(ended.job.isActive, isFalse);
        expect(ended.miles, 8);

        // Only the phone uploads it.
        await mac.read(syncProvider.notifier).syncNow();
        expect(sheet.jobRows['sheet-1'], hasLength(1));
        expect(mac.read(jobsProvider), isEmpty);
      },
    );

    test('leads come from the linked form, and what\'s done with them '
        'reaches the other device', () async {
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final phone = await device(remote, clock: () => now, sheet: sheet);
      final mac = await device(remote, clock: () => now, sheet: sheet);
      await phone.read(syncProvider.notifier).signIn();
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();

      // No form linked yet.
      expect(phone.read(leadsProvider).linked, isFalse);

      sheet.formResponses['sheet-1'] = [
        ['Timestamp', 'Name', 'Phone number'],
        ['11/17/2026 14:03:22', 'Sam Sample', '555-0199'],
      ];
      // The spreadsheet keeps time in UTC: the lead shows in local time.
      sheet.timeZone = 'Etc/UTC';
      await phone.read(syncProvider.notifier).syncNow();
      final lead = phone.read(leadsProvider).leads.single;
      expect(lead.name, 'Sam Sample');
      expect(lead.submittedAt, DateTime.utc(2026, 11, 17, 14, 3, 22).toLocal());
      expect(phone.read(openLeadsProvider), hasLength(1));

      await phone
          .read(leadStatesProvider.notifier)
          .setNotes(lead.id, 'Called, call back Friday');
      expect(phone.read(openLeadsProvider), hasLength(1));
      await phone
          .read(leadStatesProvider.notifier)
          .setStatus(lead.id, LeadStatus.dismissed);
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(leadsProvider).leads.single.id, lead.id);
      expect(mac.read(openLeadsProvider), isEmpty);
      final onMac = mac.read(leadStatesProvider.notifier).of(lead.id);
      expect(onMac.status, LeadStatus.dismissed);
      expect(onMac.notes, 'Called, call back Friday', reason: 'notes stay');
    });

    test('policies form responses mark clients signed, at the agreed rate, '
        'on both devices', () async {
      var t = now;
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final phone = await device(remote, clock: () => t, sheet: sheet);
      final mac = await device(remote, clock: () => t, sheet: sheet);
      await phone.read(syncProvider.notifier).signIn();
      await mac.read(syncProvider.notifier).signIn();
      final clients = phone.read(addressesProvider.notifier);
      final jane = await clients.add(name: 'Jane Smith', place: clinic);
      await clients.replace(jane.copyWith(email: 'Jane@Example.com'));
      final bob = await clients.add(name: 'Bob Jones', place: home);
      final carol = await clients.add(name: 'Carol Lee', place: clinic);
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();

      List<String> header({double? rate}) => [
        'Timestamp',
        'Email',
        if (rate != null)
          'I agree to pay the hourly rate of \$${rate.toStringAsFixed(0)}'
              '/hour via cash, check, credit card, or Zelle® prior to the '
              'session.',
        'I agree to the cancelation policy',
        'I am requesting donation receipts for taxes.',
        'The typing of my name will serve as my legally binding signature.',
        'Today\'s Date',
      ];
      sheet.policyResponses['sheet-1'] = {
        // The standard form: Jane, by email.
        'Form Responses 3': [
          header(rate: 75),
          [
            '11/14/2026 16:02:00',
            'jane@example.com',
            'Yes',
            'Yes',
            'No',
            'Jane Smith',
            '11/14/2026',
          ],
        ],
        // The $90 form: Bob, by his typed name; and Carol's payer, who
        // isn't a contact yet.
        'Form Responses 4': [
          header(rate: 90),
          [
            '11/15/2026 9:00:00',
            'bobby@example.com',
            'Yes',
            'Yes',
            'Yes',
            'Jones, Bob',
            '11/15/2026',
          ],
          [
            '11/16/2026 18:30:00',
            'dan@example.com',
            'Yes',
            'Yes',
            'No',
            'Dan Lee',
            '11/16/2026',
          ],
        ],
        // The form without payment, for the person worked with: Carol.
        'Form Responses 5': [
          header(),
          [
            '11/16/2026 10:00:00',
            'carol@example.com',
            'Yes',
            'No',
            'Carol Lee',
            '',
          ],
        ],
      };
      t = t.add(const Duration(minutes: 5));
      await phone.read(syncProvider.notifier).syncNow();

      SavedAddress on(ProviderContainer d, String id) =>
          d.read(addressesProvider).firstWhere((c) => c.id == id);

      // Jane signed the standard form: signed, active, $75.
      expect(on(phone, jane.id).policiesSignedOn, DateTime(2026, 11, 14));
      expect(on(phone, jane.id).status, ClientStatus.active);
      expect(on(phone, jane.id).hourlyRate, 75);
      // Bob signed the $90 form: his rate is now $90.
      expect(on(phone, bob.id).policiesSignedOn, DateTime(2026, 11, 15));
      expect(on(phone, bob.id).hourlyRate, 90);
      // Tax receipts from the form (Jane no, Bob yes); photos aren't asked
      // on these forms, so no.
      expect(
        (
          on(phone, jane.id).primaryTaxReceipt,
          on(phone, jane.id).primaryPhotos,
        ),
        (false, false),
      );
      expect(on(phone, bob.id).primaryTaxReceipt, isTrue);
      expect(phone.read(policyProgressProvider(bob.id)).choicesOf(null), (
        taxReceipt: true,
        photos: false,
      ));
      // Carol signed hers (no payment), but nobody has agreed to pay yet.
      expect(on(phone, carol.id).policiesSignedOn, isNull);
      final carolSoFar = phone.read(policyProgressProvider(carol.id));
      expect(carolSoFar.hasSigned(null), isTrue);
      expect(carolSoFar.paymentSigned, isFalse);
      // Dan (paying for Carol) needs a client picked.
      final dan = phone.read(unmatchedSignaturesProvider).single;
      expect(dan.signedName, 'Dan Lee');
      expect(dan.includesPayment, isTrue);

      // He's Carol's payer, someone new: added as her contact, and now
      // she's signed, on the day the last form came in, at $90.
      t = t.add(const Duration(minutes: 5));
      await phone
          .read(policySignaturesProvider.notifier)
          .assign(dan, carol.id, newContact: true);
      final c = on(phone, carol.id);
      expect(c.contacts.single.name, 'Dan Lee');
      expect(c.contacts.single.email, 'dan@example.com');
      expect(c.contacts.single.label, 'Pays');
      expect(c.contacts.single.taxReceipt, isFalse, reason: 'his form');
      expect(c.contacts.single.photos, isFalse);
      expect(c.policiesSignedOn, DateTime(2026, 11, 16));
      expect(c.hourlyRate, 90);
      expect(phone.read(unmatchedSignaturesProvider), isEmpty);

      // The Mac gets all of it through sync.
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      expect(on(mac, carol.id).policiesSignedOn, DateTime(2026, 11, 16));
      expect(on(mac, bob.id).hourlyRate, 90);
      expect(mac.read(unmatchedSignaturesProvider), isEmpty);
      expect(
        mac.read(signatureDecisionsProvider.notifier).of(dan.id)?.contactId,
        c.contacts.single.id,
      );

      // Marking Jane not signed sticks: her form isn't matched again.
      t = t.add(const Duration(minutes: 5));
      await clients.replace(
        on(phone, jane.id).copyWith(clearPoliciesSigned: true),
      );
      await phone.read(syncProvider.notifier).syncNow();
      expect(on(phone, jane.id).policiesSignedOn, isNull);

      // Her tax receipts unmarked: marked again from her form.
      await clients.replace(
        on(phone, jane.id).copyWith(clearPrimaryTaxReceipt: true),
      );
      await phone.read(syncProvider.notifier).syncNow();
      expect(on(phone, jane.id).primaryTaxReceipt, isFalse);
    });

    test('unchecking someone who hasn\'t signed completes the client', () async {
      final sheet = FakeSheet();
      final phone = await device(FakeRemote(), clock: () => now, sheet: sheet);
      await phone.read(syncProvider.notifier).signIn();
      final clients = phone.read(addressesProvider.notifier);
      final added = await clients.add(name: 'Ed Park', place: clinic);
      await clients.replace(
        added.copyWith(
          contacts: const [
            ClientContact(
              id: 'kim',
              name: 'Kim Park',
              email: 'kim@example.com',
              label: 'Daughter',
              signsPolicies: true,
            ),
          ],
        ),
      );
      sheet.policyResponses['sheet-1'] = {
        'Form Responses 3': [
          [
            'Timestamp',
            'Email',
            'I agree to pay the hourly rate of \$75/hour.',
            'The typing of my name will serve as my legally binding signature.',
          ],
          ['11/18/2026 10:00:00', 'kim@example.com', 'Yes', 'Kim Park'],
        ],
      };
      await phone.read(syncProvider.notifier).syncNow();
      SavedAddress ed() =>
          phone.read(addressesProvider).firstWhere((c) => c.id == added.id);
      // Kim (his daughter) signed and pays; Ed himself hasn't signed.
      expect(phone.read(policyProgressProvider(added.id)).missing, [null]);
      expect(ed().policiesSignedOn, isNull);

      // Ed doesn't need to sign after all.
      await clients.replace(ed().copyWith(primarySigns: false));
      await phone.read(policySignaturesProvider.notifier).recheck(added.id);
      expect(ed().policiesSignedOn, DateTime(2026, 11, 18));
      expect(ed().status, ClientStatus.active);
    });

    test('Dunn Club members, webinar payments and expenses reach the other '
        'device '
        'and the business records spreadsheet', () async {
      var t = now;
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final phone = await device(remote, clock: () => t, sheet: sheet);
      final mac = await device(remote, clock: () => t, sheet: sheet);
      await phone.read(syncProvider.notifier).signIn();
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).syncNow();
      expect(sheet.upgraded, {'sheet-1'}, reason: 'made a business record');

      // Sam fills out the interest form: a new member, not a lead.
      sheet.clubResponses['sheet-1'] = [
        ['Timestamp', 'Email Address', 'Name'],
        ['10/2/2026 9:00:00', 'sam@example.com', 'Sam'],
      ];
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(openLeadsProvider), isEmpty);
      final sam = phone.read(clubMembersProvider).single;
      expect(sam.email, 'sam@example.com');

      // An existing member added by hand on the Mac, and a webinar.
      t = t.add(const Duration(minutes: 1));
      await mac
          .read(memberRecordsProvider.notifier)
          .save(const ClubMember(id: 'pat', email: 'pat@example.com'));
      await mac
          .read(webinarRecordsProvider.notifier)
          .save(Webinar(id: 'nov', start: DateTime(2026, 11, 26, 20)));
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(clubMembersProvider).map((m) => m.email), [
        'pat@example.com',
        'sam@example.com',
      ]);

      // Sam pays for it on the phone; the Mac records an expense.
      t = t.add(const Duration(minutes: 1));
      await phone
          .read(clubSeatRecordsProvider.notifier)
          .decide(
            'nov',
            sam.id,
            const ClubDecision(ClubStatus.paid, method: PaymentMethod.venmo),
          );
      await mac
          .read(expenseRecordsProvider.notifier)
          .save(
            Expense(
              id: 'e1',
              date: DateTime(2026, 11, 5),
              amount: 12.99,
              category: ExpenseCategory.software,
              vendor: 'Canva',
            ),
          );
      await phone.read(syncProvider.notifier).syncNow();
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();

      // Both devices have both, and see who paid.
      for (final d in [phone, mac]) {
        expect(d.read(ledgerProvider).single.amount, clubPrice);
        expect(d.read(expensesProvider).single.vendor, 'Canva');
        final nov = d.read(webinarSummariesProvider).upcoming.single;
        expect(nov.paid.single.email, 'sam@example.com');
        expect(nov.notPaid.single.email, 'pat@example.com');
      }
      // The spreadsheet has them, and isn't rewritten when nothing changed.
      expect(sheet.paymentRowsBySheet['sheet-1']!.single[5], clubPrice);
      // With Venmo's fee on Sam's payment, paid by the business.
      expect([
        for (final r in sheet.expenseRowsBySheet['sheet-1']!) r[1],
      ], containsAll(['Canva', 'Venmo']));
      expect(
        sheet.expenseRowsBySheet['sheet-1']!.firstWhere((r) => r[1] == 'Venmo'),
        contains(0.48),
      );
      final writes = sheet.ledgerWrites;
      await phone.read(syncProvider.notifier).syncNow();
      expect(sheet.ledgerWrites, writes);
      expect(sheet.upgraded, {'sheet-1'});
    });

    test('Undo before the next sync just cancels the delete', () async {
      final sheet = FakeSheet();
      final mac = await device(FakeRemote(), clock: () => now, sheet: sheet);
      await mac.read(settingsProvider.notifier).setHome(home);
      await mac.read(syncProvider.notifier).signIn();
      final trips = mac.read(tripsProvider.notifier);
      final trip = await trips.logTripTo(clinic);
      await mac.read(syncProvider.notifier).syncNow();

      await trips.remove(trip.id);
      await trips.restore(trip);
      expect(mac.read(tripsProvider).single.synced, isTrue);
      await mac.read(syncProvider.notifier).syncNow();
      expect(sheet.sheets['sheet-1']!.keys, [trip.id]);
    });

    test('offline trips wait, then upload when Google is reachable', () async {
      final sheet = FakeSheet();
      final mac = await device(FakeRemote(), clock: () => now, sheet: sheet);
      await mac.read(settingsProvider.notifier).setHome(home);
      await mac.read(syncProvider.notifier).signIn();

      sheet.offline = true;
      final trip = await mac.read(tripsProvider.notifier).logTripTo(clinic);
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(syncProvider).phase, SyncPhase.error);
      expect(mac.read(syncProvider).message, contains('Trips not uploaded'));
      expect(mac.read(tripsProvider).single.synced, isFalse);

      sheet.offline = false;
      await mac.read(syncProvider.notifier).syncNow();
      expect(mac.read(syncProvider).phase, SyncPhase.ready);
      expect(sheet.sheets['sheet-1']!.keys, [trip.id]);
    });

    test(
      'if the spreadsheet is deleted, a new one gets this device\'s trips',
      () async {
        final sheet = FakeSheet();
        final mac = await device(FakeRemote(), clock: () => now, sheet: sheet);
        await mac.read(settingsProvider.notifier).setHome(home);
        final first = await mac.read(tripsProvider.notifier).logTripTo(clinic);
        await mac.read(syncProvider.notifier).signIn();

        sheet.sheets.remove('sheet-1');
        final second = await mac
            .read(tripsProvider.notifier)
            .logTripTo(dentist);
        await mac.read(syncProvider.notifier).syncNow();

        expect(sheet.created, 2);
        expect(mac.read(settingsProvider).spreadsheetId, 'sheet-2');
        expect(
          sheet.sheets['sheet-2']!.keys,
          unorderedEquals([first.id, second.id]),
        );
      },
    );
  });

  test(
    'an expired Google sign-in says so, and signing in again fixes it',
    () async {
      final remote = FakeRemote();
      final account = FakeAccount();
      final mac = await device(
        remote,
        clock: () => DateTime(2026, 11, 23, 9),
        account: account,
      );
      await mac.read(syncProvider.notifier).signIn();
      expect(mac.read(syncProvider).expired, isFalse);

      remote.failWith = Exception(
        'Failed to obtain access credentials. Error: invalid_grant Token has '
        'been expired or revoked. Status code: 400',
      );
      await mac.read(syncProvider.notifier).syncNow();
      final s = mac.read(syncProvider);
      expect(s.phase, SyncPhase.error);
      expect(s.expired, isTrue);
      expect(s.message, contains('Sign in again'));

      remote.failWith = null;
      await mac.read(syncProvider.notifier).signIn();
      expect(mac.read(syncProvider).expired, isFalse);
      expect(mac.read(syncProvider).phase, SyncPhase.ready);
    },
  );

  test('a device that can\'t sign back in says so, and tries again on the '
      'next sync (e.g. when the app comes back to the front)', () async {
    final account = FakeAccount();
    final phone = await device(
      FakeRemote(),
      clock: () => DateTime(2026, 11, 23, 9),
      account: account,
    );
    // Signed in here before, but Google wants a prompt it couldn't show.
    await phone.read(localStoreProvider).setGoogleEmail('me@example.com');
    await phone.read(syncProvider.notifier).restore();
    var s = phone.read(syncProvider);
    expect(s.expired, isTrue);
    expect(s.message, contains('Sign in again'));

    // Back in the app, Google can sign in quietly again.
    account.signedIn = true;
    await phone.read(syncProvider.notifier).syncNow();
    s = phone.read(syncProvider);
    expect(s.expired, isFalse);
    expect(s.phase, SyncPhase.ready);
  });

  test('a device never signed in stays quietly signed out', () async {
    final phone = await device(
      FakeRemote(),
      clock: () => DateTime(2026, 11, 23, 9),
      account: FakeAccount(),
    );
    await phone.read(syncProvider.notifier).restore();
    await phone.read(syncProvider.notifier).syncNow();
    expect(phone.read(syncProvider).phase, SyncPhase.signedOut);
    expect(phone.read(syncProvider).expired, isFalse);
  });

  group('switching Google account', () {
    const clinic = Place(label: 'Clinic', address: '2 Main St', placeId: 'c');
    final now = DateTime(2026, 11, 19, 9);

    /// A phone signed in to a test account with a client, a trip, a
    /// payment, home and the Maps key; [remotes] holds each account's
    /// Drive sync file.
    Future<
      ({
        ProviderContainer phone,
        FakeAccount account,
        FakeSheet sheet,
        Map<String, FakeRemote> remotes,
      })
    >
    testPhone() async {
      final account = FakeAccount()..email = 'test@example.com';
      final remotes = <String, FakeRemote>{};
      final sheet = FakeSheet();
      final phone = await device(
        FakeRemote(),
        clock: () => now,
        sheet: sheet,
        account: account,
        remoteOf: () => remotes.putIfAbsent(account.email, FakeRemote.new),
      );
      await phone.read(settingsProvider.notifier).setHome(home);
      await phone.read(apiKeyProvider.notifier).set('maps-key');
      await phone.read(syncProvider.notifier).signIn();
      await phone
          .read(addressesProvider.notifier)
          .add(name: 'Pretend Client', place: clinic);
      await phone.read(tripsProvider.notifier).logTripTo(clinic);
      await phone
          .read(manualPaymentRecordsProvider.notifier)
          .save(ManualPayment(id: 'p1', date: now, amount: 50, from: 'Pat'));
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(settingsProvider).spreadsheetId, 'sheet-1');
      return (phone: phone, account: account, sheet: sheet, remotes: remotes);
    }

    test(
      'starting fresh erases test data and makes a new spreadsheet',
      () async {
        final t = await testPhone();
        await t.phone.read(stripeKeyProvider.notifier).set('rk_test_x');
        t.account.email = 'business@example.com';

        await t.phone
            .read(syncProvider.notifier)
            .switchAccount(keepData: false);

        final p = t.phone;
        expect(p.read(syncProvider).email, 'business@example.com');
        expect(p.read(syncProvider).phase, SyncPhase.ready);
        expect(p.read(addressesProvider), isEmpty);
        // A test Stripe key doesn't come along to the real account.
        expect(p.read(stripeKeyProvider), isNull);
        expect(
          t.remotes['business@example.com']!.stored!.containsKey('stripeKey'),
          isFalse,
        );
        expect(p.read(tripsProvider), isEmpty);
        expect(p.read(manualPaymentsProvider), isEmpty);
        // Not tied to an account: kept.
        expect(p.read(settingsProvider).home, home);
        expect(p.read(apiKeyProvider), 'maps-key');
        // Its own spreadsheet, and nothing of the test account's in its Drive.
        expect(p.read(settingsProvider).spreadsheetId, 'sheet-2');
        final business = t.remotes['business@example.com']!.stored!;
        expect(business['spreadsheetId']!.value, 'sheet-2');
        expect(business.keys.where((k) => k.startsWith('client:')), isEmpty);
        expect(business.keys.where((k) => k.startsWith('payment:')), isEmpty);
        // The test account's Drive is left as it was.
        final test = t.remotes['test@example.com']!.stored!;
        expect(test['spreadsheetId']!.value, 'sheet-1');
        expect(test.keys.where((k) => k.startsWith('client:')), hasLength(1));
        expect(t.sheet.sheets['sheet-1'], hasLength(1));
      },
    );

    test('keeping data copies it into the new account', () async {
      final t = await testPhone();
      t.account.email = 'business@example.com';

      await t.phone.read(syncProvider.notifier).switchAccount(keepData: true);

      final p = t.phone;
      expect(p.read(addressesProvider).single.name, 'Pretend Client');
      expect(p.read(manualPaymentsProvider).single.amount, 50);
      expect(p.read(settingsProvider).spreadsheetId, 'sheet-2');
      final trip = p.read(tripsProvider).single;
      expect(trip.synced, isTrue);
      expect(t.sheet.sheets['sheet-2']!.keys, [trip.id]);
      final business = t.remotes['business@example.com']!.stored!;
      expect(business.keys.where((k) => k.startsWith('client:')), hasLength(1));
    });

    test('backing out of the new sign-in leaves the device signed out and '
        'reset', () async {
      final t = await testPhone();
      t.account.email = 'business@example.com';
      t.account.cancelNext = true;
      await t.phone.read(syncProvider.notifier).switchAccount(keepData: false);
      expect(t.phone.read(syncProvider).phase, SyncPhase.signedOut);
      expect(t.phone.read(addressesProvider), isEmpty);
      expect(t.phone.read(settingsProvider).spreadsheetId, isNull);
    });

    test('signing in to another account without Switch account is refused, '
        'so no test records reach it', () async {
      final t = await testPhone();
      await t.phone.read(syncProvider.notifier).signOut();
      t.account.email = 'business@example.com';
      await t.phone.read(syncProvider.notifier).signIn();

      final p = t.phone;
      final s = p.read(syncProvider);
      expect(s.phase, SyncPhase.error);
      expect(s.signedIn, isFalse);
      expect(s.message, contains('Switch account'));
      expect(t.account.signedIn, isFalse);
      // Nothing was written to the business account, and the device's
      // records are left as they were.
      expect(t.remotes['business@example.com']?.stored, isNull);
      expect(p.read(settingsProvider).spreadsheetId, 'sheet-1');
      expect(p.read(addressesProvider), hasLength(1));

      // Switch account then works.
      await p.read(syncProvider.notifier).switchAccount(keepData: false);
      expect(p.read(syncProvider).email, 'business@example.com');
      expect(p.read(addressesProvider), isEmpty);
    });

    test('signing back in to the same account keeps its spreadsheet', () async {
      final t = await testPhone();
      await t.phone.read(syncProvider.notifier).signOut();
      await t.phone.read(syncProvider.notifier).signIn();
      expect(t.phone.read(settingsProvider).spreadsheetId, 'sheet-1');
      expect(t.sheet.created, 1);
    });
  });

  test('the travel fee is on the average drive there and back', () async {
    final measurer = _OneWayStreets();
    final mac = await device(
      FakeRemote(),
      clock: () => DateTime(2026, 12, 15, 9),
      measurer: measurer,
    );
    const far = Place(label: '9 Far Rd', address: '9 Far Rd', placeId: 'f');
    final c = await mac
        .read(addressesProvider.notifier)
        .add(name: 'Far Client', place: far);
    // No business address yet: nothing to measure from.
    await mac.read(travelMeasuresProvider).run();
    expect(measurer.asked, isEmpty);
    expect(mac.read(addressesProvider).single.travel, isNull);
    await mac
        .read(settingsProvider.notifier)
        .setBusiness(
          const BusinessSettings(
            address: Place(
              label: 'Office',
              address: '1 Office Rd, Towson, MD',
              placeId: 'o',
            ),
          ),
        );
    await mac.read(travelMeasuresProvider).run();

    final t = mac.read(addressesProvider).single.travel!;
    expect(t.minutes, 35);
    expect(t.backMinutes, 45);
    // 40 on average, 10 over each way: 20 minutes at $75.
    expect(t.extraMinutes, 20);
    final booked = mac
        .read(addressesProvider)
        .single
        .copyWith(
          scheduled: [
            ScheduledJob(
              id: 'b',
              start: DateTime(2026, 12, 16, 9),
              end: DateTime(2026, 12, 16, 12),
            ),
          ],
        );
    await mac.read(addressesProvider.notifier).replace(booked);
    final row = mac
        .read(allSessionsProvider)
        .where((r) => r.client.id == c.id)
        .single;
    expect(
      priceOf(
        row.client,
        row.session,
        mac.read(settingsProvider).business,
      )!.travel,
      25,
    );
    expect(measurer.asked, [
      ('1 Office Rd', '9 Far Rd'),
      ('9 Far Rd', '1 Office Rd'),
    ]);
  });

  group('Stripe', () {
    const clinic = Place(label: 'Clinic', address: '2 Main St', placeId: 'c');

    test('Stripe is read from the start date, on every device', () async {
      var t = DateTime(2026, 12, 15, 9);
      DateTime clock() => t;
      final remote = FakeRemote();
      StripePayment paid(String id, DateTime at) => StripePayment(
        id: id,
        at: at,
        amount: 100,
        fee: 3,
        email: 'old@example.com',
        name: 'Old Client',
      );
      final stripe = FakeStripe()
        ..payments.addAll([
          paid('cs_2025', DateTime(2025, 6, 1, 10)),
          paid('cs_nov', DateTime(2026, 11, 2, 10)),
          paid('cs_trial', DateTime(2026, 12, 21, 10)),
        ]);
      final mac = await device(remote, clock: clock, stripe: stripe);
      final phone = await device(remote, clock: clock, stripe: stripe);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();
      List<String> ids(ProviderContainer c) => [
        for (final p in c.read(stripeProvider).payments) p.id,
      ];

      // Unset: from January 1 of last year.
      expect(mac.read(stripeProvider.notifier).since(), DateTime(2025));
      expect(
        await mac.read(stripeProvider.notifier).connect('rk_live_x'),
        isNull,
      );
      expect(ids(mac), containsAll(['cs_2025', 'cs_nov', 'cs_trial']));

      // Set to the trial's first day: older payments go, here at once.
      await mac
          .read(stripeProvider.notifier)
          .setSince(DateTime(2026, 12, 21, 15, 30));
      expect(
        mac.read(settingsProvider).business.stripeFrom,
        DateTime(2026, 12, 21),
      );
      expect(ids(mac), ['cs_trial']);
      expect(mac.read(unmatchedStripeProvider).map((p) => p.id), ['cs_trial']);

      // The phone gets the key and the date, and reads from it.
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(
        phone.read(stripeProvider.notifier).since(),
        DateTime(2026, 12, 21),
      );
      expect(ids(phone), ['cs_trial']);

      // Back to the default: read again from January 1 of last year.
      await mac.read(stripeProvider.notifier).setSince(null);
      expect(ids(mac), containsAll(['cs_2025', 'cs_nov', 'cs_trial']));
    });

    test('payments are matched to sessions, counted once, and reach the '
        'other device and the spreadsheet', () async {
      var t = DateTime(2026, 11, 19, 9);
      DateTime clock() => t;
      final remote = FakeRemote();
      final sheet = FakeSheet();
      final stripe = FakeStripe()
        ..rejectKey = 'rk_test_bad'
        ..payments.addAll([
          StripePayment(
            id: 'cs_1',
            at: DateTime(2026, 11, 17, 15),
            amount: 300,
            fee: 9,
            email: 'jane@example.com',
            name: 'Jane Smith',
          ),
          StripePayment(
            id: 'cs_2',
            at: DateTime(2026, 11, 18, 10),
            amount: 300,
            fee: 9,
            email: 'bob@example.com',
            name: 'Bob Jones',
            method: PaymentMethod.stripeKlarna,
          ),
          StripePayment(
            id: 'cs_3',
            at: DateTime(2026, 11, 18, 11),
            amount: 20,
            fee: 0.88,
            email: 'pat@example.com',
            name: 'Pat Q',
          ),
        ]);
      final mac = await device(
        remote,
        clock: clock,
        sheet: sheet,
        stripe: stripe,
      );
      final phone = await device(
        remote,
        clock: clock,
        sheet: sheet,
        stripe: stripe,
      );
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();

      // Jane has one $300 session booked; Bob has two.
      final clients = mac.read(addressesProvider.notifier);
      ScheduledJob booking(String id, int day) => ScheduledJob(
        id: id,
        start: DateTime(2026, 11, day, 9),
        end: DateTime(2026, 11, day, 12),
      );
      final jane = await clients.add(name: 'Jane Smith', place: clinic);
      await clients.replace(
        jane.copyWith(
          email: 'jane@example.com',
          hourlyRate: 100,
          scheduled: [booking('j1', 20)],
        ),
      );
      final bob = await clients.add(name: 'Bob Jones', place: home);
      await clients.replace(
        bob.copyWith(
          email: 'bob@example.com',
          hourlyRate: 100,
          scheduled: [booking('b1', 21), booking('b2', 28)],
        ),
      );

      // A full secret key isn't taken; a key Stripe rejects isn't kept.
      final notifier = mac.read(stripeProvider.notifier);
      expect(await notifier.connect('sk_live_123'), contains('restricted'));
      expect(await notifier.connect('rk_test_bad'), 'Invalid API Key provided');
      expect(mac.read(stripeKeyProvider), isNull);
      expect(await notifier.connect(' rk_test_good '), isNull);
      expect(mac.read(stripeKeyProvider), 'rk_test_good');
      expect(mac.read(stripeProvider).payments, hasLength(3));

      SavedAddress on(ProviderContainer d, String id) =>
          d.read(addressesProvider).firstWhere((c) => c.id == id);

      // Jane's payment fits her one session: marked paid from Stripe.
      final j1 = on(mac, jane.id).billing['j1']!;
      expect(j1.status, BillingStatus.paid);
      expect(j1.stripeId, 'cs_1');
      expect(j1.amount, 300);
      expect(j1.paidOn, DateTime(2026, 11, 17));
      // Bob's could be either session; Pat isn't a client.
      expect(mac.read(unmatchedStripeProvider).map((p) => p.id), [
        'cs_2',
        'cs_3',
      ]);

      // Picked by hand: Bob's second session; Pat's is other income.
      final cs2 = mac.read(stripeProvider).payments[1];
      final b2 = notifier
          .sessionsOf(bob.id)
          .firstWhere((s) => s.scheduled?.id == 'b2');
      await notifier.link(cs2, bob.id, b2);
      await notifier.notForSession(mac.read(stripeProvider).payments[2]);
      expect(mac.read(unmatchedStripeProvider), isEmpty);
      expect(on(mac, bob.id).billing['b2']!.method, PaymentMethod.stripeKlarna);

      // Changing your mind moves the payment: b2 is back to need to bill.
      final b1 = notifier
          .sessionsOf(bob.id)
          .firstWhere((s) => s.scheduled?.id == 'b1');
      await notifier.link(cs2, bob.id, b1);
      expect(on(mac, bob.id).billing.containsKey('b2'), isFalse);
      expect(on(mac, bob.id).billing['b1']!.stripeId, 'cs_2');

      // In the books once each: $620, with the fees as an expense.
      List<String> ids(ProviderContainer d) => [
        for (final p in d.read(ledgerProvider)) p.id,
      ];
      expect(ids(mac), ['stripe:cs_3', 'stripe:cs_2', 'stripe:cs_1']);
      final fees = mac
          .read(allExpensesProvider)
          .where((e) => e.id == 'stripefees:2026-11')
          .single;
      expect(fees.amount, 18.88);

      // The phone gets the key, reads Stripe itself, and agrees.
      t = t.add(const Duration(minutes: 1));
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(stripeKeyProvider), 'rk_test_good');
      expect(phone.read(stripeProvider).payments, hasLength(3));
      expect(ids(phone), ids(mac));
      expect(phone.read(unmatchedStripeProvider), isEmpty);
      expect(on(phone, bob.id).billing['b1']!.stripeId, 'cs_2');
      final rows = sheet.paymentRowsBySheet['sheet-1']!;
      expect(rows.map((r) => r[5]), [300.0, 300.0, 20.0]);
      expect(sheet.expenseRowsBySheet['sheet-1']!.single.sublist(1, 3), [
        'Stripe',
        'Bank & payment fees',
      ]);

      // Stripe isn't read again on every sync, only every few minutes.
      final reads = stripe.reads;
      await phone.read(syncProvider.notifier).syncNow();
      expect(stripe.reads, reads);
      t = t.add(StripeNotifier.refreshEvery);
      await phone.read(syncProvider.notifier).syncNow();
      expect(stripe.reads, reads + 1);

      // Disconnecting on the Mac reaches the phone.
      t = t.add(const Duration(minutes: 1));
      await mac.read(stripeProvider.notifier).disconnect();
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(phone.read(stripeKeyProvider), isNull);
      expect(phone.read(stripeProvider).payments, isEmpty);
      // Sessions stay paid, now counted as session payments.
      expect(ids(phone), contains('session:${jane.id}:j1'));
    });
  });

  group('Stripe payment links', () {
    const clinic = Place(label: 'Clinic', address: '2 Main St', placeId: 'c');

    test('a link per session: made, sent, paid, matched exactly', () async {
      var t = DateTime(2026, 11, 19, 9);
      DateTime clock() => t;
      final remote = FakeRemote();
      final stripe = FakeStripe()..readOnlyKey = 'rk_test_read';
      final mac = await device(remote, clock: clock, stripe: stripe);
      final phone = await device(remote, clock: clock, stripe: stripe);
      await mac.read(syncProvider.notifier).signIn();
      await phone.read(syncProvider.notifier).signIn();

      // Two $300 sessions: by amount alone, a payment couldn't be placed.
      final clients = mac.read(addressesProvider.notifier);
      ScheduledJob booking(String id, int day) => ScheduledJob(
        id: id,
        start: DateTime(2026, 11, day, 9),
        end: DateTime(2026, 11, day, 12),
      );
      final added = await clients.add(name: 'Bob Jones', place: clinic);
      await clients.replace(
        added.copyWith(
          hourlyRate: 100,
          scheduled: [booking('b1', 21), booking('b2', 28)],
        ),
      );
      SavedAddress bob(ProviderContainer d) =>
          d.read(addressesProvider).firstWhere((c) => c.id == added.id);
      final notifier = mac.read(stripeProvider.notifier);
      ClientJobEntry session(String id) => notifier
          .sessionsOf(added.id)
          .firstWhere((s) => s.scheduled?.id == id);

      // A read-only key can't make links, and says what to change.
      expect(await notifier.connect('rk_test_read'), isNull);
      final refused = await notifier.createLink(
        added.id,
        session('b2'),
        amount: 300,
        name: 'Organizing session',
      );
      expect(refused, contains('Write access to Payment Links'));
      expect(bob(mac).billing, isEmpty);

      // With write access: a link for the second session.
      expect(await notifier.connect('rk_test_write'), isNull);
      expect(
        await notifier.createLink(
          added.id,
          session('b2'),
          amount: 300,
          name: paymentLinkName(session('b2')),
        ),
        isNull,
      );
      final made = stripe.links['plink_1']!;
      expect(made.amount, 300);
      expect(made.name, 'Organizing session · 11/28/26 · 3 hours');
      expect(made.clientId, added.id);
      expect(made.sessionKey, 'b2');
      final b2 = bob(mac).billing['b2']!;
      expect(b2.status, BillingStatus.billed);
      expect(b2.link!.url, 'https://buy.stripe.com/test_plink_1');
      expect(b2.link!.createdOn, DateTime(2026, 11, 19));

      // The phone sees the link on the session too.
      t = t.add(const Duration(minutes: 1));
      await mac.read(syncProvider.notifier).syncNow();
      await phone.read(syncProvider.notifier).syncNow();
      expect(bob(phone).billing['b2']!.link!.id, 'plink_1');

      // Paid by someone the app doesn't know: still exactly session b2.
      stripe.pay('plink_1', DateTime(2026, 11, 20, 18), email: 'x@y.com');
      t = t.add(StripeNotifier.refreshEvery);
      await phone.read(syncProvider.notifier).syncNow();
      final paid = bob(phone).billing['b2']!;
      expect(paid.status, BillingStatus.paid);
      expect(paid.stripeId, 'cs_plink_1');
      expect(paid.link, isNull);
      expect(bob(phone).billing.containsKey('b1'), isFalse);
      expect(phone.read(unmatchedStripeProvider), isEmpty);
    });

    test('a link made in the Stripe dashboard: the session it bills is '
        'marked billed, then paid', () async {
      var t = DateTime(2026, 12, 19, 9);
      DateTime clock() => t;
      final stripe = FakeStripe();
      final mac = await device(FakeRemote(), clock: clock, stripe: stripe);
      await mac.read(syncProvider.notifier).signIn();
      final clients = mac.read(addressesProvider.notifier);
      final added = await clients.add(name: 'Bob Jones', place: clinic);
      await clients.replace(
        added.copyWith(
          hourlyRate: 75,
          scheduled: [
            // 3 hours: $225; 2 hours: $150.
            ScheduledJob(
              id: 'b1',
              start: DateTime(2026, 12, 21, 11),
              end: DateTime(2026, 12, 21, 14),
            ),
            ScheduledJob(
              id: 'b2',
              start: DateTime(2026, 12, 28, 9),
              end: DateTime(2026, 12, 28, 11),
            ),
          ],
        ),
      );
      SavedAddress bob() =>
          mac.read(addressesProvider).firstWhere((c) => c.id == added.id);
      final notifier = mac.read(stripeProvider.notifier);
      const made = StripeLink(
        id: 'plink_d1',
        url: 'https://buy.stripe.com/d1',
        name: 'Organizing',
        amount: 225,
      );
      const other = StripeLink(
        id: 'plink_d2',
        url: 'https://buy.stripe.com/d2',
        name: 'Gift card',
        amount: 500,
      );
      stripe.dashboardLinks.addAll([made, other]);

      expect(await notifier.connect('rk_test'), isNull);
      final b1 = bob().billing['b1']!;
      expect(b1.status, BillingStatus.billed);
      expect(b1.link!.id, 'plink_d1');
      expect(b1.link!.amount, 225);
      expect(bob().billing.containsKey('b2'), isFalse);
      expect([for (final l in notifier.unusedLinks) l.id], ['plink_d2']);
      expect(notifier.billsOut, isTrue, reason: 'watched until paid');

      // Not this link: back to Need to bill, and not put back.
      ClientJobEntry session(String id) => notifier
          .sessionsOf(added.id)
          .firstWhere((s) => s.scheduled?.id == id);
      await notifier.detachLink(added.id, session('b1'));
      expect(
        bob().billing['b1']?.status ?? BillingStatus.needToBill,
        BillingStatus.needToBill,
      );
      await notifier.refresh(force: true);
      expect(bob().billing['b1']?.link, isNull);
      // Picked by hand, it goes on.
      await notifier.attachLink(added.id, session('b1'), made);
      expect(bob().billing['b1']!.link!.id, 'plink_d1');

      // Paid by someone the app doesn't know: still exactly session b1.
      stripe.payDashboard(made, DateTime(2026, 12, 19, 18), email: 'x@y.com');
      t = t.add(StripeNotifier.refreshEvery);
      await notifier.refresh(force: true);
      final paid = bob().billing['b1']!;
      expect(paid.status, BillingStatus.paid);
      expect(paid.stripeId, 'cs_plink_d1');
      expect(paid.amount, 225);
      expect(mac.read(unmatchedStripeProvider), isEmpty);
    });

    test('turning a link off; then making a new one', () async {
      final stripe = FakeStripe();
      final mac = await device(
        FakeRemote(),
        clock: () => DateTime(2026, 11, 19, 9),
        stripe: stripe,
      );
      await mac.read(syncProvider.notifier).signIn();
      final clients = mac.read(addressesProvider.notifier);
      final added = await clients.add(name: 'Ann Lee', place: clinic);
      await clients.replace(
        added.copyWith(
          scheduled: [
            ScheduledJob(
              id: 'a1',
              start: DateTime(2026, 11, 22, 9),
              end: DateTime(2026, 11, 22, 11),
            ),
          ],
        ),
      );
      final notifier = mac.read(stripeProvider.notifier);
      expect(await notifier.connect('rk_test_write'), isNull);
      ClientJobEntry a1() => notifier.sessionsOf(added.id).single;
      await notifier.createLink(added.id, a1(), amount: 150, name: 'x');
      expect(await notifier.turnOffLink(added.id, a1()), isNull);
      expect(stripe.links['plink_1']!.active, isFalse);
      SavedAddress ann() =>
          mac.read(addressesProvider).firstWhere((c) => c.id == added.id);
      expect(ann().billing['a1'], SessionBilling.unbilled);
      await notifier.createLink(added.id, a1(), amount: 175, name: 'x');
      expect(ann().billing['a1']!.link!.id, 'plink_2');
      expect(ann().billing['a1']!.link!.amount, 175);
    });
  });

  group('Send bill', () {
    const clinic = Place(label: 'Clinic', address: '2 Main St', placeId: 'c');

    test('Stripe is watched while a bill is out, and a paid bill is '
        'announced', () async {
      var t = DateTime(2026, 11, 19, 9);
      final stripe = FakeStripe();
      final mac = await device(FakeRemote(), clock: () => t, stripe: stripe);
      await mac.read(syncProvider.notifier).signIn();
      final clients = mac.read(addressesProvider.notifier);
      final added = await clients.add(name: 'Bob Jones', place: clinic);
      await clients.replace(
        added.copyWith(
          hourlyRate: 100,
          scheduled: [
            ScheduledJob(
              id: 'b1',
              start: DateTime(2026, 11, 21, 9),
              end: DateTime(2026, 11, 21, 12),
            ),
          ],
        ),
      );
      final notifier = mac.read(stripeProvider.notifier);
      expect(await notifier.connect('rk_test_write'), isNull);
      var reads = stripe.reads;

      // Nothing out: no checking beyond the usual.
      t = t.add(const Duration(minutes: 5));
      await notifier.watch();
      expect(stripe.reads, reads);

      // A bill sent with a link: checked every couple of minutes.
      await notifier.createLink(
        added.id,
        notifier.sessionsOf(added.id).single,
        amount: 300,
        name: 'x',
      );
      expect(notifier.billsOut, isTrue);
      await notifier.watch();
      expect(stripe.reads, ++reads);
      t = t.add(const Duration(minutes: 1));
      await notifier.watch();
      expect(stripe.reads, reads, reason: 'checked a minute ago');

      // Paid: marked paid, announced once, and the watching stops.
      stripe.pay('plink_1', t, email: 'bob@example.com');
      t = t.add(StripeNotifier.watchEvery);
      await notifier.watch();
      expect(stripe.reads, ++reads);
      final b1 = mac
          .read(addressesProvider)
          .firstWhere((c) => c.id == added.id)
          .billing['b1']!;
      expect(b1.status, BillingStatus.paid);
      expect(
        mac.read(stripePaidNoticesProvider).single,
        'Bob Jones paid \$300.00 for the session on 11/21 (Stripe · Card). '
        'Marked paid.',
      );
      expect(notifier.billsOut, isFalse);
      t = t.add(const Duration(minutes: 10));
      await notifier.watch();
      expect(stripe.reads, reads);
    });

    test('goes to whoever pays, by text if they have a phone', () {
      final bob = SavedAddress(
        id: 'b',
        name: 'Bob Jones',
        address: 'a',
        email: 'bob@example.com',
        contacts: const [
          ClientContact(
            id: 's',
            name: 'Sue Jones',
            label: 'Spouse',
            phone: '410-555-0100',
          ),
          ClientContact(
            id: 'a',
            name: 'Ann Jones',
            label: 'Daughter',
            email: 'ann@example.com',
            pays: true,
          ),
        ],
        primaryPays: false,
      );
      expect(billRecipient(bob).id, 'a');
      expect(
        billRecipient(bob.copyWith(contacts: const [])).id,
        SavedAddress.primaryContactId,
      );
      final session = ClientJobEntry(
        state: ClientJobState.completed,
        start: DateTime(2026, 12, 1, 9),
        scheduled: ScheduledJob(id: 'x', start: DateTime(2026, 12, 1, 9)),
      );
      expect(
        billMessage(
          name: 'Ann Jones',
          session: session,
          amount: 300,
          link: linkToken,
        ),
        'Hi Ann, here\'s the bill for your organizing session on 12/01/26 '
        '(\$300). You can pay here: [payment link]',
      );
      expect(
        billMessage(name: '', session: session, amount: null),
        'Hi, here\'s the bill for your organizing session on 12/01/26. '
        'Thank you!',
      );
    });

    testWidgets('from Billing → Sessions, without Stripe: copied and '
        'marked billed', (tester) async {
      final store = MemoryLocalStore();
      await store.saveAddresses([
        SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd',
          hourlyRate: 90,
          scheduled: [
            ScheduledJob(
              // A Friday morning: no night or weekend surcharge.
              id: 's1',
              start: DateTime(2026, 11, 13, 9),
              end: DateTime(2026, 11, 13, 11),
            ),
          ],
        ),
      ]);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      await openBillingSessions(tester);
      // The section, and the row's billing status.
      expect(find.text('Need to bill'), findsNWidgets(2));
      expect(find.text('Completed'), findsOneWidget);
      // On a phone (a narrow window: cards, not a table), every column
      // shows under its heading.
      expect(find.byType(Table), findsNothing);
      for (final h in [
        'Date',
        'Status',
        'Billing status',
        'Address',
        'Rate',
        'Pays by',
        'Tax receipt',
      ]) {
        expect(find.text(h), findsOneWidget, reason: h);
      }
      await tester.ensureVisible(find.text('Send bill'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send bill'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Send bill · Carol Lee'), findsOneWidget);
      // No phone or email for Carol: copying is the way. First, the
      // bill to check: nothing goes until it's checked.
      await tester.tap(find.byKey(const Key('reviewBill')));
      await tester.pumpAndSettle();
      expect(find.text('Check the bill before sending'), findsOneWidget);
      expect(find.text('Copied, for you to paste and send'), findsOneWidget);
      expect(find.text('2 h 00 m at \$90/hour'), findsOneWidget);
      expect(find.byKey(const Key('billAmountDiffers')), findsNothing);
      expect(
        find.text(
          'Hi Carol, here\'s the bill for your organizing session on '
          '11/13/26 (\$180). Thank you!',
        ),
        findsOneWidget,
      );
      FilledButton send() =>
          tester.widget<FilledButton>(find.byKey(const Key('sendBill')));
      expect(send().onPressed, isNull);
      // Back to change the amount: the review says it's not the price.
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '150');
      await tester.tap(find.byKey(const Key('reviewBill')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billAmountDiffers')), findsOneWidget);
      expect(send().onPressed, isNull, reason: 'ticked again each time');
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '180');
      await tester.tap(find.byKey(const Key('reviewBill')));
      await tester.pumpAndSettle();
      expect(copied, isNull, reason: 'nothing sent yet');
      expect(store.loadAddresses().single.billing, isEmpty);
      await tester.tap(find.byKey(const Key('billChecked')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sendBill')));
      await tester.pumpAndSettle();
      expect(
        copied,
        'Hi Carol, here\'s the bill for your organizing session on '
        '11/13/26 (\$180). Thank you!',
      );
      expect(
        store.loadAddresses().single.billing['s1']!.status,
        BillingStatus.billed,
      );
      expect(find.text('Resend'), findsOneWidget);
    });

    testWidgets('the payment method is picked on the session apart from who '
        'pays, and a Venmo bill says where to send it', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          hourlyRate: 90,
          primaryPayment: PreferredPayment.creditCard,
          scheduled: [
            ScheduledJob(
              id: 's1',
              start: DateTime(2026, 11, 13, 9),
              end: DateTime(2026, 11, 13, 11),
            ),
          ],
        ),
      ]);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      await openBillingSessions(tester);
      await tester.tap(find.text('Edit session').first);
      await tester.pumpAndSettle();

      // Who pays, and how, are separate rows; how starts as Carol's way.
      expect(find.text('Carol Lee'), findsWidgets);
      expect(
        find.text('Credit card · how Carol Lee likes to pay'),
        findsOneWidget,
      );
      await tester.tap(find.text('Credit card · how Carol Lee likes to pay'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('payWithPick')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Venmo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(
        store.loadAddresses().single.sessionEdits['s1']!.payWith,
        PreferredPayment.venmo,
      );
      expect(find.text('Venmo  (edited)', findRichText: true), findsOneWidget);
      // Carol still likes to pay by card; only this session changed.
      expect(
        store.loadAddresses().single.primaryPayment,
        PreferredPayment.creditCard,
      );

      // The bill has no link; with no handle in Settings, the review says.
      await tester.ensureVisible(find.text('Send bill'));
      await tester.tap(find.text('Send bill'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Paid by Venmo: no Stripe link.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('reviewBill')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billNoHandle')), findsOneWidget);
      await tester.tap(find.byKey(const Key('billChecked')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sendBill')));
      await tester.pumpAndSettle();
      expect(
        copied,
        'Hi Carol, here\'s the bill for your organizing session on '
        '11/13/26 (\$180). You can pay by Venmo. Thank you!',
      );
    });
  });

  group('Booking ahead', () {
    testWidgets('Billing opens on Payments; a session paid ahead is under '
        'Paid', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          hourlyRate: 80,
          scheduled: [
            ScheduledJob(
              id: 's1',
              start: DateTime(2026, 11, 23, 9),
              end: DateTime(2026, 11, 23, 11),
            ),
          ],
          billing: {
            's1': SessionBilling(
              status: BillingStatus.paid,
              method: PaymentMethod.zelle,
              paidOn: DateTime(2026, 11, 18),
              amount: 160,
            ),
          },
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FloatingActionButton, 'Add payment'),
        findsOneWidget,
      );
      await openBillingSessions(tester);
      expect(
        // A section heading, not the bottom bar's Upcoming tab.
        find.descendant(
          of: find.byType(ListView),
          matching: find.text('Upcoming'),
        ),
        findsNothing,
      );
      expect(
        find.text('Nothing to bill. Every session is billed or paid.'),
        findsOneWidget,
      );
      expect(find.text('Paid in 2026'), findsOneWidget);
      expect(find.text('Scheduled'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Scheduled')).dy,
        greaterThan(tester.getTopLeft(find.text('Paid in 2026')).dy),
      );
    });

    testWidgets('a billed session\'s extra expenses can still be changed, '
        'and say when the bill sent is out of date', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          hourlyRate: 80,
          // A Monday morning: no surcharge.
          scheduled: [
            ScheduledJob(
              id: 's1',
              start: DateTime(2026, 11, 23, 9),
              end: DateTime(2026, 11, 23, 11),
            ),
          ],
          // Sent: a link for the 2 hours, $160.
          billing: {
            's1': SessionBilling(
              status: BillingStatus.billed,
              link: SessionPaymentLink(
                id: 'plink_1',
                url: 'https://buy.stripe.com/test_1',
                amount: 160,
                createdOn: DateTime(2026, 11, 18),
              ),
            ),
          },
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      await openBillingSessions(tester);
      await tester.tap(find.text('Edit session').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billOutOfDate')), findsNothing);

      await tester.tap(find.byKey(const Key('addExtra')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('extraWhat')), 'Bins');
      await tester.enterText(find.byKey(const Key('extraAmount')), '25');
      await tester.tap(find.widgetWithText(FilledButton, 'Add').last);
      await tester.pumpAndSettle();
      expect(
        store.loadAddresses().single.sessionEdits['s1']!.extras.single.amount,
        25,
      );
      expect(
        find.text(
          'The bill sent was for \$160.00, but the session now comes to '
          '\$185.00. Resend the bill to send a link for the new amount.',
        ),
        findsOneWidget,
      );
      expect(find.text('Resend pre-pay link'), findsOneWidget);
    });

    testWidgets('Billing adds sessions and bills for extras; rows open '
        'details and are shaded', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          hourlyRate: 80,
          primaryPayment: PreferredPayment.check,
          contacts: const [
            ClientContact(
              id: 'p',
              name: 'Dan Lee',
              email: 'dan@example.com',
              pays: true,
              payment: PreferredPayment.zelle,
              taxReceipt: true,
            ),
          ],
          scheduled: [
            ScheduledJob(
              id: 's1',
              start: DateTime(2026, 11, 13, 9),
              end: DateTime(2026, 11, 13, 11),
            ),
          ],
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Billing'));
      await tester.pumpAndSettle();
      await openBillingSessions(tester);

      // A bill for extra work, by time at Carol's rate.
      await tester.tap(find.text('Bill for extras'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('extraBillClient')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carol Lee').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'What it was for'),
        'Researched storage units',
      );
      await tester.enterText(find.byKey(const Key('extraBillValue')), '1:30');
      await tester.pumpAndSettle();
      expect(find.text('1 h 30 m at \$80/hour = \$120.00'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Add bill'));
      await tester.pumpAndSettle();
      final carol = store.loadAddresses().single;
      expect(carol.charges.single.amount, 120);
      expect(carol.charges.single.minutes, 90);
      expect(find.text('Extra work'), findsOneWidget);
      expect(find.byTooltip('Researched storage units'), findsOneWidget);
      expect(find.text('2 · \$280.00'), findsOneWidget, reason: 'to bill');

      // Every other row is shaded.
      final shaded = [
        for (final t in tester.widgetList<Table>(find.byType(Table)))
          for (final (i, row) in t.children.indexed)
            if (i > 0) (row.decoration as BoxDecoration?)?.color,
      ];
      expect(shaded.first, isNull);
      expect(shaded[1], isNotNull);

      // A row opens its details.
      await tester.tap(find.text('Extra work'));
      await tester.pumpAndSettle();
      expect(find.text('Bill for extras'), findsOneWidget);
      expect(find.text('Delete bill'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Add a session ahead, paid for by Dan.
      await tester.tap(
        find.widgetWithText(FloatingActionButton, 'Add session'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addSessionClient')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carol Lee').last);
      await tester.pumpAndSettle();
      expect(find.text('Carol Lee · Check'), findsOneWidget, reason: 'payer');
      await tester.tap(find.byKey(const Key('addSessionPayer')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dan Lee · Zelle · tax receipt').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
      await tester.pumpAndSettle();
      // No Upcoming section on Billing: it's under Need to bill until
      // it's billed (upcoming sessions are listed on Clients).
      expect(
        // A section heading, not the bottom bar's Upcoming tab.
        find.descendant(
          of: find.byType(ListView),
          matching: find.text('Upcoming'),
        ),
        findsNothing,
      );
      expect(find.text('Scheduled'), findsOneWidget);
      // How Dan pays, and that he needs tax receipts; Carol pays by
      // check and hasn't said.
      expect(find.text('Zelle'), findsOneWidget);
      expect(find.text('Yes'), findsOneWidget);
      expect(find.text('Check'), findsWidgets);
      expect(find.text('Not marked'), findsWidgets);
      expect(find.text('Send pre-pay link'), findsOneWidget);
      final booked = store.loadAddresses().single;
      expect(booked.scheduled, hasLength(2));
      final ahead = booked.scheduled.last;
      expect(ahead.start, DateTime(2026, 11, 20, 9), reason: 'tomorrow, 9 AM');
      expect(booked.sessionEdits[ahead.id]?.payerId, 'p');

      // The client's name isn't a link: Edit session and Edit client are.
      expect(find.text('Carol Lee'), findsWidgets);
      await tester.tap(find.text('Edit session').first);
      await tester.pumpAndSettle();
      expect(find.byType(BackButton), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit client').first);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Carol Lee'), findsOneWidget);

      // The sidebar's first button: back to all clients, on the Clients
      // tab, though the page was opened from Billing.
      await tester.tap(find.byKey(const Key('allClients')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Clients'), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Carol Lee'), findsNothing);
      expect(find.text('Next session · Tomorrow · 9:00 AM'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Billing'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Billing'), findsOneWidget);
    });

    testWidgets('a session with no date yet is Not scheduled until a day '
        'is picked, and can be postponed; the bottom bar opens main pages', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        const SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          addressLabel: 'Home',
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      final nav = find.byType(NavigationBar);
      // Upcoming and Leads are in the header, the rest on the bottom bar.
      Future<void> tab(String name) async {
        final onBar = find.descendant(of: nav, matching: find.text(name));
        await tester.tap(
          onBar.evaluate().isEmpty ? find.byKey(Key('header$name')) : onBar,
        );
        await tester.pumpAndSettle();
      }

      await tab('Billing');
      await openBillingSessions(tester);
      await tester.tap(
        find.widgetWithText(FloatingActionButton, 'Add session'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addSessionClient')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carol Lee').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addSessionUndated')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
      await tester.pumpAndSettle();
      expect(store.loadAddresses().single.scheduled.single.undated, isTrue);
      expect(find.text('No date yet'), findsOneWidget);
      expect(find.text('Not scheduled'), findsOneWidget);
      // Carol hasn't said how she pays, or asked for tax receipts.
      expect(find.text('No preference'), findsOneWidget);
      expect(find.text('Not marked'), findsOneWidget);
      // Its address by name; tapping it shows the full address.
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('5 Pine Rd, Parkville, MD'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Navigate'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Pick a day: it's Scheduled.
      await tester.tap(find.text('Not scheduled'));
      await tester.pumpAndSettle();
      expect(find.text('Session details'), findsOneWidget);
      await tester.tap(find.text('Pick a day'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      var booking = store.loadAddresses().single.scheduled.single;
      expect(booking.undated, isFalse);
      expect(booking.start, DateTime(2026, 11, 20, 9), reason: 'tomorrow');
      expect(find.text('Scheduled'), findsOneWidget);
      // When it is, clearly at the top.
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.text('Friday, November 20, 2026'), findsOneWidget);
      expect(find.text('9:00 AM – 12:00 PM · 3 h 00 m'), findsOneWidget);
      expect(find.byTooltip('Change day or time'), findsOneWidget);
      // And on the clients list.
      await tab('Clients');
      expect(find.text('Next session · Tomorrow · 9:00 AM'), findsOneWidget);
      // Not listed on All clients any more: on the Upcoming tab.
      expect(find.byKey(const Key('upcomingSessions')), findsNothing);
      await tab('Upcoming');
      expect(find.text('Sessions (1)'), findsOneWidget);
      expect(find.text('Tomorrow · 9:00 AM–12:00 PM'), findsOneWidget);
      // Under the client's name, which opens them.
      expect(find.byKey(const Key('upcomingClient:c1')), findsOneWidget);
      expect(find.text('1 session'), findsOneWidget);
      expect(find.text('Home'), findsWidgets);
      await tester.tap(find.text('Tomorrow · 9:00 AM–12:00 PM'));
      await tester.pumpAndSettle();
      expect(find.text('Session details'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tab('Billing');
      await tester.tap(find.text('Scheduled'));
      await tester.pumpAndSettle();

      // Postpone: Not scheduled again, keeping its times.
      await tester.tap(find.text('Postpone'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Postpone').last);
      await tester.pumpAndSettle();
      booking = store.loadAddresses().single.scheduled.single;
      expect(booking.undated, isTrue);
      expect(find.text('Not scheduled'), findsOneWidget);
      expect(find.byTooltip('Pick a day'), findsOneWidget);

      // The bottom bar opens Billing's main page, not these details.
      await tab('Upcoming');
      expect(find.text('No sessions booked ahead.'), findsOneWidget);
      // The toggle switches to consultations, as Billing's does.
      await tester.tap(find.text('Consultations (0)'));
      await tester.pumpAndSettle();
      expect(find.text('No consultations booked.'), findsOneWidget);
      expect(find.text('No sessions booked ahead.'), findsNothing);
      await tester.tap(find.text('Sessions (0)'));
      await tester.pumpAndSettle();
      await tab('Clients');
      expect(find.text('Session not scheduled'), findsOneWidget);
      expect(find.textContaining('Next session'), findsNothing);
      await tab('Billing');
      expect(find.text('Session details'), findsNothing);
      expect(find.text('Not scheduled'), findsOneWidget);
      // Tapping the open tab does the same.
      await tester.tap(find.text('Not scheduled'));
      await tester.pumpAndSettle();
      expect(find.text('Session details'), findsOneWidget);
      await tab('Billing');
      expect(find.text('Session details'), findsNothing);
    });

    testWidgets('a session can go to several of the client\'s addresses, '
        'picked when booking (the main one by default) or changed later', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryLocalStore();
      await store.saveAddresses([
        const SavedAddress(
          id: 'c1',
          name: 'Carol Lee',
          address: '5 Pine Rd, Parkville, MD',
          addressLabel: 'Home',
          locations: [
            ClientLocation(
              id: 'su',
              label: 'Storage unit',
              address: '9 Store Way, Towson, MD',
            ),
          ],
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            googleAccountServiceProvider.overrideWithValue(null),
            placesServiceProvider.overrideWithValue(null),
            distanceServiceProvider.overrideWithValue(
              const DemoDistanceService(),
            ),
            clockProvider.overrideWithValue(() => DateTime(2026, 11, 19, 9)),
          ],
          child: const MileageApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Billing'),
        ),
      );
      await tester.pumpAndSettle();
      await openBillingSessions(tester);
      await tester.tap(
        find.widgetWithText(FloatingActionButton, 'Add session'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addSessionClient')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carol Lee').last);
      await tester.pumpAndSettle();
      // The main address checked to start with, and it can't be the only
      // one unchecked.
      CheckboxListTile box(String key) =>
          tester.widget<CheckboxListTile>(find.byKey(Key(key)));
      expect(box('stop:main').value, isTrue);
      expect(box('stop:main').onChanged, isNull);
      expect(box('stop:su').value, isFalse);
      // Home, then the storage unit.
      await tester.tap(find.byKey(const Key('stop:su')));
      await tester.pumpAndSettle();
      expect(box('stop:main').onChanged, isNotNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
      await tester.pumpAndSettle();
      var booking = store.loadAddresses().single.scheduled.single;
      expect(booking.stops, ['', 'su']);
      // Listed by both.
      expect(find.text('Home, Storage unit'), findsOneWidget);

      // Just the storage unit, changed on its details page.
      await tester.tap(find.text('Scheduled'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Home · 5 Pine Rd, Parkville, MD\n'
          'Storage unit · 9 Store Way, Towson, MD',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Change addresses'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stop:main')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      booking = store.loadAddresses().single.scheduled.single;
      expect(booking.stops, ['su']);
      expect(
        find.text('Storage unit · 9 Store Way, Towson, MD'),
        findsOneWidget,
      );
    });
  });
}

/// Drives out take 35 minutes and drives back 45.
class _OneWayStreets implements RouteMeasurer {
  final asked = <(String, String)>[];

  @override
  Future<RouteMeasure> measure(Place from, Place to) async {
    asked.add((from.address.split(',').first, to.address.split(',').first));
    final home = to.address.startsWith('9 Far') ? 35 : 45;
    return (miles: 30.0, minutes: home);
  }
}

/// Billing opens on Payments: switches to its Sessions.
Future<void> openBillingSessions(WidgetTester tester) async {
  await tester.tap(find.textContaining('Sessions ('));
  await tester.pumpAndSettle();
}
