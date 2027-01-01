import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/billing.dart';
import '../services/client_jobs.dart';
import '../services/people_match.dart';
import '../services/stripe.dart';
import 'money_provider.dart';
import 'providers.dart';

/// Talks to Stripe with a key (overridden in tests).
final stripeSourceFactoryProvider = Provider<StripeSource Function(String)>(
  (ref) =>
      (key) => StripeApi(key),
);

// -------------------------------------------------------------------- key

final stripeKeyProvider = NotifierProvider<StripeKeyNotifier, String?>(
  StripeKeyNotifier.new,
);

/// The Stripe restricted key, kept in the keychain / keystore and synced
/// to the other device (newest entry wins).
class StripeKeyNotifier extends Notifier<String?> {
  @override
  String? build() => ref.read(secretStoreProvider).stripeKey;

  /// When it was last entered or removed, on either device.
  DateTime? get changedAt => ref.read(localStoreProvider).stripeKeyChangedAt;

  /// Entered (or removed) on this device: saved and synced.
  Future<void> set(String? key) async {
    await _store(key, ref.read(clockProvider)().toUtc());
    ref.read(syncProvider.notifier).localChanged();
  }

  /// Arrived from the other device (no re-sync).
  Future<void> setFromSync(String? key, DateTime at) => _store(key, at);

  /// Forgotten on this device only (switching Google account).
  Future<void> forget() => _store(null, null);

  Future<void> _store(String? key, DateTime? at) async {
    final secrets = ref.read(secretStoreProvider);
    await secrets.setStripeKey(key);
    await ref.read(localStoreProvider).setStripeKeyChangedAt(at);
    state = secrets.stripeKey;
  }
}

// --------------------------------------------------------------- payments

class StripeState {
  const StripeState({
    this.payments = const [],
    this.checkedAt,
    this.checking = false,
    this.error,
    this.since,
    this.openLinks = const [],
  });

  /// Paid checkouts since [since], newest first.
  final List<StripePayment> payments;

  /// Payment links made in the Stripe dashboard that can still be paid,
  /// as last read (not kept between runs).
  final List<StripeLink> openLinks;

  /// The day they were read from, so a new start date reads them again.
  final DateTime? since;

  /// When Stripe was last read.
  final DateTime? checkedAt;
  final bool checking;
  final String? error;

  StripeState copyWith({
    List<StripePayment>? payments,
    DateTime? checkedAt,
    bool? checking,
    String? error,
    bool clearError = false,
    List<StripeLink>? openLinks,
  }) => StripeState(
    payments: payments ?? this.payments,
    checkedAt: checkedAt ?? this.checkedAt,
    checking: checking ?? this.checking,
    error: clearError ? null : (error ?? this.error),
    since: since,
    openLinks: openLinks ?? this.openLinks,
  );
}

final stripeProvider = NotifierProvider<StripeNotifier, StripeState>(
  StripeNotifier.new,
);

/// Payments from Stripe, read on each sync (at most every
/// [refreshEvery]) and matched to clients' sessions.
class StripeNotifier extends Notifier<StripeState> {
  static const refreshEvery = Duration(minutes: 10);

  /// How often Stripe is checked while bills with payment links are out
  /// (see [watch]).
  static const watchEvery = Duration(minutes: 2);

  @override
  StripeState build() {
    final raw = ref.read(localStoreProvider).stripePaymentsRaw;
    if (raw == null) return const StripeState();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final since = DateTime.tryParse(json['since'] as String? ?? '');
    final from = this.since();
    return StripeState(
      payments: [
        for (final p in json['payments'] as List)
          if (StripePayment.fromJson(p as Map<String, dynamic>)
              case final payment when !payment.at.isBefore(from))
            payment,
      ],
      checkedAt: DateTime.tryParse(json['checkedAt'] as String? ?? ''),
      since: since,
    );
  }

  /// The day payments are read from: as set in Settings, else January 1
  /// of last year (this year's and last year's taxes).
  DateTime since() =>
      ref.read(settingsProvider).business.stripeFrom ??
      DateTime(ref.read(clockProvider)().year - 1);

  /// Reads payments from [day] on (null: from January 1 of last year),
  /// here and, through sync, on the other devices.
  Future<void> setSince(DateTime? day) async {
    final settings = ref.read(settingsProvider.notifier);
    final biz = ref.read(settingsProvider).business;
    await settings.setBusiness(
      day == null
          ? biz.copyWith(clearStripeFrom: true)
          : biz.copyWith(stripeFrom: DateTime(day.year, day.month, day.day)),
    );
    // Payments from before it go now; the rest are read again.
    final from = since();
    state = StripeState(
      payments: [
        for (final p in state.payments)
          if (!p.at.isBefore(from)) p,
      ],
      checkedAt: state.checkedAt,
      since: state.since,
    );
    await refresh(force: true);
  }

