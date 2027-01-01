// Phone-size screenshots of the whole app, for checking layouts by eye.
//
//   flutter test test_phone --update-goldens
//
// writes PNGs to test_phone/goldens/<size>/ (ignored by git) and prints
// any layout overflows per screen. Not part of the normal `flutter test`
// run (it lives outside test/).

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mileage_log/app.dart';
import 'package:mileage_log/models/club_member.dart';
import 'package:mileage_log/models/lead.dart';
import 'package:mileage_log/models/money.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/models/webinar.dart';
import 'package:mileage_log/services/google_account.dart';
import 'package:mileage_log/services/google_calendar.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:mileage_log/services/secret_store.dart';
import 'package:mileage_log/services/stripe.dart';
import 'package:mileage_log/state/calendar_provider.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:mileage_log/state/session_calendar.dart';
import 'package:mileage_log/state/stripe_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/fakes.dart';
import '../test/settings_sync_test.dart'
    show FakeAccount, FakeRemote, FakeSheet, FakeStripe;

// ------------------------------------------------------------------ data

final now = DateTime(2026, 12, 15, 10);

const home = Place(
  label: 'Home',
  address: '4021 Harford Road, Parkville, MD 21234, USA',
  placeId: 'home',
  lat: 39.37,
  lng: -76.55,
);

const places = [
  home,
  Place(
    label: 'Longwood Meadows',
    address: '12345 Longwood Meadows Boulevard, Apt 2207, Towson, MD 21204',
    placeId: 'longwood',
    lat: 39.40,
    lng: -76.60,
  ),
  Place(
    label: 'Self Storage Plus',
    address: '8800 Industrial Parkway, Unit 418, White Marsh, MD 21162',
    placeId: 'storage',
    lat: 39.38,
    lng: -76.45,
  ),
];

TravelMeasure far(int there, int back, double miles) => TravelMeasure(
  from: 'Parkville, MD',
  to: 'x',
  minutes: there,
  miles: miles,
  backMinutes: back,
  freeMinutes: 30,
);

