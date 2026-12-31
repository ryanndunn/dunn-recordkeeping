import 'billing.dart';

/// Where income came from.
enum IncomeSource {
  session('Client session'),
  club('Let\'s Get This Dunn Club'),
  other('Other');

  const IncomeSource(this.label);
  final String label;
}

/// Business expense categories, close to the lines of Schedule C so the
/// totals are easy to hand to an accountant.
enum ExpenseCategory {
  advertising('Advertising & marketing'),
  supplies('Supplies'),
  software('Software & subscriptions'),
  office('Office expenses'),
  education('Education & training'),
  meals('Business meals'),
  insurance('Insurance'),
  fees('Bank & payment fees'),
  professional('Legal & professional'),
  travel('Travel (not mileage)'),
  phone('Phone & internet'),
  other('Other');

  const ExpenseCategory(this.label);
  final String label;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime _parseDay(String s) => _day(DateTime.parse(s));

/// Income entered by hand (not from a session or the Dunn Club).
class ManualPayment {
  const ManualPayment({
    required this.id,
    required this.date,
    required this.amount,
    this.from = '',
    this.description = '',
    this.method,
    this.notes = '',
    this.fee,
  });

  final String id;
  final DateTime date;
  final double amount;

  /// Venmo's fee on it, paid by the business (null: worked out from the
  /// Venmo rate).
  final double? fee;

  /// Who paid.
  final String from;

  /// What it was for.
  final String description;
  final PaymentMethod? method;
  final String notes;

  Map<String, dynamic> toJson() => {
    'date': dateOnly(date),
    'amount': amount,
    if (from.isNotEmpty) 'from': from,
    if (description.isNotEmpty) 'description': description,
    if (method != null) 'method': method!.name,
    if (notes.isNotEmpty) 'notes': notes,
    if (fee != null) 'fee': fee,
  };

  factory ManualPayment.fromJson(String id, Map<String, dynamic> json) =>
      ManualPayment(
        id: id,
        date: _parseDay(json['date'] as String),
        amount: (json['amount'] as num).toDouble(),
        from: json['from'] as String? ?? '',
        description: json['description'] as String? ?? '',
        method: PaymentMethod.values
            .where((m) => m.name == json['method'])
            .firstOrNull,
        notes: json['notes'] as String? ?? '',
        fee: (json['fee'] as num?)?.toDouble(),
      );
}

/// A business expense.
class Expense {
  const Expense({
    required this.id,
    required this.date,
    required this.amount,
    required this.category,
    this.vendor = '',
    this.method = '',
    this.notes = '',
  });

  final String id;
  final DateTime date;
  final double amount;
  final ExpenseCategory category;

  /// Who was paid (store, service).
  final String vendor;

  /// How it was paid (card, cash, …), free text.
  final String method;
  final String notes;

  Map<String, dynamic> toJson() => {
    'date': dateOnly(date),
    'amount': amount,
    'category': category.name,
    if (vendor.isNotEmpty) 'vendor': vendor,
    if (method.isNotEmpty) 'method': method,
    if (notes.isNotEmpty) 'notes': notes,
  };

  factory Expense.fromJson(String id, Map<String, dynamic> json) => Expense(
    id: id,
    date: _parseDay(json['date'] as String),
    amount: (json['amount'] as num).toDouble(),
    category:
        ExpenseCategory.values
            .where((c) => c.name == json['category'])
            .firstOrNull ??
        ExpenseCategory.other,
    vendor: json['vendor'] as String? ?? '',
    method: json['method'] as String? ?? '',
    notes: json['notes'] as String? ?? '',
  );
}

/// A Dunn Club meeting's price; a member's first meeting is free.
const clubPrice = 20.0;

/// One response to the Let's Get This Dunn Club interest form.
class ClubRegistration {
  const ClubRegistration({
    required this.id,
    required this.at,
    required this.email,
    this.name = '',
    this.mailingList,
    this.areas = '',
    this.topics = '',
  });

  final String id;
  final DateTime at;
  final String email;
  final String name;

