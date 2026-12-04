// One-time import of real clients and history from the import
// spreadsheet (docs/Import template.xlsx). Meant to be removed once the
// business data is in.

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../models/money.dart';
import '../../models/saved_address.dart';

class ImportFileException implements Exception {
  const ImportFileException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One row of a tab: its row number and cell values (String, num or
/// bool; null when blank), left to right.
class SheetLine {
  const SheetLine(this.number, this.cells);
  final int number;
  final List<Object?> cells;
}

Iterable<XmlElement> _all(XmlNode n, String local) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == local);

String? _attr(XmlElement e, String local) =>
    e.attributes.where((a) => a.name.local == local).firstOrNull?.value;

/// Every tab of an .xlsx file, by name.
Map<String, List<SheetLine>> readXlsx(List<int> bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const ImportFileException(
      'That file isn\'t an Excel spreadsheet (.xlsx).',
    );
  }
  XmlDocument? doc(String path) {
    final f = zip.findFile(path);
    if (f == null) return null;
    return XmlDocument.parse(utf8.decode(f.content));
  }

  final workbook = doc('xl/workbook.xml');
  final rels = doc('xl/_rels/workbook.xml.rels');
  if (workbook == null || rels == null) {
    throw const ImportFileException(
      'That file isn\'t an Excel spreadsheet (.xlsx).',
    );
  }
  final targets = {
    for (final r in _all(rels, 'Relationship'))
      _attr(r, 'Id'): _attr(r, 'Target'),
  };
  final shared = [
    for (final si in _all(doc('xl/sharedStrings.xml') ?? XmlDocument(), 'si'))
      [
        for (final t in _all(si, 't'))
          // Skip phonetic hints (<rPh>), which aren't part of the text.
          if (t.parentElement?.name.local != 'rPh') t.innerText,
      ].join(),
  ];

  final tabs = <String, List<SheetLine>>{};
  for (final s in _all(workbook, 'sheet')) {
    final name = _attr(s, 'name');
    final target = targets[_attr(s, 'id')];
    if (name == null || target == null) continue;
    final path = target.startsWith('/')
        ? target.substring(1)
        : 'xl/${target.replaceFirst(RegExp(r'^\./'), '')}';
    final sheet = doc(path);
    if (sheet == null) continue;
    final lines = <SheetLine>[];
    var nextRow = 1;
    for (final row in _all(sheet, 'row')) {
      final number = int.tryParse(_attr(row, 'r') ?? '') ?? nextRow;
      nextRow = number + 1;
      final cells = <Object?>[];
      var nextCol = 0;
      for (final c in _all(row, 'c')) {
        final col = _column(_attr(c, 'r')) ?? nextCol;
        nextCol = col + 1;
        final value = _cellValue(c, shared);
        if (value == null) continue;
        while (cells.length <= col) {
          cells.add(null);
        }
        cells[col] = value;
      }
      if (cells.isNotEmpty) lines.add(SheetLine(number, cells));
    }
    tabs[name] = lines;
  }
  return tabs;
}