final hendricks = SavedAddress(
  id: 'hendricks',
  name: 'Hendricks Family Estate Organizing',
  contactName: 'Margaret Hendricks-Whitfield',
  contactLabel: 'Owner and primary decision maker',
  email: 'margaret.hendricks-whitfield@example.com',
  phone: '(410) 555-0142',
  address: '12345 Longwood Meadows Boulevard, Apt 2207, Towson, MD 21204, USA',
  addressLabel: 'Main house on the hill',
  placeId: 'longwood',
  lat: 39.40,
  lng: -76.60,
  primaryPayment: PreferredPayment.creditCard,
  primaryTaxReceipt: true,
  hourlyRate: 85,
  travel: far(52, 58, 38.4),
  storedStatus: ClientStatus.active,
  policiesSignedOn: DateTime(2026, 10, 3),
  consultationOn: DateTime(2026, 9, 28),
  locations: [
    ClientLocation(
      id: 'storage',
      label: 'Storage unit #418 (climate controlled)',
      address: '8800 Industrial Parkway, Unit 418, White Marsh, MD 21162, USA',
      placeId: 'storage',
      lat: 39.38,
      lng: -76.45,
      travel: far(24, 26, 14.2),
    ),
    ClientLocation(
      id: 'cottage',
      label: 'Lake cottage',
      address: '77 Deep Creek Lake Shoreline Drive, McHenry, MD 21541, USA',
      placeId: 'cottage',
      large: true,
      travel: far(175, 181, 182.6),
    ),
  ],
  contacts: const [
    ClientContact(
      id: 'daniel',
      name: 'Daniel Whitfield',
      label: 'Spouse',
      phone: '(410) 555-0187',
      email: 'daniel.whitfield.longemailaddress@example.com',
      pays: true,
      payment: PreferredPayment.venmo,
      taxReceipt: true,
      signsPolicies: true,
    ),
    ClientContact(
      id: 'jen',
      name: 'Jennifer Hendricks-Alvarez',
      label: 'Adult daughter (out of state)',
      email: 'jen.alvarez@example.com',
      taxReceipt: true,
    ),
    ClientContact(
      id: 'pm',
      name: 'Evergreen Property Management Services LLC',
      label: 'Property manager',
      phone: '(443) 555-0100',
      pays: true,
      payment: PreferredPayment.check,
    ),
  ],
  scheduled: [
    ScheduledJob(
      id: 'h-up1',
      start: DateTime(2026, 12, 17, 9),
      end: DateTime(2026, 12, 17, 13, 30),
      stops: const ['', 'storage'],
      notes: 'Bring the label maker and 20 bankers boxes for the basement.',
    ),
    ScheduledJob(
      id: 'h-up2',
      start: DateTime(2026, 12, 22, 17, 30),
      end: DateTime(2026, 12, 22, 20, 30),
    ),
    ScheduledJob(
      id: 'h-undated',
      start: DateTime(2026, 12, 15, 9),
      end: DateTime(2026, 12, 15, 12),
      undated: true,
    ),
    ScheduledJob(
      id: 'h-paid',
      start: DateTime(2026, 12, 2, 9),
      end: DateTime(2026, 12, 2, 13),
    ),
    ScheduledJob(
      id: 'h-billed',
      start: DateTime(2026, 11, 25, 9),
      end: DateTime(2026, 11, 25, 14),
    ),
    ScheduledJob(
      id: 'h-tobill',
      start: DateTime(2026, 11, 18, 13),
      end: DateTime(2026, 11, 18, 18, 15),
    ),
    ScheduledJob(
      id: 'h-cash',
      start: DateTime(2026, 11, 4, 9),
      end: DateTime(2026, 11, 4, 12),
    ),
  ],
  billing: {
    'h-paid': SessionBilling(
      status: BillingStatus.paid,
      method: PaymentMethod.stripeCard,
      paidOn: DateTime(2026, 12, 3),
      amount: 412.50,
      stripeId: 'cs_paid1',
    ),
    'h-billed': SessionBilling(
      status: BillingStatus.billed,
      link: SessionPaymentLink(
        id: 'plink_9',
        url: 'https://buy.stripe.com/test_plink_9',
        amount: 512.75,
        createdOn: DateTime(2026, 11, 26),
      ),
    ),
    'h-cash': SessionBilling(
      status: BillingStatus.paid,
      method: PaymentMethod.check,
      paidOn: DateTime(2026, 11, 6),
      amount: 255,
    ),
  },
  sessionEdits: const {
    'h-billed': SessionEdit(
      payerId: 'pm',
      notes: 'Ran 45 minutes over to finish the garage shelving.',
    ),
  },
  charges: [
    ClientCharge(
      id: 'x1',
      date: DateTime(2026, 12, 2),
      description: 'Extra time sorting the garage overflow boxes and donations',
      amount: 127.50,
      minutes: 90,
      sessionKey: 'h-paid',
    ),
  ],
  notes:
      'Gate code 4471. Dog (Biscuit) is friendly. Prefers mornings. Parking '
      'on the left side of the driveway only; the right side is the '
      'neighbor\'s.',
);

