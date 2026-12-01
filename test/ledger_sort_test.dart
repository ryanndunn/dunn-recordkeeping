import 'package:flutter_test/flutter_test.dart';
import 'package:mileage_log/widgets/ledger_table.dart';

void main() {
  final rows = [
    ['11/10/26', 'Clinic', 'Done', r'$225.00'],
    ['01/05/27', 'apple', 'Done', '—'],
    ['12/01/25', 'Bakery', 'Upcoming', r'$1,050.00'],
    ['11/10/26', 'Dentist', '', r'$75.00'],
  ];
  List<String> sorted(int? column, {bool ascending = true}) => [
    for (final r in sortLedgerRows(
      rows,
      (r) => r,
      column,
      ascending: ascending,
    ))
      r[1],
  ];

  test('no column keeps the usual order', () {
    expect(sorted(null), ['Clinic', 'apple', 'Bakery', 'Dentist']);
  });

  test('dates sort as dates, across years; ties keep their order', () {
    expect(sorted(0), ['Bakery', 'Clinic', 'Dentist', 'apple']);
    expect(sorted(0, ascending: false), [
      'apple',
      'Clinic',
      'Dentist',
      'Bakery',
    ]);
  });

  test('text ignores case; blanks go last either way', () {
    expect(sorted(1), ['apple', 'Bakery', 'Clinic', 'Dentist']);
    expect(sorted(2), ['Clinic', 'apple', 'Bakery', 'Dentist']);
    expect(sorted(2, ascending: false).last, 'Dentist');
  });

  test('amounts sort as numbers, with no amount last', () {
    expect(sorted(3), ['Dentist', 'Clinic', 'Bakery', 'apple']);
    expect(sorted(3, ascending: false), [
      'Bakery',
      'Clinic',
      'Dentist',
      'apple',
    ]);
  });
}
