import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mileage_log/features/import/import_plan.dart';
import 'package:mileage_log/features/import/import_sheet.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/models/saved_address.dart';
import 'package:mileage_log/services/client_list.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:mileage_log/services/people_match.dart';
import 'package:mileage_log/services/secret_store.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:mileage_log/widgets/client_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const jane = SavedAddress(
  id: 'jane',
  name: 'Jane Smith',
  address: '1 Elm St',
  placeId: 'p-jane',
  email: 'jane@example.com',
  contacts: [
    ClientContact(id: 'sam', name: 'Sam Smith', email: 'sam@example.com'),
  ],
);
const bob = SavedAddress(
  id: 'bob',
  name: 'Bob Jones',
  address: '2 Oak St',
  placeId: 'p-bob',
  email: 'bob@example.com',
);

void main() {
  test('clientNamed ignores case and spaces, but not the client itself', () {
    expect(clientNamed([jane, bob], ' jane  smith')?.id, 'jane');
    expect(clientNamed([jane, bob], 'Jane Smith', exceptId: 'jane'), isNull);
    expect(clientNamed([jane, bob], 'Jane Smithe'), isNull);
    expect(clientNamed([jane, bob], ''), isNull);
  });

  group('emailOwner', () {
    test('finds a client or a contact, ignoring case and spaces', () {
      expect(emailOwner([jane, bob], ' JANE@example.com '), 'Jane Smith');
      expect(
        emailOwner([jane, bob], 'sam@example.com'),
        'Sam Smith (Jane Smith\'s contact)',
      );
      expect(emailOwner([jane, bob], 'new@example.com'), isNull);
      expect(emailOwner([jane, bob], ''), isNull, reason: 'blank is fine');
    });

    test('the person being edited can keep their own email', () {
      expect(
        emailOwner(
          [jane],
          'jane@example.com',
          clientId: 'jane',
          contactId: SavedAddress.primaryContactId,
        ),
        isNull,
      );
      expect(
        emailOwner(
          [jane],
          'sam@example.com',
          clientId: 'jane',
          contactId: 'sam',
        ),
        isNull,
      );
      // But not someone else's, even on the same client.
      expect(
        emailOwner(
          [jane],
          'jane@example.com',
          clientId: 'jane',
          contactId: 'sam',
        ),
        'Jane Smith',
      );
      expect(
        emailOwner(
          [jane],
          'sam@example.com',
          clientId: 'jane',
          contactId: null,
        ),
        isNotNull,
        reason: 'a new contact',
      );
    });
  });

  test('the import leaves repeated emails off and lists them', () async {
    final sheet = ImportSheet()
      ..clients.addAll(const [
        ClientIn(row: 3, name: 'Ann Lee', email: 'ann@example.com'),
        ClientIn(row: 4, name: 'Ben Lee', email: 'ANN@example.com'),
        ClientIn(row: 5, name: 'Cat Ray', email: 'bob@example.com'),
      ])
      ..contacts.add(
        const ContactIn(
          row: 3,
          client: 'Ann Lee',
          name: 'Dan Lee',
          email: 'sam@example.com',
        ),
      );
    var n = 0;
    final plan = await planImport(
      sheet: sheet,
      existingClients: const [jane, bob],
      existingPayments: const [],
      existingExpenses: const [],
      existingTrips: const [],
      home: null,
      lookUp: (_) async => null,
      measure: (_, _) async => 0,
      now: DateTime(2026, 12, 1),
      newId: () => 'id${n++}',
    );
    final byName = {for (final c in plan.clients) c.name: c};
    expect(byName['Ann Lee']!.email, 'ann@example.com');
    expect(byName['Ben Lee']!.email, '', reason: 'Ann has it');
    expect(byName['Cat Ray']!.email, '', reason: 'Bob, in the app, has it');
    expect(byName['Ann Lee']!.contacts.single.email, '');
    expect(plan.problems, [
      contains(
        'Other contacts row 3: sam@example.com is already used by Sam Smith '
        '(Jane Smith\'s contact)',
      ),
      contains('Clients row 4: ANN@example.com is already used by Ann Lee'),
      contains('Clients row 5: bob@example.com is already used by Bob Jones'),
    ]);
  });

  testWidgets('the client dialog won\'t save an email someone else has', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.saveAddresses(const [jane, bob]);
    ClientInput? saved;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => saved = await showClientDialog(
                context,
                title: 'Edit client',
                client: bob,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // A name another client has is refused too.
    await tester.enterText(
      find.widgetWithText(TextField, 'Bob Jones'),
      '  jane   SMITH ',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('There\'s already a client named Jane Smith'),
      findsOneWidget,
    );
    expect(saved, isNull);
    await tester.enterText(
      find.widgetWithText(TextField, '  jane   SMITH '),
      'Bob Jones',
    );

    final email = find.widgetWithText(TextField, 'bob@example.com');
    await tester.enterText(email, 'sam@example.com');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Already used by Sam Smith (Jane Smith\'s contact)'),
      findsOneWidget,
    );
    expect(saved, isNull);

    // Their own email is fine.
    await tester.enterText(
      find.widgetWithText(TextField, 'sam@example.com'),
      'bob@example.com',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved?.email, 'bob@example.com');
    expect(saved?.place, isA<Place>());
  });
}
