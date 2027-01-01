import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mileage_log/app.dart';
import 'package:mileage_log/features/clients/client_page.dart' show YesNoChoice;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:http/http.dart' as http;
import 'package:mileage_log/services/google_account.dart';
import 'package:mileage_log/services/google_calendar.dart';
import 'package:mileage_log/state/calendar_provider.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/people_match.dart';
import 'package:mileage_log/services/distance_service.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:mileage_log/services/places_service.dart';
import 'package:mileage_log/services/secret_store.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _home = Place(
  label: 'Home',
  address: '1 Home Rd, Springfield, IL 62701, USA',
  placeId: 'home',
  lat: 39.78,
  lng: -89.65,
);
const _clinicGoogle = Place(
  label: 'Springfield Family Clinic',
  address: '123 Main St, Springfield, IL 62701, USA',
  placeId: 'clinic',
  lat: 39.80,
  lng: -89.64,
);
const _elm = Place(
  label: '9 Elm St',
  address: '9 Elm St, Peoria, IL 61602, USA',
  placeId: 'elm',
  lat: 40.69,
  lng: -89.59,
);

final _savedPrefs = <String, Object>{
  'settings_v1': jsonEncode({'home': _home.toJson()}),
  'addresses_v1': jsonEncode([
    {
      'id': 'c',
      'name': 'Clinic',
      'address': _clinicGoogle.address,
      'placeId': 'clinic',
      'lat': 39.80,
      'lng': -89.64,
    },
    {
      'id': 'd',
      'name': 'Dentist',
      'address': '55 Oak Ave, Springfield, IL 62702, USA',
      'placeId': 'dentist',
    },
  ]),
};

Future<void> pumpApp(
  WidgetTester tester,
  Map<String, Object> prefs, {
  bool withGoogle = true,
  DistanceService? distance,
  bool openLogTrip = true,
  List<Override> overrides = const [],
}) async {
  // A tall window, so the Mileage Log's trip list (below the job card)
  // is on screen. Tests that set their own size keep it.
  if (tester.view.devicePixelRatio != 1) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  SharedPreferences.setMockInitialValues(prefs);
  final store = LocalStore(await SharedPreferences.getInstance());
  final PlacesService? places = withGoogle
      ? FakePlacesService([_home, _clinicGoogle, _elm])
      : null;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        secretStoreProvider.overrideWithValue(
          MemorySecretStore(withGoogle ? 'test-key-0123456789abcd' : null),
        ),
        placesServiceProvider.overrideWithValue(places),
        distanceServiceProvider.overrideWithValue(
          distance ??
              (withGoogle
                  ? FakeDistanceService(miles: 8.4)
                  : const DemoDistanceService()),
        ),
        clockProvider.overrideWithValue(() => DateTime(2026, 11, 14, 10)),
        ...overrides,
      ],
      child: const MileageApp(),
    ),
  );
  await tester.pumpAndSettle();
  // The app opens on Clients; most tests start from the Mileage Log.
  if (openLogTrip) await openMileageLog(tester);
}

/// Settings → Mileage Log.
Future<void> openMileageLog(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('openSettings')).hitTestable().first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mileage Log'));
  await tester.pumpAndSettle();
}

/// Back to the tabs (if on a pushed page), then Clients.
Future<void> openClientsTab(WidgetTester tester) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await goBack(tester);
  }
  await tester.tap(find.text('Clients'));
  await tester.pumpAndSettle();
}

/// Picks [label] (e.g. "Active (1)") in the clients' Status dropdown.
Future<void> chooseStatus(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButtonFormField<int>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Picks [label] from the status menu under a client's name.
Future<void> setClientStatus(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('Change status'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// Back from a pushed page (Mileage Log, a client) to the tabs.
Future<void> goBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

/// Types into the address box and waits out the search debounce.
Future<void> search(WidgetTester tester, String text) =>
    searchIn(tester, find.byType(TextField).first, text);

/// Types into [field] and waits out the search debounce.

/// In the new-client form: adds an address found by searching [query] and
/// picking [pick], named [label].
Future<void> addNewClientAddress(
  WidgetTester tester,
  String query,
  String pick, {
  String label = '',
}) async {
  await tester.ensureVisible(find.text('Add an address'));
  await tester.tap(find.text('Add an address'));
  await tester.pumpAndSettle();
  if (label.isNotEmpty) {
    await tester.enterText(
      find.widgetWithText(TextField, 'What is this place? (optional)'),
      label,
    );
  }
  await searchIn(tester, find.widgetWithText(TextField, 'Address').last, query);
  await tester.tap(find.text(pick).last);
  await tester.pumpAndSettle();
  final add = find.widgetWithText(FilledButton, 'Add').last;
  await tester.ensureVisible(add);
  await tester.tap(add);
  await tester.pumpAndSettle();
}

/// In the new-client form: opens a new contact, fills in what's given and
/// ticks [tick] (checkbox titles), answers Yes to [yes] (keys of yes or
/// no questions, e.g. "taxReceipt"), then adds it unless [add] is false.
Future<void> addNewClientContact(
  WidgetTester tester, {
  String? name,
  String? phone,
  String? email,
  List<String> tick = const [],
  List<String> yes = const [],
  bool add = true,
}) async {
  await tester.ensureVisible(find.text('Add a contact'));
  await tester.tap(find.text('Add a contact'));
  await tester.pumpAndSettle();
  if (name != null) {
    await tester.enterText(
      find.widgetWithText(TextField, 'Contact name'),
      name,
    );
  }
  if (phone != null) {
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone (optional)').last,
      phone,
    );
  }
  if (email != null) {
    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)').last,
      email,
    );
  }
  for (final t in tick) {
    final box = find.widgetWithText(CheckboxListTile, t).last;
    await tester.ensureVisible(box);
    await tester.tap(box);
    await tester.pumpAndSettle();
  }
  for (final k in yes) {
    final option = find.byKey(Key('$k-yes')).last;
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
  }
  if (add) await tapNewClientButton(tester, 'Add');
}

