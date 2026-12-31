import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/saved_address.dart';
import '../../services/client_jobs.dart';
import '../../services/jobs.dart' show formatClock, formatHours;
import '../../services/pricing.dart';
import '../../services/stripe.dart';
import '../../state/providers.dart';
import '../../state/stripe_provider.dart';
import '../../widgets/ledger_table.dart' show money;
import '../../widgets/page_body.dart';
import '../../widgets/payment_fields.dart' show parseAmount, amountText;
import '../clients/client_page.dart' show openClientLink;
import '../clients/client_status.dart';

/// Where the payment link goes in a bill's message until it's made.
const linkToken = '[payment link]';

/// Asks who to bill for [session] and how (text, email or copy), with a
/// Stripe payment link when Stripe is connected; then shows the whole bill
/// to check (who, what it's for, the amount, the message) and only once
/// it's checked makes the link, opens the message ready to send and marks
/// the session billed.
Future<void> showSendBillDialog(
  BuildContext context, {
  required String clientId,
  required ClientJobEntry session,
}) => showDialog<void>(
  context: context,
  builder: (_) => _SendBillDialog(clientId: clientId, session: session),
);

enum BillVia {
  text('Text'),
  email('Email'),
  copy('Copy');

  const BillVia(this.label);
  final String label;
}

/// Who a bill goes to by default: who pays for [session] (picked on the
/// session, else the client's default payer) when they have a phone or
/// email, else the client, else anyone reachable.
ClientContact billRecipient(SavedAddress client, [ClientJobEntry? session]) {
  bool reachable(ClientContact p) => p.phone.isNotEmpty || p.email.isNotEmpty;
  final payer = session == null
      ? client.defaultPayer
      : payerOf(client, session);
  if (reachable(payer)) return payer;
  if (reachable(client.primaryContact)) return client.primaryContact;
  return client.everyone.where(reachable).firstOrNull ?? client.primaryContact;
}

/// How to pay [method] in a bill: "You can pay by Venmo to @handle."
/// ([venmo], [zelle] from Settings), or "" when it isn't known.
String payHowText(
  PreferredPayment? method, {
  String venmo = '',
  String zelle = '',
}) => switch (method) {
  PreferredPayment.venmo =>
    venmo.isEmpty ? 'You can pay by Venmo.' : 'You can pay by Venmo to $venmo.',
  PreferredPayment.zelle =>
    zelle.isEmpty ? 'You can pay by Zelle.' : 'You can pay by Zelle to $zelle.',
  PreferredPayment.check => 'You can pay by check.',
  PreferredPayment.cash => 'You can pay in cash.',
  PreferredPayment.creditCard || null => '',
};

/// The bill's message: amount, session day, and where to pay: the Stripe
/// [link] (or [linkToken] until it's made), else [payHow]. A session
/// still ahead is asked to be paid ahead; a bill for extras says what
/// it's for.
String billMessage({
  required String name,
  required ClientJobEntry session,
  required double? amount,
  String? link,
  String payHow = '',
}) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  final d = session.scheduled?.start ?? session.start;
  final hi = first.isEmpty ? 'Hi' : 'Hi $first';
  final total = amount == null ? '' : ' (${formatDollars(amount)})';
  final charge = session.charge;
  final String bill;
  if (charge != null) {
    bill = charge.sessionKey != null
        ? '$hi, here\'s the bill for the extra time at your organizing '
              'session on ${formatShortDate(charge.date)}$total.'
        : '$hi, here\'s the bill for extra work on '
              '${formatShortDate(charge.date)}: ${charge.description}$total.';
  } else if (session.state == ClientJobState.upcoming) {
    bill =
        '$hi, your organizing session on ${formatShortDate(d)} is booked. '
        'Here\'s the pre-payment$total.';
  } else {
    bill =
        '$hi, here\'s the bill for your organizing session on '
        '${formatShortDate(d)}$total.';
  }
  if (link != null) return '$bill You can pay here: $link';
  return [bill, if (payHow.isNotEmpty) payHow, 'Thank you!'].join(' ');
}