final clients = <SavedAddress>[
  hendricks,
  SavedAddress(
    id: 'okonkwo',
    name: 'Okonkwo-Bartholomew Residence',
    contactName: 'Chiamaka Okonkwo-Bartholomew',
    email: 'chiamaka.okonkwo.bartholomew@example.com',
    phone: '(667) 555-0110',
    address: '901 West University Parkway, Unit 14B, Baltimore, MD 21210, USA',
    storedStatus: ClientStatus.consultationScheduled,
    consultationAt: DateTime(2026, 12, 18, 15, 30),
  ),
  SavedAddress(
    id: 'pemberton',
    name: 'Pemberton & Sons Antique Restoration Workshop',
    email: 'office@example.com',
    address: '3 Old Mill Road, Sparks Glencoe, MD 21152, USA',
    storedStatus: ClientStatus.policyDoc,
    consultationOn: DateTime(2026, 12, 1),
    travel: far(41, 44, 27.9),
  ),
  const SavedAddress(
    id: 'lee',
    name: 'Lee',
    address: '5 Elm St, Parkville, MD 21234, USA',
    storedStatus: ClientStatus.newClient,
  ),
  SavedAddress(
    id: 'vasquez',
    name: 'Vasquez-Montgomery Downsizing Project',
    contactName: 'Rosalind Vasquez-Montgomery',
    phone: '(410) 555-0199',
    email: 'rosalind@example.com',
    address: '2200 Fallsway Senior Living Community, Room 312, Towson, MD',
    storedStatus: ClientStatus.active,
    policiesSignedOn: DateTime(2026, 11, 1),
    primaryPays: false,
    contacts: const [
      ClientContact(
        id: 'son',
        name: 'Marcus Vasquez',
        label: 'Son (pays)',
        email: 'marcus.v@example.com',
        pays: true,
        payment: PreferredPayment.zelle,
      ),
    ],
    scheduled: [
      ScheduledJob(
        id: 'v-up',
        start: DateTime(2026, 12, 16, 13),
        end: DateTime(2026, 12, 16, 16),
      ),
      ScheduledJob(
        id: 'v-past',
        start: DateTime(2026, 12, 9, 13),
        end: DateTime(2026, 12, 9, 16),
      ),
    ],
  ),
  const SavedAddress(
    id: 'arch',
    name: 'Archived Client With An Exceptionally Long Business Name Inc',
    address: '1 Nowhere Lane, Baltimore, MD 21201, USA',
    storedStatus: ClientStatus.archived,
  ),
];

Map<String, dynamic> records(Map<String, Map<String, dynamic>> byId) => {
  for (final e in byId.entries)
    e.key: {'v': e.value, 'at': DateTime.utc(2026, 12, 1).toIso8601String()},
};

final leads = [
  Lead(
    id: 'l1',
    submitted: '12/14/2026 18:22:10',
    submittedAt: DateTime(2026, 12, 14, 18, 22),
    name: 'Bartholomew Featherstonehaugh-Smythe',
    phone: '(410) 555-0123',
    email: 'bartholomew.featherstonehaugh.smythe@example.com',
    address: '4400 North Charles Street, Apartment 1203, Baltimore, MD 21218',
    help:
        'We are moving my mother out of the family home of 45 years into '
        'assisted living and need help sorting, donating and packing.',
    heardFrom: 'A friend from church recommended you',
  ),
  Lead(
    id: 'l2',
    submitted: '12/10/2026 09:01:00',
    submittedAt: DateTime(2026, 12, 10, 9, 1),
    name: 'Ana Lu',
    email: 'ana@example.com',
    help: 'Pantry',
  ),
  Lead(
    id: 'l3',
    submitted: '11/30/2026 12:00:00',
    submittedAt: DateTime(2026, 11, 30, 12),
    name: 'Ricardo Montalbán-Esposito',
    phone: '(443) 555-0177',
    help: 'Garage and basement.',
    heardFrom: 'Instagram',
  ),
];

final members = {
  'm1': ClubMember(
    id: 'm1',
    email: 'penelope.worthington-castellanos@example.com',
    name: 'Penelope Worthington-Castellanos',
    phone: '(410) 555-0155',
    joined: DateTime(2026, 9, 2),
    areas: 'Closets, paperwork, the kitchen junk drawer',
    topics: 'Holiday decorations, digital photos',
    notes: 'Asked about a gift card for her sister.',
  ).toJson(),
  'm2': ClubMember(
    id: 'm2',
    email: 'sam@example.com',
    name: 'Sam',
    joined: DateTime(2026, 11, 20),
    mailingList: false,
  ).toJson(),
  'm3': const ClubMember(
    id: 'm3',
    email: 'margaret.hendricks-whitfield@example.com',
    name: 'Margaret Hendricks-Whitfield',
  ).toJson(),
};