int? _column(String? ref) {
  if (ref == null) return null;
  final letters = RegExp(r'^[A-Z]+').stringMatch(ref.toUpperCase());
  if (letters == null) return null;
  var n = 0;
  for (final ch in letters.codeUnits) {
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

Object? _cellValue(XmlElement c, List<String> shared) {
  final type = _attr(c, 't');
  final v = c.childElements
      .where((e) => e.name.local == 'v')
      .firstOrNull
      ?.innerText;
  Object? value;
  switch (type) {
    case 's':
      final i = int.tryParse(v ?? '');
      value = i != null && i < shared.length ? shared[i] : null;
    case 'inlineStr':
      value = [for (final t in _all(c, 't')) t.innerText].join();
    case 'str' || 'd':
      value = v;
    case 'b':
      value = v == '1';
    case 'e':
      value = null;
    default:
      value = v == null ? null : num.tryParse(v);
  }
  if (value is String) {
    final t = value.trim();
    return t.isEmpty ? null : t;
  }
  return value;
}

// ---------------------------------------------------------------- rows

class ClientIn {
  const ClientIn({
    required this.row,
    required this.name,
    this.contactName = '',
    this.status = ClientStatus.active,
    this.rate = SavedAddress.defaultHourlyRate,
    this.email = '',
    this.phone = '',
    this.address = '',
    this.addressLabel = '',
    this.large = false,
    this.consultationOn,
    this.policiesSignedOn,
    this.signs = true,
    this.pays = true,
    this.payment,
    this.taxReceipt = false,
    this.notes = '',
  });
  final int row;
  final String name;

  /// The person you deal with, if not the client themself.
  final String contactName;
  final ClientStatus status;
  final double rate;
  final String email;
  final String phone;
  final String address;
  final String addressLabel;
  final bool large;
  final DateTime? consultationOn;
  final DateTime? policiesSignedOn;
  final bool signs;

  /// Whether the client pays, how they like to, and whether they need tax
  /// receipts.
  final bool pays;
  final PreferredPayment? payment;
  final bool taxReceipt;
  final String notes;
}

class AddressIn {
  const AddressIn({
    required this.row,
    required this.client,
    required this.label,
    required this.address,
    this.large = false,
  });
  final int row;
  final String client;
  final String label;
  final String address;
  final bool large;
}

class ContactIn {
  const ContactIn({
    required this.row,
    required this.client,
    required this.name,
    this.who = '',
    this.email = '',
    this.phone = '',
    this.signs = false,
    this.pays = false,
    this.payment,
    this.taxReceipt = false,
  });
  final int row;
  final String client;
  final String name;
  final String who;
  final String email;
  final String phone;
  final bool signs;
  final bool pays;
  final PreferredPayment? payment;
  final bool taxReceipt;
}

class SessionIn {
  const SessionIn({
    required this.row,
    required this.client,
    required this.start,
    this.hours,
    this.amount,
    this.status,
    this.paidOn,
    this.method,
    this.notes = '',
  });
  final int row;
  final String client;

  /// Day and start time (9:00 AM if none given).
  final DateTime start;
  final double? hours;
  final double? amount;
  final BillingStatus? status;
  final DateTime? paidOn;
  final PaymentMethod? method;
  final String notes;
}

class IncomeIn {
  const IncomeIn({
    required this.row,
    required this.date,
    required this.amount,
    this.from = '',
    this.what = '',
    this.method,
    this.notes = '',
  });
  final int row;
  final DateTime date;
  final double amount;
  final String from;
  final String what;
  final PaymentMethod? method;
  final String notes;
}

class ExpenseIn {
  const ExpenseIn({
    required this.row,
    required this.date,
    required this.amount,
    required this.category,
    this.vendor = '',
    this.paidWith = '',
    this.notes = '',
  });
  final int row;
  final DateTime date;
  final double amount;
  final ExpenseCategory category;
  final String vendor;
  final String paidWith;
  final String notes;
}

class DriveIn {
  const DriveIn({
    required this.row,
    required this.date,
    required this.from,
    required this.to,
    this.miles,
    this.notes = '',
  });
  final int row;
  final DateTime date;

  /// "Home", a client's name, or an address.
  final String from;
  final String to;
  final double? miles;
  final String notes;
}

/// Someone in the Dunn Club (members are virtual; many aren't clients).
class MemberIn {
  const MemberIn({
    required this.row,
    required this.email,
    this.name = '',
    this.phone = '',
    this.joined,
    this.mailingList = true,
    this.notes = '',
  });
  final int row;
  final String email;
  final String name;
  final String phone;
  final DateTime? joined;
  final bool mailingList;
  final String notes;
}

/// Everything read from the import spreadsheet, and what's wrong with it.
class ImportSheet {
  final clients = <ClientIn>[];
  final addresses = <AddressIn>[];
  final contacts = <ContactIn>[];
  final sessions = <SessionIn>[];
  final income = <IncomeIn>[];
  final expenses = <ExpenseIn>[];
  final drives = <DriveIn>[];
  final members = <MemberIn>[];

  /// Rows skipped, or worth a look, e.g. "Sessions row 7: no date".
  final problems = <String>[];

  bool get isEmpty =>
      clients.isEmpty &&
      sessions.isEmpty &&
      income.isEmpty &&
      expenses.isEmpty &&
      drives.isEmpty &&
      members.isEmpty;
}

/// Thrown for a cell that can't be read; the row is skipped.
class _Bad implements Exception {
  const _Bad(this.message);
  final String message;
}

String _heading(Object? v) => '$v'
    .toLowerCase()
    .replaceAll('*', '')
    .replaceAll(RegExp(r'\(.*?\)'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// A tab's rows as heading → value, with the row number.
class _Tab {
  _Tab(this.name, this.columns, this.lines);
  final String name;
  final Map<String, int> columns;
  final List<SheetLine> lines;
}

/// The rows of [tab] below its heading row (the first row that has
/// [first] as a heading), or null if there's no such tab.
_Tab? _table(
  Map<String, List<SheetLine>> tabs,
  String tab,
  String first,
  List<String> required,
  List<String> problems,
) {
  final lines = tabs.entries
      .where((e) => _heading(e.key) == _heading(tab))
      .firstOrNull
      ?.value;
  if (lines == null) return null;
  for (var i = 0; i < lines.length && i < 6; i++) {
    final headings = [for (final c in lines[i].cells) _heading(c)];
    if (!headings.contains(first)) continue;
    final columns = <String, int>{};
    for (var c = 0; c < headings.length; c++) {
      if (headings[c].isNotEmpty) columns.putIfAbsent(headings[c], () => c);
    }
    final missing = [
      for (final r in required)
        if (!columns.containsKey(r)) r,
    ];
    if (missing.isNotEmpty) {
      problems.add(
        '$tab tab: no "${missing.join('", "')}" column, so it was skipped.',
      );
      return null;
    }
    return _Tab(tab, columns, lines.sublist(i + 1));
  }
  problems.add('$tab tab: no heading row found, so it was skipped.');
  return null;
}

/// Reads [tabs] (from [readXlsx]). Example rows (with "Example:" in
/// them) and blank rows are skipped.
ImportSheet parseImport(Map<String, List<SheetLine>> tabs) {
  final out = ImportSheet();
  final p = out.problems;

  void each(_Tab? t, void Function(_Row r) read) {
    if (t == null) return;
    for (final line in t.lines) {
      final cells = line.cells.where((c) => c != null).toList();
      if (cells.isEmpty) continue;
      if (cells.any((c) => '$c'.toLowerCase().contains('example:'))) continue;
      try {
        read(_Row(t, line));
      } on _Bad catch (e) {
        p.add('${t.name} row ${line.number}: ${e.message} Skipped.');
      }
    }
  }

  final names = <String, String>{};
  each(_table(tabs, 'Clients', 'client name', ['client name'], p), (r) {
    final name = r.text('client name', required: true);
    final key = name.toLowerCase();
    if (names.containsKey(key)) {
      throw _Bad('"$name" is already on an earlier row.');
    }
    final rate = r.number('hourly rate');
    out.clients.add(
      ClientIn(
        row: r.row,
        name: name,
        contactName: r.text('main contact'),
        status:
            r.pick('status', {
              for (final s in ClientStatus.values) ...{
                s.label: s,
                s.shortLabel: s,
              },
              'Pending policy': ClientStatus.policyDoc,
            }) ??
            ClientStatus.active,
        rate: rate ?? SavedAddress.defaultHourlyRate,
        email: r.text('email'),
        phone: r.text('phone'),
        address: r.text('address'),
        addressLabel: r.text('address name'),
        large: r.yesNo('large property') ?? false,
        consultationOn: r.date('consultation date'),
        policiesSignedOn: r.date('policies signed date'),
        signs: r.yesNo('client signs policies') ?? true,
        pays: r.yesNo('pays') ?? true,
        payment: r.preferred('preferred payment'),
        taxReceipt: r.yesNo('needs tax receipts') ?? false,
        notes: r.text('notes'),
      ),
    );
    names[key] = name;
  });

  String client(_Row r) {
    final name = r.text('client name', required: true);
    final known = names[name.toLowerCase()];
    if (known == null) {
      throw _Bad('"$name" isn\'t on the Clients tab.');
    }
    return known;
  }

  each(
    _table(tabs, 'Other addresses', 'client name', [
      'client name',
      'address',
    ], p),
    (r) => out.addresses.add(
      AddressIn(
        row: r.row,
        client: client(r),
        label: r.text('address name').isEmpty
            ? 'Other address'
            : r.text('address name'),
        address: r.text('address', required: true),
        large: r.yesNo('large property') ?? false,
      ),
    ),
  );

  each(
    _table(tabs, 'Other contacts', 'client name', [
      'client name',
      'contact name',
    ], p),
    (r) => out.contacts.add(
      ContactIn(
        row: r.row,
        client: client(r),
        name: r.text('contact name', required: true),
        who: r.text('who they are'),
        email: r.text('email'),
        phone: r.text('phone'),
        signs: r.yesNo('signs policies') ?? false,
        pays: r.yesNo('pays') ?? false,
        payment: r.preferred('preferred payment'),
        taxReceipt: r.yesNo('needs tax receipts') ?? false,
      ),
    ),
  );

  each(_table(tabs, 'Sessions', 'client name', ['client name', 'date'], p), (
    r,
  ) {
    final day = r.date('date', required: true)!;
    final time = r.time('start time') ?? const Duration(hours: 9);
    final hours = r.number('hours');
    if (hours != null && (hours <= 0 || hours > 24)) {
      throw _Bad('Hours should be between 0 and 24.');
    }
    out.sessions.add(
      SessionIn(
        row: r.row,
        client: client(r),
        start: DateTime(day.year, day.month, day.day).add(time),
        hours: hours,
        amount: r.number('amount'),
        status: r.pick('billing status', {
          for (final s in BillingStatus.values) s.label: s,
          'To bill': BillingStatus.needToBill,
          'Unpaid': BillingStatus.billed,
        }),
        paidOn: r.date('paid on'),
        method: r.method('paid by'),
        notes: r.text('notes'),
      ),
    );
  });

  each(
    _table(tabs, 'Other income', 'date', ['date', 'amount'], p),
    (r) => out.income.add(
      IncomeIn(
        row: r.row,
        date: r.date('date', required: true)!,
        amount: r.number('amount', required: true)!,
        from: r.text('from'),
        what: r.text('what for'),
        method: r.method('paid by'),
        notes: r.text('notes'),
      ),
    ),
  );

  each(
    _table(tabs, 'Expenses', 'date', ['date', 'amount', 'category'], p),
    (r) => out.expenses.add(
      ExpenseIn(
        row: r.row,
        date: r.date('date', required: true)!,
        amount: r.number('amount', required: true)!,
        category: r.pick('category', {
          for (final c in ExpenseCategory.values) c.label: c,
        }, required: true)!,
        vendor: r.text('vendor'),
        paidWith: r.text('paid with'),
        notes: r.text('notes'),
      ),
    ),
  );

  each(
    _table(tabs, 'Mileage', 'date', ['date', 'from', 'to'], p),
    (r) => out.drives.add(
      DriveIn(
        row: r.row,
        date: r.date('date', required: true)!,
        from: r.text('from', required: true),
        to: r.text('to', required: true),
        miles: r.number('miles'),
        notes: r.text('notes'),
      ),
    ),
  );

  final memberEmails = <String>{};
  each(_table(tabs, 'Club members', 'email', ['email'], p), (r) {
    final email = r.text('email', required: true);
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      throw _Bad('"$email" isn\'t an email address.');
    }
    if (!memberEmails.add(email.toLowerCase())) {
      throw _Bad('$email is already on an earlier row.');
    }
    out.members.add(
      MemberIn(
        row: r.row,
        email: email,
        name: r.text('name'),
        phone: r.text('phone'),
        joined: r.date('joined'),
        mailingList: r.yesNo('mailing list') ?? true,
        notes: r.text('notes'),
      ),
    );
  });

  if (tabs.isNotEmpty &&
      !tabs.keys.any((k) => _heading(k) == 'clients') &&
      out.isEmpty) {
    p.add(
      'No Clients tab found. Is this the import spreadsheet '
      '(docs/Import template.xlsx)?',
    );
  }
  return out;
}

/// One row's cells by heading, read as each column's type.
class _Row {
  _Row(this.tab, this.line);
  final _Tab tab;
  final SheetLine line;

  int get row => line.number;

  Object? _raw(String heading) {
    final i = tab.columns[heading];
    if (i == null || i >= line.cells.length) return null;
    return line.cells[i];
  }

  String _label(String heading) => heading.isEmpty
      ? heading
      : heading[0].toUpperCase() + heading.substring(1);

  String text(String heading, {bool required = false}) {
    final v = _raw(heading);
    final s = switch (v) {
      null => '',
      num n when n == n.roundToDouble() => n.toInt().toString(),
      _ => '$v'.trim(),
    };
    if (required && s.isEmpty) throw _Bad('No ${_label(heading)}.');
    return s;
  }

  double? number(String heading, {bool required = false}) {
    final v = _raw(heading);
    if (v == null) {
      if (required) throw _Bad('No ${_label(heading)}.');
      return null;
    }
    if (v is num) return v.toDouble();
    final n = double.tryParse('$v'.replaceAll(RegExp(r'[\$,\s]'), ''));
    if (n == null) {
      throw _Bad('${_label(heading)} "$v" isn\'t a number.');
    }
    return n;
  }

  DateTime? date(String heading, {bool required = false}) {
    final v = _raw(heading);
    if (v == null) {
      if (required) throw _Bad('No ${_label(heading)}.');
      return null;
    }
    final d = parseSheetDate(v);
    if (d == null) {
      throw _Bad('${_label(heading)} "$v" isn\'t a date like 03/12/2026.');
    }
    return d;
  }

  Duration? time(String heading) {
    final v = _raw(heading);
    if (v == null) return null;
    final t = parseSheetTime(v);
    if (t == null) {
      throw _Bad('${_label(heading)} "$v" isn\'t a time like 9:00 AM.');
    }
    return t;
  }

  bool? yesNo(String heading) {
    final v = _raw(heading);
    if (v == null) return null;
    if (v is bool) return v;
    final s = '$v'.trim().toLowerCase();
    if (['yes', 'y', 'true', 'x', '1'].contains(s)) return true;
    if (['no', 'n', 'false', '0'].contains(s)) return false;
    throw _Bad('${_label(heading)} should be Yes or No, not "$v".');
  }

  T? pick<T>(String heading, Map<String, T> options, {bool required = false}) {
    final v = _raw(heading);
    if (v == null) {
      if (required) throw _Bad('No ${_label(heading)}.');
      return null;
    }
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9&]+'), ' ').trim();
    final want = norm('$v');
    for (final e in options.entries) {
      if (norm(e.key) == want) return e.value;
    }
    throw _Bad('${_label(heading)} "$v" isn\'t one of the choices.');
  }

  PreferredPayment? preferred(String heading) => pick(heading, {
    for (final p in PreferredPayment.values) p.label: p,
    'Card': PreferredPayment.creditCard,
    'Stripe': PreferredPayment.creditCard,
    'Cheque': PreferredPayment.check,
  });

  PaymentMethod? method(String heading) => pick(heading, {
    for (final m in PaymentMethod.values) m.label: m,
    'Stripe': PaymentMethod.stripeCard,
    'Card': PaymentMethod.stripeCard,
    'Credit card': PaymentMethod.stripeCard,
    'Affirm': PaymentMethod.stripeAffirm,
    'Klarna': PaymentMethod.stripeKlarna,
  });
}

/// A date cell: an Excel day number, or text like 3/12/2026, 3/12/26 or
/// 2026-03-12. Null if it isn't one.
DateTime? parseSheetDate(Object v) {
  if (v is num) {
    if (v < 1 || v > 200000) return null;
    final d = DateTime(1899, 12, 30).add(Duration(days: v.floor()));
    return DateTime(d.year, d.month, d.day);
  }
  final s = '$v'.trim();
  final us = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})(?!\d)')
      .firstMatch(s);
  if (us != null) {
    var y = int.parse(us[3]!);
    if (y < 100) y += 2000;
    final m = int.parse(us[1]!), d = int.parse(us[2]!);
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    return DateTime(y, m, d);
  }
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (iso != null) {
    return DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  }
  return null;
}

/// A time cell: part of a day (0.375 is 9:00 AM), or text like 9:00 AM,
/// 9am or 13:30. Null if it isn't one.
Duration? parseSheetTime(Object v) {
  if (v is num) {
    final minutes = ((v - v.floor()) * 24 * 60).round();
    return Duration(minutes: minutes % (24 * 60));
  }
  final m = RegExp(
    r'^(\d{1,2})(?::(\d{2}))?(?::\d{2})?\s*([ap])?\.?\s*m?\.?$',
    caseSensitive: false,
  ).firstMatch('$v'.trim());
  if (m == null) return null;
  var h = int.parse(m[1]!);
  final min = int.parse(m[2] ?? '0');
  final ampm = m[3]?.toLowerCase();
  if (min > 59 || h > 23) return null;
  if (ampm != null) {
    if (h < 1 || h > 12) return null;
    if (ampm == 'p' && h != 12) h += 12;
    if (ampm == 'a' && h == 12) h = 0;
  }
  return Duration(hours: h, minutes: min);
}