/// Scrolls [finder] to the middle of the screen (clear of the Add session
/// button), then taps it.
Future<void> tapCentered(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

/// Taps the last [label] button in the new-client form.
Future<void> tapNewClientButton(WidgetTester tester, String label) async {
  final b = find.widgetWithText(FilledButton, label).last;
  await tester.ensureVisible(b);
  await tester.tap(b);
  await tester.pumpAndSettle();
}

Future<void> searchIn(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('asks for a home address before the first trip', (tester) async {
    await pumpApp(tester, {});
    expect(find.text('Set your home/office address'), findsOneWidget);
  });

  testWidgets('picking saved addresses logs trips from home, then onward', (
    tester,
  ) async {
    await pumpApp(tester, _savedPrefs);
    expect(find.text('From: Home'), findsOneWidget);

    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    expect(find.text('Home → Clinic'), findsOneWidget);
    expect(find.text('From: Clinic'), findsOneWidget);
    // Box is cleared and the dropdown closed.
    expect(find.text('55 Oak Ave, Springfield, IL 62702, USA'), findsNothing);

    await search(tester, 'dent');
    await tester.tap(find.text('Dentist'));
    await tester.pumpAndSettle();
    expect(find.text('Clinic → Dentist'), findsOneWidget);
    expect(find.text('From: Dentist'), findsOneWidget);
  });

  testWidgets('a Google result that is already saved shows as the saved one', (
    tester,
  ) async {
    await pumpApp(tester, _savedPrefs);

    await search(tester, 'family');
    expect(find.text('Clinic'), findsOneWidget);
    expect(find.text('Springfield Family Clinic'), findsNothing);
  });

  testWidgets('a new Google address can be logged once', (tester) async {
    await pumpApp(tester, _savedPrefs);

    await search(tester, 'elm');
    expect(find.text('Powered by Google'), findsOneWidget);
    await tester.tap(find.text('9 Elm St'));
    await tester.pumpAndSettle();
    expect(find.text('Not one of your clients'), findsOneWidget);

    await tester.tap(find.text('Log once'));
    await tester.pumpAndSettle();
    expect(find.text('Home → 9 Elm St'), findsOneWidget);
  });

  testWidgets('a new Google address can be saved and logged', (tester) async {
    await pumpApp(tester, _savedPrefs);

    await search(tester, 'elm');
    await tester.tap(find.text('9 Elm St'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add client & log'));
    await tester.pumpAndSettle();

    // Client dialog is prefilled with Google's name and verified address.
    expect(find.text('New client'), findsOneWidget);
    expect(find.text(_elm.address), findsWidgets);
    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Peoria Office',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save & log'));
    await tester.pumpAndSettle();

    expect(find.text('Home → Peoria Office'), findsOneWidget);

    await openClientsTab(tester);
    expect(find.text('Peoria Office'), findsOneWidget);
  });

  testWidgets('typed text that was not picked is refused', (tester) async {
    await pumpApp(tester, _savedPrefs);

    await search(tester, '742 Evergreen Terrace');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Choose an address from the list.'), findsOneWidget);
    expect(find.textContaining('→'), findsNothing);
  });

  testWidgets('refuses a trip to the place you are already at', (tester) async {
    await pumpApp(tester, _savedPrefs);

    await search(tester, 'home rd');
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log once'));
    await tester.pumpAndSettle();

    expect(find.textContaining('already at'), findsOneWidget);
    expect(find.textContaining('→'), findsNothing);
  });

  testWidgets('without an API key only clients are offered', (tester) async {
    await pumpApp(tester, _savedPrefs, withGoogle: false);

    expect(find.textContaining('Clients only'), findsOneWidget);
    await search(tester, 'elm');
    expect(find.text('9 Elm St'), findsNothing);

    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('Home → Clinic'), findsOneWidget);
  });

  testWidgets('new client address must be picked from Google', (tester) async {
    await pumpApp(tester, _savedPrefs);
    await openClientsTab(tester);
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();

    FilledButton saveButton() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));
    expect(saveButton().onPressed, isNull);

    await addNewClientAddress(tester, 'elm', '9 Elm St');

    expect(saveButton().onPressed, isNotNull);
    // Name was filled from Google.
    expect(find.widgetWithText(TextField, '9 Elm St'), findsOneWidget);
    await tapNewClientButton(tester, 'Save');
    await tester.pumpAndSettle();

    expect(find.text('9 Elm St'), findsOneWidget);
    expect(find.text(_elm.address), findsOneWidget);
  });

  testWidgets('a new client\'s addresses and contacts are all alike, each '
      'with its own label and details', (tester) async {
    await pumpApp(tester, _savedPrefs);
    await openClientsTab(tester);
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();
    expect(find.text('Main contact (optional)'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'The Smiths',
    );
    await addNewClientAddress(tester, 'elm', '9 Elm St', label: 'Home');
    await addNewClientAddress(
      tester,
      'clin',
      'Springfield Family Clinic',
      label: 'Storage unit',
    );
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Storage unit'), findsOneWidget);

    // A spouse who doesn't pay but needs tax receipts (the first contact
    // starts out signing and paying; untick paying), and a daughter who
    // pays.
    await addNewClientContact(
      tester,
      name: 'Sam Smith',
      tick: ['Pays'],
      yes: ['taxReceipt'],
    );
    await addNewClientContact(tester, name: 'Dana Smith', tick: ['Pays']);
    expect(find.text('Sam Smith'), findsOneWidget);
    expect(find.text('Tax receipts: Yes · Photos: Not marked'), findsOneWidget);

    await tapNewClientButton(tester, 'Save');

    final prefs = await SharedPreferences.getInstance();
    final saved = [
      for (final j in jsonDecode(prefs.getString('addresses_v1')!) as List)
        SavedAddress.fromJson(j as Map<String, dynamic>),
    ].firstWhere((c) => c.name == 'The Smiths');
    expect(
      [for (final l in saved.allAddresses) l.label],
      ['Home', 'Storage unit'],
    );
    expect(saved.allAddresses.last.address, _clinicGoogle.address);
    final people = saved.everyone;
    expect([for (final p in people) p.name], ['Sam Smith', 'Dana Smith']);
    expect(people.first.pays, isFalse);
    expect(people.first.taxReceipt, isTrue, reason: 'not only for who pays');
    expect(people.first.signsPolicies, isTrue);
    expect(people.first.label, isEmpty);
    expect(saved.defaultPayer.name, 'Dana Smith');
  });

  testWidgets('call, text, email and directions always ask which contact '
      'or address', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, {
      'settings_v1': jsonEncode({'home': _home.toJson()}),
      'addresses_v1': jsonEncode([
        {
          'id': 'c',
          'name': 'The Smiths',
          'address': _clinicGoogle.address,
          'placeId': 'clinic',
          'addressLabel': 'Home',
          'phone': '555-0100',
          'contactName': 'Sam Smith',
          'locations': [
            {'id': 'l', 'label': 'Storage unit', 'address': _elm.address},
          ],
          'contacts': [
            {
              'id': 'p',
              'name': 'Dana Smith',
              'label': 'Daughter',
              'phone': '555-0199',
              'email': 'dana@example.com',
            },
          ],
        },
      ]),
    }, openLogTrip: false);
    await tester.tap(find.text('The Smiths'));
    await tester.pumpAndSettle();
    FilledButton action(String label) => tester.widget<FilledButton>(
      find.ancestor(of: find.text(label), matching: find.byType(FilledButton)),
    );

    // Two people have phones: Call asks who.
    await tester.tap(find.text('Call'));
    await tester.pumpAndSettle();
    expect(find.text('Call who?'), findsOneWidget);
    expect(find.text('Sam Smith'), findsWidgets);
    expect(find.text('Dana Smith · Daughter'), findsOneWidget);
    await tester.tapAt(const Offset(10, 80));
    await tester.pumpAndSettle();
    expect(find.text('Call who?'), findsNothing);

    // Only Dana has an email: Email still asks, showing just her.
    expect(action('Email').onPressed, isNotNull);
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    expect(find.text('Email who?'), findsOneWidget);
    expect(find.text('dana@example.com'), findsOneWidget);
    await tester.tapAt(const Offset(10, 80));
    await tester.pumpAndSettle();

    // Two addresses: Directions asks which.
    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();
    expect(find.text('Directions to which address?'), findsOneWidget);
    expect(find.text('Storage unit'), findsWidgets);
  });

  testWidgets('a team set up in Settings: the phone asks whose it is, and '
      'a session for two is priced for two', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.byKey(const Key('openSettings')).hitTestable().first);
    await tester.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;

    Future<void> addMember(String name, {bool usual = false}) async {
      await tester.scrollUntilVisible(
        find.text('Add team member'),
        200,
        scrollable: scroll,
      );
      await tester.tap(find.text('Add team member'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('teamName')), name);
      if (usual) await tester.tap(find.byKey(const Key('teamDefault')));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
    }

    await addMember('Alex', usual: true);
    // The first one in: whose phone is this?
    expect(find.text('Whose phone is this?'), findsOneWidget);
    await tester.tap(find.text('Alex').last);
    await tester.pumpAndSettle();
    await addMember('Sam');
    expect(find.text('Whose phone is this?'), findsNothing, reason: 'once');
    await tester.scrollUntilVisible(
      find.byKey(const Key('thisDevice')),
      200,
      scrollable: scroll,
    );
    expect(find.text('This device is Alex\'s'), findsOneWidget);

    // Book Clinic for both.
    await openClientsTab(tester);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    CheckboxListTile pick(String who) => tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, who),
    );
    expect(pick('Alex').value, isTrue, reason: 'goes by default');
    expect(pick('Alex').onChanged, isNull, reason: 'someone has to go');
    expect(pick('Sam').value, isFalse);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Sam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('× 2 people'), findsOneWidget);
    expect(
      find.textContaining('only Alex\'s phone records the drive'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
    await tester.pumpAndSettle();
    expect(find.text('Alex & Sam'), findsWidgets);
  });

  testWidgets('a travel fee can be typed in when adding a session, and '
      'changed on it until it\'s billed', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.byKey(const Key('openSettings')).hitTestable().first);
    await tester.pumpAndSettle();
    await openClientsTab(tester);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    String total() =>
        tester.widget<Text>(find.textContaining(RegExp(r'^Total '))).data!;
    final before = total();
    await tester.enterText(find.byKey(const Key('addSessionTravel')), 'abc');
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount, like 25'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Add session'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('addSessionTravel')), '40');
    await tester.pumpAndSettle();
    double dollars(String t) =>
        double.parse(t.replaceAll(RegExp(r'[^0-9.]'), ''));
    expect(dollars(total()) - dollars(before), 40);
    // Bins bought for it: on the bill too.
    await tester.tap(find.byKey(const Key('addExtra')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('extraWhat')), 'Bins');
    await tester.enterText(find.byKey(const Key('extraAmount')), '30');
    await tester.tap(find.widgetWithText(FilledButton, 'Add').last);
    await tester.pumpAndSettle();
    expect(find.text('Bins'), findsOneWidget);
    final after = total();
    expect(dollars(after) - dollars(before), 70);
    await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
    await tester.pumpAndSettle();

    // On the session: the fee typed in, and it can be changed.
    await tester.scrollUntilVisible(
      find.text('Send pre-pay link'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Need to bill').first);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(r'$40.00  (edited)', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Edit travel fee'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Travel fee'), '15');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(r'$15.00  (edited)', findRichText: true),
      findsOneWidget,
    );

    // The expense is on the session; removing it asks first.
    expect(find.text('Bins'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove Bins'));
    await tester.pumpAndSettle();
    expect(find.text('Remove "Bins"?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Bins'), findsNothing);
  });

  testWidgets('a yes or no can be unmarked, and warns when it isn\'t what '
      'the policy doc says', (tester) async {
    bool? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => YesNoChoice(
              key: const Key('photos'),
              title: 'OK to take and post photos',
              value: value,
              policySays: true,
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      ),
    );
    expect(value, isNull, reason: 'nothing marked to start');
    expect(find.text('Clear'), findsNothing);
    expect(
      find.text('Not marked, but the signed policy doc says Yes.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('photos-yes')));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(find.textContaining('policy doc'), findsNothing);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(
      find.text('This goes against the signed policy doc, which says Yes.'),
      findsOneWidget,
    );
    // Tapping the picked one again unmarks it; so does Clear.
    await tester.tap(find.byType(Radio<bool>).last);
    await tester.pumpAndSettle();
    expect(value, isNull);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(value, isNull);
  });

  testWidgets('swiping a trip away asks first', (tester) async {
    await pumpApp(tester, _savedPrefs);
    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    final trip = find.text('Home → Clinic');
    expect(trip, findsOneWidget);

    await tester.drag(trip, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete the trip to Clinic?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Home → Clinic'), findsOneWidget);

    await tester.drag(find.text('Home → Clinic'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Home → Clinic'), findsNothing);
  });

  testWidgets('with a key, trips log Google miles with no estimate tag', (
    tester,
  ) async {
    await pumpApp(tester, _savedPrefs);
    expect(find.text('Estimated miles'), findsNothing);

    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('8.4 mi'), findsWidgets);
    expect(find.textContaining('est.'), findsNothing);
  });

  testWidgets('without a key, trips are tagged as estimates', (tester) async {
    await pumpApp(tester, _savedPrefs, withGoogle: false);
    expect(find.text('Estimated miles'), findsOneWidget);

    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('est.'), findsOneWidget);
  });

  testWidgets('if Google cannot measure the drive, no trip is logged', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _savedPrefs,
      distance: FakeDistanceService(fail: true),
    );

    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Trip not logged'), findsOneWidget);
    expect(find.textContaining('→'), findsNothing);
    expect(find.text('From: Home'), findsOneWidget);
  });

  testWidgets('older unverified addresses are flagged', (tester) async {
    await pumpApp(tester, {
      'settings_v1': jsonEncode({'home': _home.toJson()}),
      'addresses_v1': jsonEncode([
        {'id': 'x', 'name': 'Old', 'address': '5 Typed St'},
      ]),
    });
    await openClientsTab(tester);
    expect(find.textContaining('not verified'), findsOneWidget);
  });

  testWidgets('a client keeps a phone number and email', (tester) async {
    await pumpApp(tester, _savedPrefs);
    await openClientsTab(tester);
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Jane Smith',
    );
    await addNewClientAddress(tester, 'elm', '9 Elm St');
    // The first contact starts with the client's name.
    await addNewClientContact(
      tester,
      phone: '(309) 555-0142',
      email: 'jane.example.com',
    );
    expect(find.text('Check the email address'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)').last,
      'jane@example.com',
    );
    await tapNewClientButton(tester, 'Add');
    await tapNewClientButton(tester, 'Save');

    expect(find.text('Jane Smith'), findsOneWidget);
    expect(find.textContaining('(309) 555-0142 · jane@example.com'), findsOne);
    expect(find.byTooltip('Call Jane Smith'), findsOneWidget);
    expect(find.byTooltip('Email Jane Smith'), findsOneWidget);
    // Clients without contact details show no call or email buttons.
    expect(find.byTooltip('Call Clinic'), findsNothing);

    // The client's page shows the details.
    await tester.tap(find.text('Jane Smith'));
    await tester.pumpAndSettle();
    expect(find.text('(309) 555-0142\njane@example.com'), findsOneWidget);
    // No contact is marked as the main one.
    expect(find.text('Primary'), findsNothing);
  });

  testWidgets('a business client has a main contact with their own name', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs);
    await openClientsTab(tester);
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Acme Bakery',
    );
    await addNewClientAddress(tester, 'elm', '9 Elm St');
    await addNewClientContact(
      tester,
      name: 'Pat Owner',
      email: 'pat@example.com',
    );
    await tapNewClientButton(tester, 'Save');

    // The list shows the business, then who you deal with.
    expect(find.text('Acme Bakery'), findsOneWidget);
    expect(find.textContaining('Pat Owner · pat@example.com'), findsOneWidget);

    // On their page, Pat is the main contact.
    await tester.tap(find.text('Acme Bakery'));
    await tester.pumpAndSettle();
    expect(find.text('Pat Owner'), findsOneWidget);

    // Renaming the business leaves Pat's name alone.
    await tester.tap(find.byTooltip('Edit name'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Acme Bakery & Cafe',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Acme Bakery & Cafe'), findsOneWidget);
    expect(find.text('Pat Owner'), findsOneWidget);

    // And renaming Pat leaves the business alone.
    await tester.tap(find.text('Pat Owner'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Contact name'),
      'Patricia Owner',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Patricia Owner'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Acme Bakery & Cafe'), findsOneWidget);
  });

  test('a person\'s name follows them until either is changed', () {
    // Saved before contacts had their own names: the client is the person.
    const jane = SavedAddress(id: 'j', name: 'Jane Smith', address: '1 A St');
    expect(jane.primaryContact.name, 'Jane Smith');
    final renamed = SavedAddress.fromJson(
      jane.copyWith(contactName: 'Jane Smith', name: 'Smith Family').toJson(),
    );
    expect(renamed.name, 'Smith Family');
    expect(renamed.primaryContact.name, 'Jane Smith');
    expect(
      matchPerson(email: '', name: 'Jane Smith', clients: [renamed])?.client,
      renamed,
      reason: 'found by the main contact\'s name',
    );
    expect(
      matchPerson(email: '', name: 'Smith Family', clients: [renamed])?.client,
      renamed,
      reason: 'and by the client\'s',
    );
  });

  testWidgets('the app opens on Clients', (tester) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    expect(find.widgetWithText(AppBar, 'Clients'), findsOneWidget);
    expect(find.text('Add client'), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
  });

  testWidgets('the bottom bar has four tabs; Upcoming and Leads are in the '
      'header, Settings behind the gear', (tester) async {
    // A narrow phone.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    final bar = find.byType(NavigationBar);
    final labels = tester
        .widget<NavigationBar>(bar)
        .destinations
        .map((d) => (d as NavigationDestination).label)
        .toList();
    expect(labels, ['Clients', 'Calendar', 'Billing', 'Club']);
    expect(find.byKey(const Key('headerLogo')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow');

    // The day overview opens from beside Upcoming.
    await tester.tap(find.byKey(const Key('headerDay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dayOverview')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dayOverview')), findsNothing);

    await tester.tap(find.byKey(const Key('headerUpcoming')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Upcoming'), findsOneWidget);
    // Nothing on the bottom bar looks picked.
    expect(
      find.descendant(of: bar, matching: find.byIcon(Icons.people)),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('headerLeads')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Leads'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openSettings')).hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Settings'), findsOneWidget);
    expect(
      find.byKey(const Key('openSettings')).hitTestable(),
      findsNothing,
      reason: 'no gear on Settings itself',
    );

    await tester.tap(find.descendant(of: bar, matching: find.text('Billing')));
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 2);

    // The logo goes back to Clients.
    await tester.tap(find.byKey(const Key('headerLogo')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Clients'), findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.byIcon(Icons.people)),
      findsOneWidget,
    );
  });

  testWidgets('a client page edits details in place and lists trips', (
    tester,
  ) async {
    // A phone-sized screen, tall enough to show the whole page.
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs);
    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    await openClientsTab(tester);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    // A page, not a popup: name in the app bar, trips listed.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(AppBar, 'Clinic'), findsOneWidget);
    expect(
      find.textContaining('In progress'),
      findsWidgets,
      reason: 'job started',
    );
    expect(find.textContaining('8.4 mi'), findsWidgets);
    // No phone yet: Call and Text are greyed out.
    FilledButton action(String label) => tester.widget<FilledButton>(
      find.ancestor(of: find.text(label), matching: find.byType(FilledButton)),
    );
    expect(action('Call').onPressed, isNull);
    expect(action('Directions').onPressed, isNotNull);

    // The contact editor's Save, centered clear of the Add session button.
    Future<void> tapSave() async {
      await Scrollable.ensureVisible(
        tester.element(find.widgetWithText(FilledButton, 'Save')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    }

    // The client is the first contact, with no label. Add a phone.
    expect(find.text('Primary'), findsNothing);
    await tester.tap(find.text('Tap to add a phone number or email'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone (optional)'),
      '555-0100',
    );
    await tapSave();
    await tester.pumpAndSettle();
    expect(find.text('555-0100'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Call'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(action('Call').onPressed, isNotNull);

    // A bad email is refused, and the label can be changed.
    await tester.tap(find.text('555-0100'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove this contact'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)'),
      'nope',
    );
    await tapSave();
    await tester.pumpAndSettle();
    expect(find.text('Check the email address'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)'),
      '',
    );
    await tester.tap(find.widgetWithText(ActionChip, 'Pays'));
    await tapSave();
    await tester.pumpAndSettle();
    expect(find.text('Pays'), findsOneWidget);

    // Renaming updates the page and the list, but not to a name another
    // client has.
    await tester.scrollUntilVisible(
      find.byTooltip('Edit name'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Edit name'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'dentist ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      find.text('There\'s already a client named Dentist'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Main Clinic',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Main Clinic'), findsOneWidget);

    // Deleting goes back to the list.
    await tester.tap(find.byTooltip('Delete client'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Clients'), findsOneWidget);
    expect(find.text('Main Clinic'), findsNothing);
    expect(find.text('Dentist'), findsOneWidget);
  });

  testWidgets('a client can have more addresses, each its own trip stop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);

    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add an address'));
    await tester.pumpAndSettle();

    FilledButton addButton() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Add'));
    expect(addButton().onPressed, isNull);
    await tester.tap(find.widgetWithText(ActionChip, 'Storage unit'));
    await searchIn(tester, find.widgetWithText(TextField, 'Address'), 'elm');
    await tester.tap(find.text('9 Elm St'));
    await tester.pumpAndSettle();
    expect(addButton().onPressed, isNotNull);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect(find.text('Storage unit'), findsOneWidget);
    expect(find.text(_elm.address), findsOneWidget);
    expect(find.byTooltip('Directions to Storage unit'), findsOneWidget);

    // Back on the list, the client shows the extra address.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('+ 1 more address'), findsOneWidget);

    // Log Trip offers it as its own stop.
    await openMileageLog(tester);
    await search(tester, 'clin');
    await tester.tap(find.text('Clinic (Storage unit)'));
    await tester.pumpAndSettle();
    expect(find.text('Home → Clinic (Storage unit)'), findsOneWidget);

    // The client's page counts it, and says where it went.
    await openClientsTab(tester);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    // Its sessions table names the address it was at; tapping it shows
    // the full address, with directions.
    final where = find.descendant(
      of: find.byTooltip('Full address and directions'),
      matching: find.text('Storage unit'),
    );
    expect(where, findsOneWidget);
    // Out of the way of the "Logged" message.
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    await tester.ensureVisible(where);
    await tester.pumpAndSettle();
    await tester.tap(where);
    await tester.pumpAndSettle();
    expect(find.text('Clinic · Storage unit'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Navigate'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Removing the address keeps the trip.
    await tester.tap(find.byTooltip('Open Storage unit'));
    await tester.pumpAndSettle();
    expect(find.text('Large property'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Remove this address'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove this address'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Storage unit'), findsNothing);
    expect(find.text('Add an address'), findsOneWidget);
  });

  testWidgets('clients have an hourly rate (default \$75)', (tester) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('\$75 per hour'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit hourly rate'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Hourly rate'), '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Hourly rate'),
      '82.50',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('\$82.50 per hour'), findsOneWidget);
  });

  testWidgets('a client goes new → consultation → policy doc → active, and '
      'can be archived', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    // Clients from before the statuses: waiting on the policy doc.
    await chooseStatus(tester, 'Pending policy doc (2)');
    await chooseStatus(tester, 'All clients (2)');

    // A new client starts as New.
    await tester.tap(find.text('Add client'));
    await tester.pumpAndSettle();
    await addNewClientAddress(tester, 'elm', '9 Elm St');
    await tester.enterText(
      find.widgetWithText(TextField, 'Client name'),
      'Jane',
    );
    await tapNewClientButton(tester, 'Save');
    await chooseStatus(tester, 'New (1)');
    await chooseStatus(tester, 'All clients (3)');

    await tester.tap(find.text('Jane'));
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget, reason: 'the status badge');

    // The badge under the name is the status menu.
    await setClientStatus(tester, 'Pending consultation');
    expect(find.text('Pending consultation'), findsOneWidget);

    // Consultation done: no date to pick; it's recorded as today.
    await setClientStatus(tester, 'Pending policy doc');
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(find.text('Pending policy doc'), findsOneWidget);
    expect(find.textContaining('Consultation 11/14/26'), findsOneWidget);
    expect(find.text('Not signed yet'), findsOneWidget);

    // Signing the policy doc (its own section) makes them active, and the
    // section moves to the bottom of the page.
    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(
      top(find.text('Not signed yet')) < top(find.text('Contacts')),
      isTrue,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Mark signed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Signed 11/14/26'), findsOneWidget);
    expect(
      top(find.text('Signed 11/14/26')) > top(find.text('Sessions')),
      isTrue,
    );

    await goBack(tester);
    await chooseStatus(tester, 'Active (1)');
    expect(find.text('Jane'), findsOneWidget);
    expect(find.text('Clinic'), findsNothing);

    // Archive: off the main list, and not offered as a trip stop.
    await tester.tap(find.text('Jane'));
    await tester.pumpAndSettle();
    await setClientStatus(tester, 'Archived');
    expect(find.text('Archived'), findsOneWidget);
    await goBack(tester);
    await chooseStatus(tester, 'All clients (2)');
    expect(find.text('Jane'), findsNothing);
    await chooseStatus(tester, 'Archived (1)');
    expect(find.text('Jane'), findsOneWidget);

    await openMileageLog(tester);
    await search(tester, 'jane');
    expect(find.text('Jane'), findsNothing);

    // Archived → Active: no date picker; the signed date is kept.
    await openClientsTab(tester);
    await tester.tap(find.text('Jane'));
    await tester.pumpAndSettle();
    await setClientStatus(tester, 'Active');
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Signed 11/14/26'), findsOneWidget);

    // Marking the policy doc not signed puts them back to waiting on it.
    await tester.tap(find.byTooltip('Policy doc options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as not signed'));
    await tester.pumpAndSettle();
    expect(find.text('Pending policy doc'), findsOneWidget);
    expect(find.text('Not signed yet'), findsOneWidget);
  });

  testWidgets('a client page has notes, keeps the bottom bar, and switches '
      'to other clients', (tester) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Saved as you type'),
      'Gate code 1234',
    );
    await tester.pump(const Duration(seconds: 1));

    // Other clients are in the slim sidebar, even on a phone: it slides
    // out with its button (or on hover) and closes after picking.
    expect(find.text('Dentist'), findsNothing, reason: 'initials only');
    await tester.tap(find.byTooltip('Show clients'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dentist').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Dentist'), findsOneWidget);
    expect(find.text('Gate code 1234'), findsNothing);
    expect(find.byTooltip('Show clients'), findsOneWidget, reason: 'closed');

    // Back to Clinic: the note was saved.
    await tester.tap(find.byTooltip('Show clients'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clinic').last);
    await tester.pumpAndSettle();
    expect(find.text('Gate code 1234'), findsOneWidget);

    // Back goes to the list, not the previous client.
    await goBack(tester);
    expect(find.widgetWithText(AppBar, 'Clients'), findsOneWidget);
  });

  testWidgets('the client sidebar slides out on hover', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.text('Dentist'), findsNothing);

    // Hovering the strip of initials shows the names.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byTooltip('Show clients')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dentist'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Dentist'), findsOneWidget);

    // Moving away slides it back.
    await mouse.moveTo(const Offset(900, 700));
    await tester.pumpAndSettle();
    expect(find.text('Clinic'), findsNothing);
  });

  testWidgets('Mileage Log lives in Settings, with jobs and donation centers', (
    tester,
  ) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    expect(find.text('Log Trip'), findsNothing, reason: 'no longer a tab');
    await openMileageLog(tester);
    expect(find.widgetWithText(AppBar, 'Mileage Log'), findsOneWidget);
    expect(find.text('Not in a session'), findsOneWidget);

    // Add a donation center.
    await tester.ensureVisible(find.text('Donation centers'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    await tester.pumpAndSettle();
    await searchIn(tester, find.widgetWithText(TextField, 'Address'), 'elm');
    await tester.tap(find.text('9 Elm St'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Goodwill');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Goodwill'), findsOneWidget);

    // A trip to a client starts a job.
    await tester.ensureVisible(find.text('Not in a session'));
    await tester.pumpAndSettle();
    await search(tester, 'clin');
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('In a session since'), findsOneWidget);

    // The donation center is offered when searching, and keeps the job
    // going.
    await search(tester, 'good');
    await tester.tap(find.text('Goodwill').first);
    await tester.pumpAndSettle();
    expect(find.text('Clinic → Goodwill'), findsOneWidget);
    expect(find.textContaining('In a session since'), findsOneWidget);

    // Back home ends it.
    await tester.tap(find.text('Return to Home'));
    await tester.pumpAndSettle();
    expect(find.text('Not in a session'), findsOneWidget);
    expect(find.textContaining('Today:'), findsOneWidget);
  });

  testWidgets('a session is booked with an end time and billed at the '
      'client\'s rate', (tester) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    tester.view.physicalSize = const Size(420, 3200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No sessions yet'), findsOneWidget);

    // Book one for tomorrow (the default, a Sunday), 9:00 AM to noon.
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Add session'));
    await tester.pumpAndSettle();
    expect(find.text('Add session · Clinic'), findsOneWidget);
    expect(find.text('3 h 00 m at \$75/hour = \$225.00'), findsOneWidget);
    // Sunday: the weekend surcharge, on unless taken off.
    expect(find.text('Night & weekend surcharge: \$30.00'), findsOneWidget);
    expect(find.text('Total \$255.00'), findsOneWidget);
    await tester.tap(find.text('Night & weekend surcharge: \$30.00'));
    await tester.pumpAndSettle();
    expect(find.text('Total \$225.00'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes (optional)'),
      'Garage clean-out',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
    await tester.pumpAndSettle();
    expect(
      // A section heading, not the bottom bar's Upcoming tab.
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Upcoming'),
      ),
      findsOneWidget,
    );
    expect(find.text('1 · \$225.00'), findsOneWidget);
    expect(find.text('11/15/26'), findsOneWidget);
    expect(find.text('Scheduled'), findsOneWidget);
    expect(find.text('Need to bill'), findsOneWidget, reason: 'its billing');
    expect(find.text('\$75/hr'), findsOneWidget);

    // Tapping it opens its details. Clients pre-pay: mark it paid by Venmo.
    await tester.ensureVisible(find.text('11/15/26'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('11/15/26'));
    await tester.pumpAndSettle();
    expect(find.text('Garage clean-out'), findsOneWidget);
    expect(find.text('Needs policy doc and pre-pay'), findsOneWidget);
    expect(find.text('Send pre-pay link'), findsOneWidget);
    await tester.tap(find.byTooltip('Change billing status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paid').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    expect(find.text('Pick how it was paid.'), findsOneWidget);
    await tester.tap(find.text('Venmo'));
    await tester.pumpAndSettle();
    // Venmo's fee, paid by the business, filled in from the rate.
    expect(find.byKey(const Key('venmoFee')), findsOneWidget);
    expect(find.textContaining('You keep'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    // Still upcoming, now paid.
    expect(find.text('Needs policy doc'), findsOneWidget);
    expect(find.text('Venmo fee'), findsOneWidget);
    expect(find.text('Send pre-pay link'), findsNothing);

    // Cancel it.
    await tester.ensureVisible(find.text('Cancel session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel session'));
    await tester.pumpAndSettle();
    expect(
      // A section heading, not the bottom bar's Upcoming tab.
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Upcoming'),
      ),
      findsNothing,
    );
    expect(find.textContaining('No sessions yet'), findsOneWidget);
  });

  testWidgets('addresses and contacts open and close with their arrow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    // The client's own contact.
    expect(find.byIcon(Icons.expand_less), findsNothing);
    await tapCentered(tester, find.byTooltip('Open Clinic'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Contact name'), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    await tapCentered(tester, find.byTooltip('Close Clinic'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Contact name'), findsNothing);

    // The address.
    await tapCentered(tester, find.byTooltip('Open Address'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    await tapCentered(tester, find.byTooltip('Close Address'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsNothing);
  });

  testWidgets('a booked consultation shows its day and time on the client', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test clock is Sat Nov 14 2026: booked for Monday at 10:30.
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          if ((c as Map<String, dynamic>)['id'] == 'c')
            {
              ...c,
              'status': 'consultationScheduled',
              'consultationAt': '2026-11-16T10:30:00.000',
            }
          else
            c,
      ]),
    };
    await pumpApp(tester, prefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('consultationCard')), findsOneWidget);
    expect(
      find.text('Consultation Monday, November 16, 2026 · 10:30 AM'),
      findsOneWidget,
    );

    // Once it's done and the status moves on, it goes away.
    await tester.tap(find.byTooltip('Change status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending policy doc').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('consultationCard')), findsNothing);
  });

  testWidgets('a client can have more contacts, found by search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add a contact'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Contact name'),
      'Pat Spouse',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)'),
      'not-an-email',
    );
    await tapCentered(tester, find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('Check the email address'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Email (optional)'),
      'pat@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone (optional)'),
      '(309) 555-0199',
    );
    await tapCentered(tester, find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('Pat Spouse'), findsOneWidget);
    expect(find.byTooltip('Call Pat Spouse'), findsOneWidget);

    await goBack(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search clients'),
      '5550199',
    );
    await tester.pumpAndSettle();
    expect(find.text('Clinic'), findsOneWidget);
    expect(find.text('Dentist'), findsNothing);
  });

  testWidgets('Calendar shows Google events with booked sessions, and '
      'books a session in a free spot', (tester) async {
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          if ((c as Map<String, dynamic>)['id'] == 'c')
            {
              ...c,
              'scheduled': [
                {
                  'id': 's1',
                  'start': '2026-11-12T13:00:00',
                  'end': '2026-11-12T15:00:00',
                },
              ],
            }
          else
            c,
      ]),
    };
    await pumpApp(
      tester,
      prefs,
      openLogTrip: false,
      overrides: [
        googleAccountServiceProvider.overrideWithValue(_CalendarAccount()),
        calendarSourceFactoryProvider.overrideWithValue((_) => _FakeCalendar()),
      ],
    );
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();

    // The week of Sun 11/8, with a personal event and Clinic's session.
    expect(find.text('Nov 8 – 14, 2026'), findsOneWidget);
    expect(find.textContaining('Pilates'), findsOneWidget);
    expect(find.text('Clinic\n1:00 PM – 3:00 PM'), findsOneWidget);
    expect(find.text('Consultation Availability'), findsOneWidget);

    // Tap Saturday at 2 PM (an open spot) to book Dentist there.
    final saturday = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_DayColumn')
        .at(6);
    final top = tester.getTopLeft(saturday);
    await tester.tapAt(top + const Offset(20, 14 * 48 + 10));
    await tester.pumpAndSettle();
    expect(find.text('Sat 11/14/26'), findsOneWidget);
    expect(find.text('2:00 PM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('addSessionClient')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dentist').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add session'));
    await tester.pumpAndSettle();
    expect(find.text('Dentist\n2:00 PM – 5:00 PM'), findsOneWidget);

    // Tapping a session opens its details.
    await tester.tap(find.text('Clinic\n1:00 PM – 3:00 PM'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Session details'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('Calendar pencils a client in, then makes it a session', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _savedPrefs,
      openLogTrip: false,
      overrides: [
        googleAccountServiceProvider.overrideWithValue(_CalendarAccount()),
        calendarSourceFactoryProvider.overrideWithValue((_) => _FakeCalendar()),
      ],
    );
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Pencilled in'), findsOneWidget, reason: 'the legend');

    // Just a client and a time: none of a session's details.
    await tester.tap(find.byKey(const Key('pencilIn')));
    await tester.pumpAndSettle();
    expect(find.text('Pencil in'), findsWidgets);
    expect(find.byKey(const Key('addSessionPayer')), findsNothing);
    expect(find.byKey(const Key('addSessionUndated')), findsNothing);
    await tester.tap(find.byKey(const Key('addSessionClient')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dentist').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('addSessionPayer')), findsNothing);
    // Tomorrow, Sunday 11/15, 9 to noon, to start: next week.
    expect(find.text('Sun 11/15/26'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Pencil in'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Later'));
    await tester.pumpAndSettle();
    final pencilled = find.text('Dentist (pencilled in)\n9:00 AM – 12:00 PM');
    expect(pencilled, findsOneWidget);

    // Tapped: make it a session, with the day and times filled in.
    await tester.tap(pencilled);
    await tester.pumpAndSettle();
    expect(find.text('Dentist · pencilled in'), findsOneWidget);
    await tester.tap(find.byKey(const Key('holdToSession')));
    await tester.pumpAndSettle();
    expect(find.text('Make it a session · Dentist'), findsOneWidget);
    expect(find.text('9:00 AM'), findsOneWidget);
    expect(find.byKey(const Key('addSessionPayer')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Make it a session'));
    await tester.pumpAndSettle();
    expect(pencilled, findsNothing);
    expect(find.text('Dentist\n9:00 AM – 12:00 PM'), findsOneWidget);
  });

  testWidgets('Club lists members, marks clients, and shows who paid for '
      'the next webinar, to send them the link', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final soon = DateTime.now().add(const Duration(days: 10));
    final next = DateTime(soon.year, soon.month, soon.day, 20);
    final at = DateTime.now().toUtc().toIso8601String();
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          (c as Map<String, dynamic>)['id'] == 'c'
              ? {...c, 'email': 'clinic@example.com'}
              : c,
      ]),
      // Sam filled out the interest form.
      'club_registrations_v1': jsonEncode([
        {
          'id': 'r1',
          'at': DateTime.now().toIso8601String(),
          'email': 'sam@example.com',
          'name': 'Sam Lee',
          'mailingList': true,
        },
      ]),
      // The clinic's owner was added by hand.
      'club_members_v1': jsonEncode({
        'm1': {
          'v': {'email': 'clinic@example.com', 'name': 'Clara'},
          'at': at,
        },
      }),
      'webinars_v1': jsonEncode({
        'w1': {
          'v': {'start': next.toIso8601String(), 'topic': 'Closets'},
          'at': at,
        },
      }),
      'club_payments_v1': jsonEncode({
        'w1|m1': {
          'v': {'status': 'paid', 'method': 'venmo', 'amount': 20},
          'at': at,
        },
      }),
    };
    await pumpApp(tester, prefs, openLogTrip: false);
    await tester.tap(find.text('Club'));
    await tester.pumpAndSettle();

    expect(find.text('Members (2)'), findsOneWidget);
    expect(find.text('Sam Lee'), findsOneWidget);
    expect(find.text('New'), findsOneWidget, reason: 'Sam just joined');
    expect(find.text('Add as client'), findsOneWidget, reason: 'Sam only');
    expect(find.widgetWithText(ActionChip, 'Client'), findsOneWidget);

    // Leads are contact form inquiries only.
    await tester.tap(find.text('Leads'));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsNothing);
    await tester.tap(find.text('Club'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Webinars (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Closets'), findsOneWidget);
    expect(find.textContaining('1 paid · 1 not paid'), findsOneWidget);
    await tester.tap(find.text('Closets'));
    await tester.pumpAndSettle();
    expect(find.text('Paid (1)'), findsOneWidget);
    expect(find.text('Not paid (1)'), findsOneWidget);
    expect(find.textContaining('First meeting (free)'), findsOneWidget);

    // The join link goes only to Clara, who paid.
    await tester.tap(find.text('Send join link (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('To 1 member who paid'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Clara'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // The invite goes to the mailing list.
    await tester.tap(find.text('Email the invite'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('To 2 members on the mailing list'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Sam pays.
    await tester.tap(find.text('Mark paid'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paid \$20.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Venmo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Paid (2)'), findsOneWidget);
    expect(find.text('Send join link (2)'), findsOneWidget);
  });

  testWidgets('clients with sessions to bill or bills not paid are marked', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          if ((c as Map<String, dynamic>)['id'] == 'c')
            {
              ...c,
              'scheduled': [
                {
                  'id': 's1',
                  'start': '2026-11-10T09:00:00',
                  'end': '2026-11-10T12:00:00',
                },
              ],
            }
          else
            c,
      ]),
    };
    await pumpApp(tester, prefs, openLogTrip: false);
    expect(find.textContaining('Unpaid bill'), findsNothing);
    // Done and not billed yet.
    expect(find.text('To bill · \$225'), findsOneWidget);

    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('11/10/26'));
    await tester.tap(find.text('11/10/26'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Change billing status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Billed').last);
    await tester.pumpAndSettle();
    await goBack(tester);
    await goBack(tester);

    expect(find.text('Unpaid bill · \$225'), findsOneWidget);
    expect(find.textContaining('To bill'), findsNothing);
  });

  testWidgets('a session can be corrected on its details page', (tester) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          if ((c as Map<String, dynamic>)['id'] == 'c')
            {
              ...c,
              'scheduled': [
                {
                  'id': 's1',
                  'start': '2026-11-10T09:00:00',
                  'end': '2026-11-10T12:00:00',
                },
              ],
            }
          else
            c,
      ]),
    };
    await pumpApp(tester, prefs, openLogTrip: false);
    expect(find.text('To bill · \$225'), findsOneWidget);
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    // Tapping the session opens its details.
    await tester.ensureVisible(find.text('11/10/26'));
    await tester.tap(find.text('11/10/26'));
    await tester.pumpAndSettle();
    expect(find.text('Stops at clients'), findsNothing);
    expect(find.text('Edit session'), findsNothing, reason: 'edited in place');

    await tester.tap(find.byTooltip('Edit billed time'));
    await tester.pumpAndSettle();
    final billed = find.widgetWithText(TextField, 'Billed time, in hours');
    await tester.enterText(billed, 'two');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Billed time should be hours, like 2.5 or 2:30.'),
      findsOneWidget,
    );
    await tester.enterText(billed, '2:30');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('\$187.50'), findsWidgets, reason: '2.5 h at \$75');
    expect(find.textContaining('(edited)'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit notes'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes'),
      'Finished early',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Finished early'), findsOneWidget);

    // Back to the booked time.
    await tester.tap(find.byTooltip('Edit billed time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use recorded'));
    await tester.pumpAndSettle();
    expect(find.text('\$225.00'), findsWidgets);
    expect(find.textContaining('(edited)'), findsNothing);
    expect(find.text('Finished early'), findsOneWidget, reason: 'kept');

    // The status dropdown: Billed saves at once; Paid asks how.
    await tester.tap(find.byTooltip('Change billing status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Billed').last);
    await tester.pumpAndSettle();
    expect(find.text('Resend bill'), findsOneWidget);
    await tester.tap(find.byTooltip('Change billing status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paid').last);
    await tester.pumpAndSettle();
    // Asked in a box in front of the page, not further down it.
    expect(find.byKey(const Key('markPaidDialog')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Pick how it was paid.'), findsOneWidget);
    await tester.tap(find.text('Zelle'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Zelle'), findsOneWidget);
    expect(find.text('Resend bill'), findsNothing, reason: 'paid');
  });

  testWidgets('a paid session and an added expense show in Payments', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = {
      ..._savedPrefs,
      'addresses_v1': jsonEncode([
        for (final c
            in jsonDecode(_savedPrefs['addresses_v1']! as String) as List)
          if ((c as Map<String, dynamic>)['id'] == 'c')
            {
              ...c,
              'scheduled': [
                {
                  'id': 's1',
                  'start': '2026-11-10T09:00:00',
                  'end': '2026-11-10T12:00:00',
                },
              ],
            }
          else
            c,
      ]),
    };
    await pumpApp(tester, prefs, openLogTrip: false);

    // Mark Clinic's session paid by Zelle.
    await tester.tap(find.text('Clinic'));
    await tester.pumpAndSettle();
    // Its details open from the client's page too.
    await tester.ensureVisible(find.text('11/10/26'));
    await tester.tap(find.text('11/10/26'));
    await tester.pumpAndSettle();
    expect(find.text('Session details'), findsOneWidget);
    await tester.tap(find.byTooltip('Change billing status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paid').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '225'), findsOneWidget);
    await tester.tap(find.text('Zelle'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    await goBack(tester);
    await goBack(tester);

    await tester.tap(find.text('Billing').last);
    await tester.pumpAndSettle();
    // Opens on Payments; on Sessions the paid one is under "Paid in 2026".
    expect(
      find.widgetWithText(FloatingActionButton, 'Add payment'),
      findsOneWidget,
    );
    await tester.tap(find.textContaining('Sessions ('));
    await tester.pumpAndSettle();
    expect(find.text('Paid in 2026'), findsOneWidget);
    expect(
      find.text('Nothing to bill. Every session is billed or paid.'),
      findsOneWidget,
    );
    expect(find.text('Completed'), findsOneWidget);

    // Tapping it opens the session's full details.
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('Session details'), findsOneWidget);
    expect(find.text('9:00 AM – 12:00 PM'), findsOneWidget, reason: 'booked');
    expect(find.text('Zelle'), findsOneWidget);
    expect(find.text('Paid on'), findsOneWidget);
    expect(find.byTooltip('Change billing status'), findsOneWidget);
    expect(find.text('Send bill'), findsNothing, reason: 'already paid');
    await goBack(tester);

    // Headings sort: up, down, then back to the usual order.
    // Eight columns need a wide window for the table (not the phone list).
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    final amount = find.text('Rate').last;
    expect(find.byIcon(Icons.unfold_more), findsWidgets, reason: 'sortable');
    await tester.tap(amount);
    await tester.pump();
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    await tester.tap(amount);
    await tester.pump();
    expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    await tester.tap(amount);
    await tester.pump();
    expect(find.byIcon(Icons.arrow_downward), findsNothing);

    await tester.tap(find.textContaining('Payments ('));
    await tester.pumpAndSettle();
    expect(find.text('Session 11/10/26'), findsOneWidget);
    expect(find.text('\$225.00'), findsWidgets);
    expect(find.text('received in 2026'), findsOneWidget);

    // Add an expense.
    await tester.tap(find.text('Expenses (0)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Paid to'), 'Canva');
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '12.99');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Canva'), findsOneWidget);
    expect(
      find.text('\$212.01'),
      findsOneWidget,
      reason: 'income less expenses',
    );
  });

  testWidgets('the client list can be searched and sorted', (tester) async {
    await pumpApp(tester, _savedPrefs, openLogTrip: false);
    expect(find.text('Clinic'), findsOneWidget);
    expect(find.text('Dentist'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search clients'),
      'oak ave',
    );
    await tester.pumpAndSettle();
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('Clinic'), findsNothing);
    expect(find.text('All clients (1)'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'nobody');
    await tester.pumpAndSettle();
    expect(find.textContaining('No clients match "nobody"'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('All clients (2)'), findsOneWidget);

    // Z–A puts Dentist first.
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(top('Clinic') < top('Dentist'), isTrue);
    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name (Z–A)'));
    await tester.pumpAndSettle();
    expect(top('Dentist') < top('Clinic'), isTrue);
  });
}

/// Signed out, but with calendar access (enough for the Calendar tab).
class _CalendarAccount implements GoogleAccountService {
  @override
  Future<GoogleSession?> restore() async => null;
  @override
  Future<GoogleSession> signIn() => throw UnimplementedError();
  @override
  Future<void> signOut() async {}
  @override
  Future<http.Client> grantAccess(String scope) async => http.Client();
  @override
  Future<http.Client?> access(String scope) async =>
      scope == calendarScope ? http.Client() : null;
}

class _FakeCalendar implements CalendarSource {
  @override
  Future<List<CalendarInfo>> calendars() async => const [
    CalendarInfo(id: 'me', name: 'Personal', color: 0xFF7986CB),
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
      title: 'Pilates',
      start: DateTime(2026, 11, 13, 10),
      end: DateTime(2026, 11, 13, 11),
    ),
  ];
}