  /// Their answer to "added to the e-mailing list?" (null if not asked).
  final bool? mailingList;

  /// "Which areas do you struggle to manage?"
  final String areas;

  /// "What topics are you interested in?"
  final String topics;

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'email': email,
    if (name.isNotEmpty) 'name': name,
    if (mailingList != null) 'mailingList': mailingList,
    if (areas.isNotEmpty) 'areas': areas,
    if (topics.isNotEmpty) 'topics': topics,
  };

  factory ClubRegistration.fromJson(Map<String, dynamic> json) =>
      ClubRegistration(
        id: json['id'] as String,
        at: DateTime.parse(json['at'] as String),
        email: json['email'] as String? ?? '',
        name: json['name'] as String? ?? '',
        mailingList: json['mailingList'] as bool?,
        areas: json['areas'] as String? ?? '',
        topics: json['topics'] as String? ?? '',
      );
}

/// Where a member stands for one webinar.
enum ClubStatus {
  paid('Paid'),

  /// Their first meeting (always free), or let in without paying.
  free('Free'),
  unpaid('Not paid');

  const ClubStatus(this.label);
  final String label;
}

/// A member's payment for one webinar, and whether they were sent the
/// link to join. Synced between devices.
class ClubDecision {
  const ClubDecision(
    this.status, {
    this.method,
    this.paidOn,
    this.amount,
    this.linkSentAt,
    this.fee,
  });

  final ClubStatus status;
  final PaymentMethod? method;
  final DateTime? paidOn;
  final double? amount;

  /// Venmo's fee on it (null: worked out from the Venmo rate).
  final double? fee;

  /// When the join link was emailed to them.
  final DateTime? linkSentAt;

  bool get attending => status != ClubStatus.unpaid;

  ClubDecision withLinkSent(DateTime at) => ClubDecision(
    status,
    method: method,
    paidOn: paidOn,
    amount: amount,
    linkSentAt: at,
    fee: fee,
  );

  Map<String, dynamic> toJson() => {
    'status': status.name,
    if (status == ClubStatus.paid) ...{
      if (method != null) 'method': method!.name,
      if (paidOn != null) 'paidOn': dateOnly(paidOn!),
      if (amount != null) 'amount': amount,
      if (fee != null) 'fee': fee,
    },
    if (linkSentAt != null) 'linkSentAt': linkSentAt!.toIso8601String(),
  };

  factory ClubDecision.fromJson(Map<String, dynamic> json) => ClubDecision(
    ClubStatus.values.where((s) => s.name == json['status']).firstOrNull ??
        ClubStatus.unpaid,
    method: PaymentMethod.values
        .where((m) => m.name == json['method'])
        .firstOrNull,
    paidOn: json['paidOn'] == null ? null : _parseDay(json['paidOn'] as String),
    amount: (json['amount'] as num?)?.toDouble(),
    fee: (json['fee'] as num?)?.toDouble(),
    linkSentAt: json['linkSentAt'] == null
        ? null
        : DateTime.parse(json['linkSentAt'] as String),
  );
}

/// What kind of record a ledger payment comes from (to open or edit it).
enum PaymentKind { session, club, manual, stripe }

/// One row of the payments table, whatever it came from.
class LedgerPayment {
  const LedgerPayment({
    required this.id,
    required this.kind,
    required this.date,
    required this.amount,
    required this.source,
    required this.from,
    required this.description,
    this.method,
    this.notes = '',
    this.clientId,
    this.fee = 0,
  });

  /// Stable: `session:<client>:<key>`, `club:<webinar>|<member>`,
  /// `stripe:<checkout session>` or the manual payment's ID.
  final String id;
  final PaymentKind kind;
  final DateTime date;
  final double amount;
  final IncomeSource source;
  final String from;
  final String description;
  final PaymentMethod? method;
  final String notes;

  /// The client, for session payments (and Stripe payments from one).
  final String? clientId;

  /// Venmo's fee on it, paid by the business (Stripe's fees are counted
  /// from Stripe). 0 for none.
  final double fee;
}