  /// Tries [key]; if Stripe accepts it, keeps it (and syncs it) and loads
  /// the payments. Returns what went wrong, or null.
  Future<String?> connect(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return 'Paste the key first.';
    if (trimmed.startsWith('sk_')) {
      return 'That\'s a secret key, which can do anything in your Stripe '
          'account. Make a restricted key instead (it starts with rk_).';
    }
    state = state.copyWith(checking: true, clearError: true);
    try {
      final from = since();
      final source = ref.read(stripeSourceFactoryProvider)(trimmed);
      final payments = await source.paymentsSince(from);
      await ref.read(stripeKeyProvider.notifier).set(trimmed);
      await _keep(payments, from, await _readLinks(source));
      return null;
    } on StripeException catch (e) {
      state = state.copyWith(checking: false);
      return e.message;
    }
  }

  /// Stops reading Stripe here and on the other device. Matches already
  /// made stay.
  Future<void> disconnect() async {
    await ref.read(stripeKeyProvider.notifier).set(null);
    await forgetPayments();
  }

  /// Clears what was read (the key is gone).
  Future<void> forgetPayments() async {
    state = const StripeState();
    await ref.read(localStoreProvider).setStripePaymentsRaw(null);
  }

  /// Some session has a payment link out that hasn't been paid.
  bool get billsOut => ref
      .read(addressesProvider)
      .any(
        (c) => c.billing.values.any(
          (b) => b.link != null && b.status != BillingStatus.paid,
        ),
      );

  /// Called every minute while the app is open: checks Stripe every
  /// [watchEvery] while a bill is waiting to be paid, so it's marked paid
  /// soon after.
  Future<void> watch() async {
    if (ref.read(stripeKeyProvider) == null || state.checking || !billsOut) {
      return;
    }
    final last = state.checkedAt;
    if (last != null &&
        ref.read(clockProvider)().difference(last) < watchEvery) {
      return;
    }
    await refresh(force: true);
  }

  /// Reads new payments (during each sync, or now with [force]).
  Future<void> refresh({bool force = false}) async {
    final key = ref.read(stripeKeyProvider);
    if (key == null) {
      if (state.payments.isNotEmpty) await forgetPayments();
      return;
    }
    final last = state.checkedAt;
    final now = ref.read(clockProvider)();
    if (state.checking) return;
    final from = since();
    // A new start date (here or from another device): read again now.
    if (state.since != from) force = true;
    if (!force && last != null && now.difference(last) < refreshEvery) {
      return;
    }
    state = state.copyWith(checking: true, clearError: true);
    try {
      final source = ref.read(stripeSourceFactoryProvider)(key);
      final payments = await source.paymentsSince(from);
      await _keep(payments, from, await _readLinks(source));
    } on StripeException catch (e) {
      state = state.copyWith(
        checking: false,
        error: e.badKey
            ? 'Stripe didn\'t accept the key: ${e.message}'
            : e.message,
      );
    }
  }

  /// Links made in the dashboard; none if they can't be read (the key may
  /// not be allowed to), which doesn't stop payments being read.
  Future<List<StripeLink>> _readLinks(StripeSource source) async {
    try {
      return await source.openLinks();
    } on StripeException {
      return const [];
    }
  }

  Future<void> _keep(
    List<StripePayment> payments,
    DateTime since, [
    List<StripeLink> openLinks = const [],
  ]) async {
    final at = ref.read(clockProvider)();
    // Nothing new: keep the same list, so what's worked out from it (the
    // payments table, fees) isn't worked out again.
    String json(List<StripePayment> l) =>
        jsonEncode([for (final p in l) p.toJson()]);
    final same = json(payments) == json(state.payments);
    state = StripeState(
      payments: same ? state.payments : payments,
      checkedAt: at,
      since: since,
      openLinks: openLinks,
    );
    await ref
        .read(localStoreProvider)
        .setStripePaymentsRaw(
          jsonEncode({
            'checkedAt': at.toIso8601String(),
            'since': since.toIso8601String(),
            'payments': [for (final p in payments) p.toJson()],
          }),
        );
    await _attachLinks();
    await _matchNew();
  }

