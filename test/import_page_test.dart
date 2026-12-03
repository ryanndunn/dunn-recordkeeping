import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mileage_log/features/import/import_page.dart';
import 'package:mileage_log/models/place.dart';
import 'package:mileage_log/services/local_store.dart';
import 'package:mileage_log/services/secret_store.dart';
import 'package:mileage_log/state/money_provider.dart';
import 'package:mileage_log/state/club_provider.dart';
import 'package:mileage_log/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// Hands back the filled-in test spreadsheet when a file is chosen.
class _PickFixture extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => XFile.fromData(
    File('test/fixtures/import_filled.xlsx').readAsBytesSync(),
    name: 'import_filled.xlsx',
    path: 'import_filled.xlsx',
  );
}

Place _found(String address) =>
    Place(label: address.split(',').first, address: address, placeId: address);

void main() {
  testWidgets('choose the spreadsheet, review, and import', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FileSelectorPlatform.instance = _PickFixture();

    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.saveSettings(
      store.loadSettings().copyWith(
        home: const Place(label: 'Home', address: '1 Home Rd', placeId: 'h'),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        secretStoreProvider.overrideWithValue(
          MemorySecretStore('test-key-0123456789abcd'),
        ),
        placesServiceProvider.overrideWithValue(
          FakePlacesService([
            _found('1 Test Ln, Towson, MD'),
            _found('9 School Rd, Towson, MD'),
            _found('5 Unit Way, Towson, MD'),
          ]),
        ),
        distanceServiceProvider.overrideWithValue(
          FakeDistanceService(miles: 6),
        ),
        clockProvider.overrideWithValue(() => DateTime(2026, 11, 14, 10)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ImportPage()),
      ),
    );

    await tester.tap(find.text('Choose the spreadsheet'));
    await tester.pumpAndSettle();

    expect(find.text('From import_filled.xlsx'), findsOneWidget);
    expect(find.text('3 clients'), findsOneWidget);
    expect(find.text('1 other address · 1 other contact'), findsOneWidget);
    expect(find.text('4 sessions'), findsOneWidget);
    expect(
      find.text(
        '1 paid (\$240.00) · 1 billed, not paid · 1 to bill · 1 booked ahead',
      ),
      findsOneWidget,
    );
    expect(find.text('2 drives'), findsOneWidget);
    expect(find.text('14.4 mi'), findsOneWidget);
    expect(find.text('2 club members'), findsOneWidget);
    expect(
      find.text('1 on the mailing list · 1 is a client'),
      findsOneWidget,
      reason: 'Pat Doe, by email',
    );
    expect(find.textContaining('Worth a look'), findsOneWidget);
    expect(
      find.textContaining('Not found on the map: Nowhere'),
      findsOneWidget,
    );
    expect(container.read(addressesProvider), isEmpty, reason: 'not yet');

    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    expect(find.text('Imported'), findsOneWidget);
    expect(container.read(addressesProvider), hasLength(3));
    expect(container.read(tripsProvider), hasLength(2));
    expect(container.read(manualPaymentsProvider), hasLength(1));
    expect(container.read(expensesProvider), hasLength(1));
    expect(
      [for (final m in container.read(clubMembersProvider)) m.name],
      ['Pat Doe', 'Robin Webinar'],
    );
    expect(container.read(clubMembersProvider).first.client?.name, 'Pat Doe');
    // Saved on the device too.
    expect(store.loadAddresses(), hasLength(3));
    expect(store.loadTrips(), hasLength(2));
  });
}