final registrations = [
  ClubRegistration(
    id: 'r1',
    at: DateTime(2026, 12, 12, 20, 5),
    email: 'new.member.with.long.address@example.com',
    name: 'Genevieve Abernathy-Kowalczyk',
    mailingList: true,
    areas: 'Garage, attic, the spare bedroom that became a storage room',
    topics: 'Downsizing, decluttering with kids',
  ),
];

final webinars = {
  'w1': Webinar(
    id: 'w1',
    start: DateTime(2026, 12, 18, 19),
    topic: 'Holiday decorations: storing, labeling and letting go',
    link: 'https://meet.example.com/abc-defg-hij',
  ).toJson(),
  'w2': Webinar(
    id: 'w2',
    start: DateTime(2026, 11, 20, 19),
    topic: 'Paper clutter',
    link: 'https://meet.example.com/xyz',
  ).toJson(),
};

final manualPayments = {
  'p1': ManualPayment(
    id: 'p1',
    date: DateTime(2026, 12, 8),
    amount: 1250,
    from: 'Baltimore County Library Foundation',
    description: 'Speaking fee: "Organizing for a fresh start" workshop',
    method: PaymentMethod.check,
    notes: 'Check #10442',
  ).toJson(),
  'p2': ManualPayment(
    id: 'p2',
    date: DateTime(2026, 11, 2),
    amount: 40,
    from: 'Sam',
    method: PaymentMethod.cash,
  ).toJson(),
};

final expenses = {
  'e1': Expense(
    id: 'e1',
    date: DateTime(2026, 12, 5),
    amount: 289.97,
    category: ExpenseCategory.supplies,
    vendor: 'The Container Store, Towson Town Center',
    method: 'Business Visa',
    notes: 'Drawer dividers, clear bins and a label maker for Hendricks',
  ).toJson(),
  'e2': Expense(
    id: 'e2',
    date: DateTime(2026, 11, 30),
    amount: 15.99,
    category: ExpenseCategory.software,
    vendor: 'Canva',
  ).toJson(),
};

final stripePayments = [
  StripePayment(
    id: 'cs_paid1',
    at: DateTime(2026, 12, 3, 14, 12),
    amount: 412.50,
    fee: 12.26,
    email: 'margaret.hendricks-whitfield@example.com',
    name: 'Margaret Hendricks-Whitfield',
    clientId: 'hendricks',
    sessionKey: 'h-paid',
  ),
  StripePayment(
    id: 'cs_unmatched',
    at: DateTime(2026, 12, 11, 9, 40),
    amount: 1875,
    fee: 54.68,
    email: 'someone.unknown.with.a.long.email@example.com',
    name: 'Christopher Abernathy-Kowalczyk',
    method: PaymentMethod.stripeAffirm,
  ),
  StripePayment(
    id: 'cs_refund',
    at: DateTime(2026, 11, 15, 16),
    amount: 60,
    fee: 2.04,
    refunded: 20,
    email: 'ana@example.com',
  ),
];

Map<String, Object> prefs() => {
  'settings_v1': jsonEncode({
    'home': home.toJson(),
    'spreadsheetId': 'sheet-1',
    'ratePerMile': 0.7,
    'bookingUrl': 'https://calendar.app.example.com/appointments/schedules/x',
  }),
  'addresses_v1': jsonEncode([for (final c in clients) c.toJson()]),
  'leads_v1': jsonEncode([for (final l in leads) l.toJson()]),
  'data_account_v1': 'me@example.com',
  'google_account_email_v1': 'me@example.com',
  LocalStore.manualPaymentsKey: jsonEncode(records(manualPayments)),
  LocalStore.expensesKey: jsonEncode(records(expenses)),
  LocalStore.clubMembersKey: jsonEncode(records(members)),
  LocalStore.webinarsKey: jsonEncode(records(webinars)),
  LocalStore.clubRegistrationsKey: jsonEncode([
    for (final r in registrations) r.toJson(),
  ]),
  'stripe_payments_v1': jsonEncode({
    'payments': [for (final p in stripePayments) p.toJson()],
    'checkedAt': DateTime(2026, 12, 15, 9, 55).toUtc().toIso8601String(),
  }),
  'trips_v1': jsonEncode([
    {
      'id': 't1',
      'date': DateTime(2026, 12, 15, 8, 10).toUtc().toIso8601String(),
      'from': home.toJson(),
      'to': hendricks.toPlace().toJson(),
      'miles': 38.4,
      'notes': '',
    },
  ]),
};