  /// Links made in the dashboard that clearly bill a session: saved on it,
  /// so it's "Billed", and marked paid when the link is paid.
  Future<void> _attachLinks() async {
    // Taken off a session by hand: not put back on one.
    final setAside = ref.read(stripeDecisionsProvider);
    final found = matchOpenLinks(
      [
        for (final l in state.openLinks)
          if (!setAside.containsKey(l.id)) l,
      ],
      ref.read(addressesProvider),
      (c) => sessionsOf(c.id),
      ref.read(settingsProvider).business,
    );
    for (final f in found) {
      await attachLink(f.client.id, f.session, f.link);
    }
  }

  /// [link], made in the dashboard, bills [session] of [clientId]'s: saved
  /// on it ("Billed"), so paying it marks the session paid.
  Future<void> attachLink(
    String clientId,
    ClientJobEntry session,
    StripeLink link,
  ) async {
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return;
    final now = ref.read(clockProvider)();
    await ref
        .read(addressesProvider.notifier)
        .replace(
          withBilling(
            client,
            session,
            SessionBilling(
              status: BillingStatus.billed,
              link: SessionPaymentLink(
                id: link.id,
                url: link.url,
                amount:
                    link.amount ??
                    sessionAmount(
                      client,
                      session,
                      ref.read(settingsProvider).business,
                    ) ??
                    0,
                createdOn: DateTime(now.year, now.month, now.day),
              ),
            ),
          ),
        );
  }

  /// Takes [session]'s payment link off it (back to "Need to bill")
  /// without turning the link off in Stripe: it was the wrong one. It
  /// isn't put on a session by itself again (on any device).
  Future<void> detachLink(String clientId, ClientJobEntry session) async {
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return;
    final billing = billingFor(client, session);
    final link = billing.link;
    if (link == null) return;
    await _decide(link.id, const StripeDecision());
    await ref
        .read(addressesProvider.notifier)
        .replace(
          withBilling(
            client,
            session,
            billing.status == BillingStatus.billed
                ? SessionBilling.unbilled
                : billing.withoutLink(),
          ),
        );
  }

  /// Dashboard links not on any session, to pick from.
  List<StripeLink> get unusedLinks {
    final used = {
      for (final c in ref.read(addressesProvider))
        for (final b in c.billing.values)
          if (b.link != null) b.link!.id,
    };
    return [
      for (final l in state.openLinks)
        if (!used.contains(l.id)) l,
    ];
  }

  /// [clientId]'s sessions, as on their page.
  List<ClientJobEntry> sessionsOf(String clientId) {
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return const [];
    return clientJobs(
      client: client,
      jobs: ref.read(allJobSummariesProvider),
      trips: ref.read(tripsProvider),
      now: ref.read(clockProvider)(),
    );
  }

  /// Payments not decided yet: matched to a session when the payer is a
  /// client (or their contact) and one session clearly fits.
  Future<void> _matchNew() async {
    final decisions = ref.read(stripeDecisionsProvider);
    for (final p in state.payments) {
      if (decisions.containsKey(p.id) || p.fullyRefunded) continue;
      final clients = ref.read(addressesProvider);
      // Already on a session (e.g. matched before switching accounts).
      final owner = clients
          .where((c) => c.billing.values.any((b) => b.stripeId == p.id))
          .firstOrNull;
      if (owner != null) {
        final key = owner.billing.entries
            .firstWhere((e) => e.value.stripeId == p.id)
            .key;
        await _decide(
          p.id,
          StripeDecision(clientId: owner.id, sessionKey: key, automatic: true),
        );
        continue;
      }
      // Paid through a link the app made: exactly its session.
      final fromLink = linkedSession(p, clients, (c) => sessionsOf(c.id));
      if (fromLink != null) {
        await link(p, fromLink.client.id, fromLink.session, automatic: true);
        // A bill just paid: say so (not for old ones found later).
        final now = ref.read(clockProvider)();
        if (now.difference(p.at) < const Duration(days: 7)) {
          final s = fromLink.session;
          final d = s.scheduled?.start ?? s.start;
          ref
              .read(stripePaidNoticesProvider.notifier)
              .add(
                '${fromLink.client.name} paid '
                '\$${p.net.toStringAsFixed(2)} for the session on '
                '${d.month}/${d.day} (${p.method.label}). Marked paid.',
              );
        }
        continue;
      }
      final who = matchPerson(email: p.email, name: p.name, clients: clients);
      if (who == null) continue;
      final session = pickSession(
        p,
        who.client,
        sessionsOf(who.client.id),
        ref.read(settingsProvider).business,
      );
      if (session == null) continue;
      await link(p, who.client.id, session, automatic: true);
    }
  }