class _SendBillDialog extends ConsumerStatefulWidget {
  const _SendBillDialog({required this.clientId, required this.session});

  final String clientId;
  final ClientJobEntry session;

  @override
  ConsumerState<_SendBillDialog> createState() => _SendBillDialogState();
}

class _SendBillDialogState extends ConsumerState<_SendBillDialog> {
  final _amount = TextEditingController();
  final _message = TextEditingController();
  late ClientContact _to;
  BillVia _via = BillVia.text;

  /// The message was typed in, so it's no longer rewritten.
  bool _edited = false;

  /// Showing the bill to check before it goes; [_checked] once ticked.
  bool _reviewing = false;
  bool _checked = false;
  bool _busy = false;
  String? _error;

  SavedAddress? get _client => ref
      .read(addressesProvider)
      .where((c) => c.id == widget.clientId)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    final client = _client!;
    final billing = billingFor(client, widget.session);
    _amount.text = amountText(
      billing.link?.amount ??
          sessionAmount(
            client,
            widget.session,
            ref.read(settingsProvider).business,
          ),
    );
    _to = billRecipient(client, widget.session);
    _via = _to.phone.isNotEmpty
        ? BillVia.text
        : _to.email.isNotEmpty
        ? BillVia.email
        : BillVia.copy;
    _rewrite();
  }

  @override
  void dispose() {
    _amount.dispose();
    _message.dispose();
    super.dispose();
  }

  bool get _stripe => ref.read(stripeKeyProvider) != null;

  /// How the session is to be paid (picked on it, else the payer's way).
  PreferredPayment? get _method => payMethodOf(_client!, widget.session);

  /// The bill carries a Stripe link: Stripe is connected, and it's paid
  /// by card (or it isn't known how).
  bool get _linked => _stripe && paysByStripe(_client!, widget.session);

  /// How to pay, for a bill without a Stripe link.
  String _payHow() {
    final biz = ref.read(settingsProvider).business;
    return payHowText(_method, venmo: biz.venmoHandle, zelle: biz.zelle);
  }

  /// The link the bill will carry, as it is now (null: not made yet, or
  /// no Stripe).
  String? _currentLink() {
    final link = billingFor(_client!, widget.session).link;
    if (link == null || _linkNeedsReplacing()) return null;
    return withPrefilledEmail(link.url, _to.email);
  }

  bool _linkNeedsReplacing() {
    final link = billingFor(_client!, widget.session).link;
    final amount = parseAmount(_amount.text);
    return link != null &&
        amount != null &&
        (amount - link.amount).abs() >= 0.005;
  }

  void _rewrite() {
    if (_edited) return;
    _message.text = billMessage(
      name: _to.name,
      session: widget.session,
      amount: parseAmount(_amount.text),
      link: _linked ? (_currentLink() ?? linkToken) : null,
      payHow: _payHow(),
    );
  }

  /// Checks the amount and moves on to checking the bill.
  void _review() {
    final amount = parseAmount(_amount.text);
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter the amount.');
      return;
    }
    setState(() {
      _error = null;
      _reviewing = true;
      _checked = false;
    });
  }

  Future<void> _send() async {
    final client = _client;
    if (client == null || !_reviewing || !_checked) return;
    final amount = parseAmount(_amount.text);
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter the amount.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final stripe = ref.read(stripeProvider.notifier);
    var text = _message.text;
    String? url;
    if (_linked) {
      // Make the link (or a new one if the amount changed).
      if (_linkNeedsReplacing()) {
        final error = await stripe.turnOffLink(client.id, widget.session);
        if (error != null) return _fail(error);
      }
      if (billingFor(_client!, widget.session).link == null) {
        final error = await stripe.createLink(
          client.id,
          widget.session,
          amount: amount,
          name: paymentLinkName(widget.session),
        );
        if (error != null) return _fail(error);
      }
      url = withPrefilledEmail(
        billingFor(_client!, widget.session).link!.url,
        _to.email,
      );
      text = text.contains(linkToken)
          ? text.replaceAll(linkToken, url)
          : text.contains(url)
          ? text
          : '$text\n$url';
    } else {
      // Paid another way: a Stripe link sent before is turned off, so it
      // can't be paid as well. Then it's just marked billed.
      if (_stripe && billingFor(client, widget.session).link != null) {
        final error = await stripe.turnOffLink(client.id, widget.session);
        if (error != null) return _fail(error);
      }
      final now = _client!;
      final billing = billingFor(now, widget.session);
      if (billing.status == BillingStatus.needToBill) {
        await ref
            .read(addressesProvider.notifier)
            .replace(
              withBilling(
                now,
                widget.session,
                const SessionBilling(status: BillingStatus.billed),
              ),
            );
      }
    }
    if (!mounted) return;
    final date = formatShortDate(
      widget.session.scheduled?.start ?? widget.session.start,
    );
    switch (_via) {
      case BillVia.text:
        await openClientLink(
          context,
          Uri.parse('sms:${_to.phone}?body=${Uri.encodeComponent(text)}'),
        );
      case BillVia.email:
        await openClientLink(
          context,
          Uri.parse(
            'mailto:${_to.email}'
            '?subject=${Uri.encodeComponent('Bill for your organizing session on $date')}'
            '&body=${Uri.encodeComponent(text)}',
          ),
        );
      case BillVia.copy:
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Bill copied. Paste it to send.')),
          );
        }
    }
    if (mounted) Navigator.pop(context);
  }

  void _fail(String error) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _turnOff() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await ref
        .read(stripeProvider.notifier)
        .turnOffLink(widget.clientId, widget.session);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _rewrite();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final client = ref
        .watch(addressesProvider)
        .where((c) => c.id == widget.clientId)
        .firstOrNull;
    final connected = ref.watch(stripeKeyProvider) != null;
    if (client == null) return const SizedBox.shrink();
    final method = payMethodOf(client, widget.session);
    final stripe = connected && paysByStripe(client, widget.session);
    final billing = billingFor(client, widget.session);
    final link = billing.link;
    final date = formatShortDate(
      widget.session.scheduled?.start ?? widget.session.start,
    );
    if (billing.status == BillingStatus.paid) {
      return AlertDialog(
        title: Text('${client.name} · $date'),
        content: Text(
          'Already paid'
          '${billing.method == null ? '' : ' (${billing.method!.label})'}.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      );
    }
    final people = [client.primaryContact, ...client.contacts];
    final replacing = _linkNeedsReplacing();
    if (_reviewing) {
      return _reviewDialog(
        context,
        client,
        billing,
        stripe,
        replacing,
        method: method,
        connected: connected,
      );
    }

    return AlertDialog(
      title: Text('Send bill · ${client.name} · $date'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _amount,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixText: '\$ ',
                ),
                onChanged: (_) => setState(_rewrite),
              ),
              const SizedBox(height: 4),
              Text(
                key: const Key('billPayHint'),
                !stripe && method != null
                    ? 'Paid by ${method.label}: no Stripe link. '
                          '${_payByHandHint(method)}Change how it\'s paid on '
                          'the session\'s details.'
                    : !stripe
                    ? 'Connect Stripe in Settings to include a payment link '
                          'that marks the session paid by itself.'
                    : link == null
                    ? 'A Stripe payment link (card, Affirm or Klarna) is '
                          'made when you send. When it\'s paid, the session '
                          'is marked paid by itself.'
                    : replacing
                    ? 'A new link for this amount replaces the '
                          '${formatDollars(link.amount)} one sent '
                          '${formatShortDate(link.createdOn)}.'
                    : 'Uses the payment link made '
                          '${formatShortDate(link.createdOn)}. When it\'s '
                          'paid, the session is marked paid by itself.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('To', style: theme.textTheme.titleSmall),
              RadioGroup<String>(
                groupValue: _to.id,
                onChanged: (id) => setState(() {
                  _to = people.firstWhere((p) => p.id == id);
                  if (_via == BillVia.text && _to.phone.isEmpty ||
                      _via == BillVia.email && _to.email.isEmpty) {
                    _via = _to.phone.isNotEmpty
                        ? BillVia.text
                        : _to.email.isNotEmpty
                        ? BillVia.email
                        : BillVia.copy;
                  }
                  _rewrite();
                }),
                child: Column(
                  children: [
                    for (final p in people)
                      RadioListTile<String>(
                        value: p.id,
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          [
                            p.name.isEmpty ? p.email : p.name,
                            if (p.label.isNotEmpty) '(${p.label})',
                          ].join(' '),
                        ),
                        subtitle: Text(
                          [p.phone, p.email]
                              .where((x) => x.isNotEmpty)
                              .join(' · ')
                              .ifEmpty('No phone or email'),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<BillVia>(
                segments: [
                  ButtonSegment(
                    value: BillVia.text,
                    label: const SegmentLabel('Text'),
                    icon: const Icon(Icons.sms_outlined),
                    enabled: _to.phone.isNotEmpty,
                  ),
                  ButtonSegment(
                    value: BillVia.email,
                    label: const SegmentLabel('Email'),
                    icon: const Icon(Icons.email_outlined),
                    enabled: _to.email.isNotEmpty,
                  ),
                  const ButtonSegment(
                    value: BillVia.copy,
                    label: SegmentLabel('Copy'),
                    icon: Icon(Icons.copy),
                  ),
                ],
                selected: {_via},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _via = v.first),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _message,
                enabled: !_busy,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'Message',
                  helperText: stripe && _message.text.contains(linkToken)
                      ? '$linkToken is replaced by the link when you send.'
                      : null,
                  helperMaxLines: 2,
                ),
                onChanged: (_) => _edited = true,
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (link != null && connected)
          TextButton(
            onPressed: _busy ? null : _turnOff,
            child: const Text('Turn off link'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const Key('reviewBill'),
          onPressed: _busy ? null : _review,
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Review bill'),
        ),
      ],
    );
  }

  /// "Venmo handle" or "Zelle email or phone" when the bill is paid that
  /// way and it isn't set in Settings.
  String? _missingHandle(PreferredPayment? method) {
    final biz = ref.read(settingsProvider).business;
    return switch (method) {
      PreferredPayment.venmo when biz.venmo.trim().isEmpty => 'Venmo handle',
      PreferredPayment.zelle when biz.zelle.trim().isEmpty =>
        'Zelle email or phone',
      _ => null,
    };
  }

  /// The bill as it will go, to check before anything is made or sent.
  Widget _reviewDialog(
    BuildContext context,
    SavedAddress client,
    SessionBilling billing,
    bool stripe,
    bool replacing, {
    required PreferredPayment? method,
    required bool connected,
  }) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final amount = parseAmount(_amount.text) ?? 0;
    final session = widget.session;
    final charge = session.charge;
    final price = charge == null
        ? priceOf(client, session, ref.read(settingsProvider).business)
        : null;
    final start = session.scheduled?.start ?? session.start;
    final end = session.scheduled?.end ?? session.end;
    final link = billing.link;
    final message = _message.text;

    Widget line(String what, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              what,
              style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null,
          ),
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    Widget warning(String text, {Key? key}) => Container(
      key: key,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );

    final to = [
      _to.name.isEmpty ? _to.email : _to.name,
      if (_to.label.isNotEmpty) '(${_to.label})',
    ].join(' ');
    final how = switch (_via) {
      BillVia.text => 'By text to ${_to.phone}',
      BillVia.email => 'By email to ${_to.email}',
      BillVia.copy => 'Copied, for you to paste and send',
    };
    final pay = !stripe && method != null
        ? [
            'By ${method.label}, no Stripe link.',
            if (connected && link != null)
              'The ${money(link.amount)} Stripe link sent '
                  '${formatShortDate(link.createdOn)} is turned off, so it '
                  'can\'t be paid as well.',
            'Record the payment on the session when it comes in.',
          ].join(' ')
        : !stripe
        ? 'No payment link: Stripe isn\'t connected.'
        : link == null
        ? 'A new Stripe payment link for ${money(amount)} is made when you '
              'send.'
        : replacing
        ? 'A new Stripe link for ${money(amount)} is made, and the '
              '${money(link.amount)} link sent '
              '${formatShortDate(link.createdOn)} is turned off.'
        : 'The Stripe link made ${formatShortDate(link.createdOn)}, for '
              '${money(link.amount)}.';
    final differs = price != null && (price.total - amount).abs() >= 0.005;

    return AlertDialog(
      title: const Text('Check the bill before sending'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading('To'),
                    Text(to),
                    Text(how, style: muted),
                    heading('For'),
                    Text(client.name),
                    Text(
                      charge != null
                          ? '${charge.description} · ${formatShortDate(charge.date)}'
                          : [
                              'Organizing session · ${formatShortDate(start)}',
                              if (end != null)
                                '${formatClock(start)}–${formatClock(end)}',
                            ].join(' · '),
                      style: muted,
                    ),
                    heading('Amount'),
                    if (price != null) ..._priceLines(price, line),
                    if (charge != null)
                      line(charge.description, money(charge.amount)),
                    const Divider(height: 12),
                    line('Billed', money(amount), bold: true),
                    if (differs)
                      warning(
                        'The amount billed (${money(amount)}) isn\'t what the '
                        'session comes to (${money(price.total)}).',
                        key: const Key('billAmountDiffers'),
                      ),
                    heading('Payment'),
                    Text(pay),
                    if (_missingHandle(method) case final what?)
                      warning(
                        'Your $what isn\'t set in Settings, so the message '
                        'doesn\'t say where to send it.',
                        key: const Key('billNoHandle'),
                      ),
                    heading('Message'),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectableText(
                        message,
                        key: const Key('billMessage'),
                      ),
                    ),
                    if (stripe && message.contains(linkToken))
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '$linkToken becomes the payment link.',
                          style: muted,
                        ),
                      ),
                    if (billing.status == BillingStatus.billed)
                      warning(
                        'This is already marked billed: this sends the bill again.',
                      ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // Always in view, beside Send.
            const Divider(height: 16),
            CheckboxListTile(
              key: const Key('billChecked'),
              value: _checked,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'I\'ve checked who it goes to, the amount and the message.',
              ),
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _checked = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _reviewing = false;
                  _error = null;
                }),
          child: const Text('Back'),
        ),
        FilledButton.icon(
          key: const Key('sendBill'),
          onPressed: _busy || !_checked ? null : _send,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(switch (_via) {
                  BillVia.text => Icons.sms_outlined,
                  BillVia.email => Icons.email_outlined,
                  BillVia.copy => Icons.copy,
                }),
          label: Text(_via == BillVia.copy ? 'Copy bill' : 'Send'),
        ),
      ],
    );
  }

  /// What the session's price is made of, a line each.
  List<Widget> _priceLines(
    SessionPrice p,
    Widget Function(String, String) line,
  ) => [
    line(
      [
        '${formatHours(p.time)} at ${formatDollars(p.hourlyRate)}/hour',
        if (p.people > 1) '× ${p.people} people',
      ].join(' '),
      money(p.base),
    ),
    if (p.surcharge > 0)
      line('Night and weekend surcharge', money(p.surcharge)),
    if (p.travel > 0) line('Travel fee', money(p.travel)),
    for (final x in billingExtras(widget.session))
      line(x.description, money(x.amount)),
  ];
}

/// What a bill paid by [method] needs from Settings, if it's missing.
String _payByHandHint(PreferredPayment method) => switch (method) {
  PreferredPayment.venmo || PreferredPayment.zelle =>
    'The message says where to send it (from Settings). ',
  _ => '',
};

/// The extra expenses on [session], billed with it.
List<SessionExtra> billingExtras(ClientJobEntry session) =>
    session.edit?.extras ?? const [];

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