// ---------------------------------------------------------------- fakes

class PhoneCalendar implements CalendarSource, SessionEventWriter {
  @override
  Future<List<CalendarInfo>> calendars() async => const [
    CalendarInfo(id: 'me', name: 'Personal', color: 0xFF7986CB),
    CalendarInfo(
      id: 'biz',
      name: 'Dunn Record Keeping sessions and consultations',
      color: 0xFF33B679,
      canWrite: true,
    ),
  ];

  @override
  Future<List<CalendarEvent>> events(
    List<String> ids,
    DateTime from,
    DateTime to,
  ) async => [
    CalendarEvent(
      id: 'e1',
      calendarId: 'me',
      title: 'Pilates with the Tuesday group at the community center',
      start: DateTime(2026, 12, 15, 7),
      end: DateTime(2026, 12, 15, 8),
      location: '500 York Road, Towson, MD',
    ),
    CalendarEvent(
      id: 'e2',
      calendarId: 'me',
      title: 'Kids\' winter concert',
      start: DateTime(2026, 12, 17, 18),
      end: DateTime(2026, 12, 17, 19, 30),
    ),
    CalendarEvent(
      id: 'e3',
      calendarId: 'me',
      title: 'Holiday break',
      start: DateTime(2026, 12, 24),
      end: DateTime(2026, 12, 27),
      allDay: true,
    ),
    CalendarEvent(
      id: 'e4',
      calendarId: 'biz',
      title: 'Free consultation: Chiamaka Okonkwo-Bartholomew',
      start: DateTime(2026, 12, 18, 15, 30),
      end: DateTime(2026, 12, 18, 16, 15),
      guests: const ['chiamaka.okonkwo.bartholomew@example.com'],
    ),
  ];

  @override
  Future<void> put(String calendarId, SessionEvent e) async {}
  @override
  Future<void> addIfNew(String calendarId, SessionEvent e) async {}
  @override
  Future<void> remove(String calendarId, String bookingId) async {}
}

// ------------------------------------------------------------- harness

Future<void> loadFonts() async {
  const dir = '/usr/local/share/flutter/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async =>
      ByteData.sublistView(await File('$dir/$f').readAsBytes());
  final roboto = FontLoader('Roboto')
    ..addFont(read('Roboto-Regular.ttf'))
    ..addFont(read('Roboto-Medium.ttf'))
    ..addFont(read('Roboto-Bold.ttf'));
  await roboto.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(read('MaterialIcons-Regular.otf'));
  await icons.load();
}

class PhoneSize {
  const PhoneSize(this.name, this.width, this.height, {this.textScale = 1});
  final String name;
  final double width;
  final double height;
  final double textScale;
}

const sizes = [
  PhoneSize('360', 360, 780),
  PhoneSize('412', 412, 915),
  PhoneSize('360x1.3', 360, 780, textScale: 1.3),
];

/// Overflows reported per screen.
final overflows = <String, List<String>>{};