  /// [payment] paid for [session] of [clientId]'s: that session is marked
  /// paid (with Stripe's amount, date and method). A session it paid
  /// before goes back to "Need to bill".
  Future<void> link(
    StripePayment payment,
    String clientId,
    ClientJobEntry session, {
    bool automatic = false,
  }) async {
    await _unlink(payment.id);
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return;
    await ref
        .read(addressesProvider.notifier)
        .replace(paidByStripe(client, session, payment));
    await _decide(
      payment.id,
      StripeDecision(
        clientId: clientId,
        sessionKey: session.billingKeys.first,
        automatic: automatic,
      ),
    );
  }

  /// Makes a one-time payment link for [amount] dollars for [session] of
  /// [clientId]'s, and saves it on the session (now "Billed"). Returns
  /// what went wrong, or null.
  Future<String?> createLink(
    String clientId,
    ClientJobEntry session, {
    required double amount,
    required String name,
  }) async {
    final key = ref.read(stripeKeyProvider);
    if (key == null) return 'Connect Stripe in Settings first.';
    if (amount < 0.5) return 'Stripe needs at least \$0.50.';
    final ({String id, String url}) made;
    try {
      made = await ref
          .read(stripeSourceFactoryProvider)(key)
          .createPaymentLink(
            amount: amount,
            name: name,
            clientId: clientId,
            sessionKey: session.billingKeys.first,
          );
    } on StripeException catch (e) {
      return e.badKey
          ? '${e.message}\n\nThe Stripe key needs Write access to Payment '
                'Links (and Products and Prices) to make links. In Stripe, '
                'edit the restricted key (or make a new one), then use '
                'Settings → Stripe → Change key.'
          : e.message;
    }
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return null;
    final now = ref.read(clockProvider)();
    await ref
        .read(addressesProvider.notifier)
        .replace(
          withBilling(
            client,
            session,
            SessionBilling(
              status: BillingStatus.billed,
              link: SessionPaymentLink(
                id: made.id,
                url: made.url,
                amount: amount,
                createdOn: DateTime(now.year, now.month, now.day),
              ),
            ),
          ),
        );
    return null;
  }

  /// Turns off [session]'s payment link so it can't be paid, and removes
  /// it from the session (back to "Need to bill"). Returns what went
  /// wrong, or null.
  Future<String?> turnOffLink(String clientId, ClientJobEntry session) async {
    final client = ref
        .read(addressesProvider)
        .where((c) => c.id == clientId)
        .firstOrNull;
    if (client == null) return null;
    final billing = billingFor(client, session);
    final link = billing.link;
    if (link == null) return null;
    final key = ref.read(stripeKeyProvider);
    if (key == null) return 'Connect Stripe in Settings first.';
    try {
      await ref
          .read(stripeSourceFactoryProvider)(key)
          .deactivatePaymentLink(link.id);
    } on StripeException catch (e) {
      return e.message;
    }
    await ref
        .read(addressesProvider.notifier)
        .replace(
          withBilling(
            client,
            session,
            billing.status == BillingStatus.billed
                ? SessionBilling.unbilled
                : billing.withoutLink(),
          ),
        );
    return null;
  }

  /// [payment] isn't for a session (other income, from [clientId] if
  /// given).
  Future<void> notForSession(StripePayment payment, {String? clientId}) async {
    await _unlink(payment.id);
    await _decide(payment.id, StripeDecision(clientId: clientId));
  }

  Future<void> _unlink(String paymentId) async {
    final clients = ref.read(addressesProvider.notifier);
    for (final c in ref.read(addressesProvider)) {
      if (c.billing.values.any((b) => b.stripeId == paymentId)) {
        await clients.replace(withoutStripe(c, paymentId));
      }
    }
  }

  Future<void> _decide(String paymentId, StripeDecision d) => ref
      .read(stripeDecisionRecordsProvider.notifier)
      .put(paymentId, d.toJson());
}

final stripePaidNoticesProvider =
    NotifierProvider<StripePaidNoticesNotifier, List<String>>(
      StripePaidNoticesNotifier.new,
    );

/// Bills just paid through Stripe, to show once ("Jane Smith paid …").
class StripePaidNoticesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  void add(String notice) => state = [...state, notice];

  /// Shown: forget them.
  void clear() => state = const [];
}

/// Stripe payments still waiting for you to say what they were for.
final unmatchedStripeProvider = Provider<List<StripePayment>>((ref) {
  final decisions = ref.watch(stripeDecisionsProvider);
  return [
    for (final p in ref.watch(stripeProvider.select((s) => s.payments)))
      if (!p.fullyRefunded && !decisions.containsKey(p.id)) p,
  ];
});