Future<void> pumpPhone(WidgetTester tester, PhoneSize size) async {
  tester.view.physicalSize = Size(size.width * 2, size.height * 2);
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = size.textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues(prefs());
  final store = LocalStore(await SharedPreferences.getInstance());
  final secrets = MemorySecretStore('test-key-0123456789abcd');
  await secrets.setStripeKey('sk_test_phoneaudit');
  final account = FakeAccount()
    ..signedIn = true
    ..granted.add(calendarScope);
  final stripe = FakeStripe()..payments.addAll(stripePayments);
  final sheet = FakeSheet()..sheets['sheet-1'] = {};
  sheet.formResponses['sheet-1'] = [
    [
      'Timestamp',
      'Name',
      'Phone number',
      'Email',
      'Address',
      'What can I help you with?',
      'How did you hear about me?',
    ],
    for (final l in leads)
      [l.submitted, l.name, l.phone, l.email, l.address, l.help, l.heardFrom],
  ];
  List<String> policyRow(String at, String email, String name) => [
    at,
    email,
    'Yes',
    'Yes',
    'Yes',
    name,
    at.split(' ').first,
  ];
  sheet.policyResponses['sheet-1'] = {
    'Form Responses 3': [
      [
        'Timestamp',
        'Email',
        'I agree to pay the hourly rate of \$85/hour via cash, check, credit '
            'card, or Zelle® prior to the session.',
        'I agree to the cancelation policy',
        'I am requesting donation receipts for taxes.',
        'The typing of my name will serve as my legally binding signature.',
        'Today\'s Date',
      ],
      policyRow(
        '10/3/2026 9:12:00',
        'margaret.hendricks-whitfield@example.com',
        'Margaret Hendricks-Whitfield',
      ),
      policyRow(
        '12/14/2026 21:40:00',
        'unknown.signer.with.long.email@example.com',
        'Theodora Vanderbilt-Ashcombe',
      ),
    ],
  };
  sheet.clubResponses['sheet-1'] = [
    [
      'Timestamp',
      'Email Address',
      'Name',
      'Added to the mailing list?',
      'Which areas do you struggle to manage?',
      'What topics are you interested in?',
    ],
    for (final r in registrations)
      [
        '${r.at.month}/${r.at.day}/${r.at.year} ${r.at.hour}:0${r.at.minute}:00',
        r.email,
        r.name,
        'Yes',
        r.areas,
        r.topics,
      ],
  ];
  final calendar = PhoneCalendar();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        secretStoreProvider.overrideWithValue(secrets),
        placesServiceProvider.overrideWithValue(FakePlacesService(places)),
        distanceServiceProvider.overrideWithValue(
          FakeDistanceService(miles: 38.4),
        ),
        routeMeasurerProvider.overrideWithValue(null),
        clockProvider.overrideWithValue(() => now),
        googleAccountServiceProvider.overrideWithValue(account),
        settingsRemoteFactoryProvider.overrideWithValue((_) => FakeRemote()),
        mileageSheetFactoryProvider.overrideWithValue((_) => sheet),
        calendarSourceFactoryProvider.overrideWithValue((_) => calendar),
        sessionEventWriterFactoryProvider.overrideWithValue((_) => calendar),
        stripeSourceFactoryProvider.overrideWithValue((_) => stripe),
      ],
      child: const MileageApp(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Runs [body] for every phone size, collecting overflows.
void phoneTest(
  String name,
  Future<void> Function(WidgetTester tester, Shooter shoot) body,
) {
  for (final size in sizes) {
    testWidgets('$name @ ${size.name}', (tester) async {
      final original = FlutterError.onError;
      String current = name;
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains('overflowed')) {
          final lines = details.toString().split('\n');
          final i = lines.indexWhere(
            (l) => l.contains('relevant error-causing widget'),
          );
          final where = i < 0
              ? ''
              : lines.skip(i + 1).take(2).map((l) => l.trim()).join(' ');
          (overflows['${size.name} $current'] ??= []).add(
            '${text.split('\n').first} $where',
          );
        } else {
          original?.call(details);
        }
      };
      try {
        await pumpPhone(tester, size);
        await body(tester, (shot) async {
          current = shot;
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/${size.name}/$shot.png'),
          );
        });
      } finally {
        FlutterError.onError = original;
      }
      final mine = overflows.entries.where(
        (e) => e.key.startsWith('${size.name} '),
      );
      for (final e in mine) {
        // ignore: avoid_print
        print('OVERFLOW ${e.key}: ${e.value.toSet().join(' | ')}');
      }
      overflows.removeWhere((k, _) => k.startsWith('${size.name} '));
    });
  }
}

typedef Shooter = Future<void> Function(String name);

/// Opens a main tab: on the bottom bar, in the header (Upcoming, Leads),
/// or Settings by its gear.
Future<void> tab(WidgetTester tester, String label) async {
  final onBar = find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );
  await tester.tap(switch (label) {
    'Settings' => find.byKey(const Key('openSettings')).hitTestable().first,
    'Upcoming' || 'Leads' => find.byKey(Key('header$label')),
    _ => onBar,
  });
  await tester.pumpAndSettle();
}

/// Scrolls the page's main list down by about a screen.
Future<void> scrollDown(WidgetTester tester, {double by = 600}) async {
  final scrollables = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  // The biggest one on screen is the page's.
  Finder? best;
  var area = 0.0;
  for (var i = 0; i < scrollables.evaluate().length; i++) {
    final f = scrollables.at(i);
    if (!f.hitTestable().evaluate().isNotEmpty) continue;
    final s = tester.getSize(f);
    if (s.width * s.height > area) {
      area = s.width * s.height;
      best = f;
    }
  }
  if (best == null) return;
  await tester.drag(best, Offset(0, -by), warnIfMissed: false);
  await tester.pumpAndSettle();
}

Future<void> shootPage(
  WidgetTester tester,
  Shooter shoot,
  String name, {
  int pages = 3,
}) async {
  await shoot('${name}_1');
  for (var i = 2; i <= pages; i++) {
    await scrollDown(tester);
    await shoot('${name}_$i');
  }
}

Future<void> tapText(WidgetTester tester, String text) =>
    tapFinder(tester, find.text(text));

/// Scrolls until [f] is built, brings it on screen and taps it.
Future<void> tapFinder(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 12 && f.evaluate().isEmpty; i++) {
    await scrollDown(tester, by: 400);
  }
  for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
    await scrollDown(tester, by: -400);
  }
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
  await tester.tap(f.first, warnIfMissed: false);
  await tester.pumpAndSettle();
}

// ---------------------------------------------------------------- tests

void main() {
  setUpAll(loadFonts);

  phoneTest('tabs', (tester, shoot) async {
    await shootPage(tester, shoot, 'clients');
    await tab(tester, 'Leads');
    await shootPage(tester, shoot, 'leads', pages: 2);
    await tab(tester, 'Club');
    await shootPage(tester, shoot, 'club', pages: 3);
    await tab(tester, 'Calendar');
    await shootPage(tester, shoot, 'calendar', pages: 2);
    await tab(tester, 'Billing');
    await shootPage(tester, shoot, 'billing', pages: 3);
    await tab(tester, 'Settings');
    await shootPage(tester, shoot, 'settings', pages: 6);
    await tester.tap(find.byKey(const Key('headerDay')));
    await tester.pumpAndSettle();
    await shoot('day_overview');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  phoneTest('client', (tester, shoot) async {
    await tapText(tester, hendricks.name);
    await shootPage(tester, shoot, 'client', pages: 10);
  });

  phoneTest('client_editors', (tester, shoot) async {
    await tapText(tester, hendricks.name);
    await tapText(tester, 'Daniel Whitfield');
    await shoot('contact_editor_1');
    await scrollDown(tester, by: 400);
    await shoot('contact_editor_2');
    await tapFinder(
      tester,
      find.byTooltip('Edit ${hendricks.locations.first.label}'),
    );
    await shoot('address_editor_1');
    await scrollDown(tester, by: 400);
    await shoot('address_editor_2');
  });

  phoneTest('new_client', (tester, shoot) async {
    await tapText(tester, 'Add client');
    await shoot('new_client_1');
    await tester.enterText(find.byType(TextField).first, hendricks.name);
    await tapText(tester, 'Add a contact');
    await shoot('new_client_contact');
    await scrollDown(tester, by: 500);
    await shoot('new_client_contact_2');
    await scrollDown(tester, by: 500);
    await shoot('new_client_3');
  });

  phoneTest('session', (tester, shoot) async {
    await tab(tester, 'Billing');
    await tapText(tester, '12/17/26');
    await shootPage(tester, shoot, 'session_upcoming', pages: 4);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapText(tester, hendricks.name);
    await scrollDown(tester, by: 1400);
    await shoot('client_sessions');
  });

  phoneTest('billing_more', (tester, shoot) async {
    await tab(tester, 'Billing');
    await tapFinder(tester, find.textContaining('Payments ('));
    await shootPage(tester, shoot, 'payments', pages: 3);
    await tapFinder(tester, find.text('Baltimore County Library Foundation'));
    await shoot('payment_dialog');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tapFinder(tester, find.textContaining('Expenses ('));
    await shootPage(tester, shoot, 'expenses', pages: 2);
    await tapFinder(tester, find.text('Add expense'));
    await shoot('expense_dialog');
  });

  phoneTest('billing_dialogs', (tester, shoot) async {
    await tab(tester, 'Billing');
    await tapText(tester, 'Add session');
    await shoot('add_session_1');
    await scrollDown(tester, by: 500);
    await shoot('add_session_2');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tapText(tester, 'Bill for extras');
    await shoot('extra_bill_1');
    await scrollDown(tester, by: 500);
    await shoot('extra_bill_2');
  });

  phoneTest('add_session_client', (tester, shoot) async {
    await tapText(tester, hendricks.name);
    await tapFinder(
      tester,
      find.widgetWithText(FloatingActionButton, 'Add session'),
    );
    await shoot('add_session_client_1');
    await scrollDown(tester, by: 500);
    await shoot('add_session_client_2');
    await scrollDown(tester, by: 500);
    await shoot('add_session_client_3');
  });

  phoneTest('send_bill', (tester, shoot) async {
    await tab(tester, 'Billing');
    await tapText(tester, 'Send pre-pay link');
    await shoot('send_bill_1');
    await scrollDown(tester, by: 500);
    await shoot('send_bill_2');
  });

  phoneTest('session_past', (tester, shoot) async {
    await tapText(tester, hendricks.name);
    await tapText(tester, '11/25/26');
    await shootPage(tester, shoot, 'session_billed', pages: 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapText(tester, '12/02/26');
    await shootPage(tester, shoot, 'session_paid', pages: 3);
  });

  phoneTest('stripe', (tester, shoot) async {
    await tab(tester, 'Billing');
    await tapText(tester, '2 Stripe payments need a session');
    await shootPage(tester, shoot, 'stripe', pages: 2);
    await tapFinder(tester, find.textContaining('Christopher Abernathy'));
    await shoot('stripe_match');
  });

  phoneTest('club_more', (tester, shoot) async {
    await tab(tester, 'Club');
    await tapText(tester, 'Penelope Worthington-Castellanos');
    await shoot('member_dialog_1');
    await scrollDown(tester, by: 500);
    await shoot('member_dialog_2');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tapFinder(tester, find.textContaining('Webinars ('));
    await shootPage(tester, shoot, 'webinars', pages: 2);
    await tapFinder(tester, find.textContaining('Holiday decorations'));
    await shootPage(tester, shoot, 'webinar', pages: 3);
  });

  phoneTest('leads_more', (tester, shoot) async {
    await tab(tester, 'Leads');
    await tapText(tester, 'Make client');
    await shoot('lead_make_client_1');
    await scrollDown(tester, by: 500);
    await shoot('lead_make_client_2');
  });

  phoneTest('settings_pages', (tester, shoot) async {
    await tab(tester, 'Settings');
    await tapText(tester, 'Mileage Log');
    await shootPage(tester, shoot, 'mileage_log', pages: 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapText(tester, 'Signed policies');
    await shootPage(tester, shoot, 'policy_forms', pages: 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapText(tester, 'Import clients and history');
    await shootPage(tester, shoot, 'import', pages: 2);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapText(tester, 'Open hours');
    await shoot('open_hours');
  });

  phoneTest('calendar_more', (tester, shoot) async {
    await tab(tester, 'Calendar');
    await tapText(tester, 'Openings');
    await shootPage(tester, shoot, 'openings', pages: 2);
  });
}
