import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/place.dart';
import '../../models/saved_address.dart';
import '../../state/main_tab.dart';
import '../../state/providers.dart';
import '../../state/team_provider.dart';
import '../../widgets/address_search_field.dart';
import '../../widgets/client_dialog.dart' show looksLikeEmail;
import '../../widgets/page_body.dart';
import '../../services/client_jobs.dart';
import '../../services/club.dart' show clockTime, longDay;
import '../../services/pricing.dart' show travelFee;
import '../../services/client_list.dart' show clientNamed, nameTakenMessage;
import '../../services/people_match.dart' show emailOwner, emailTakenMessage;
import '../../services/policy_forms.dart' show PolicyChoices, PolicyProgress;
import '../../state/money_provider.dart';
import '../../state/policy_forms_provider.dart';
import '../payments/send_bill_dialog.dart';
import '../payments/session_details_page.dart' show openSessionDetails;
import '../payments/session_tables.dart';
import '../sessions/add_session_dialog.dart';
import '../sessions/extra_bill_dialog.dart';
import '../policy_forms/policy_forms_page.dart';
import '../../services/jobs.dart' show formatHours;
import 'client_status.dart';
import '../../widgets/refresh_all_button.dart';
import '../../services/open_link.dart';

/// Opens [uri] in whatever app handles it, or says nothing can.
Future<void> openClientLink(BuildContext context, Uri uri) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await openLink(uri);
  } catch (_) {}
  if (!opened) {
    messenger.showSnackBar(
      const SnackBar(content: Text('No app on this device can open that.')),
    );
  }
}

const _uuid = Uuid();

/// How to reach someone.
enum ReachBy {
  call('Call', Icons.phone),
  text('Text', Icons.sms_outlined),
  email('Email', Icons.email_outlined);

  const ReachBy(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// The client's contacts who can be reached [by] (with a phone number, or
/// an email address).
List<ClientContact> reachable(SavedAddress client, ReachBy by) => [
  for (final p in client.everyone)
    if ((by == ReachBy.email ? p.email : p.phone).trim().isNotEmpty) p,
];

Uri reachUri(ClientContact p, ReachBy by) => switch (by) {
  ReachBy.call => Uri(scheme: 'tel', path: p.phone.trim()),
  ReachBy.text => Uri(scheme: 'sms', path: p.phone.trim()),
  ReachBy.email => Uri(scheme: 'mailto', path: p.email.trim()),
};

/// Calls, texts or emails one of [client]'s contacts, always asking which
/// (even with only one, so the number or address is seen first).
Future<void> reachClient(
  BuildContext context,
  SavedAddress client,
  ReachBy by,
) async {
  final people = reachable(client, by);
  if (people.isEmpty) return;
  final p = await _choose<ClientContact>(
    context,
    title: '${by.label} who?',
    options: [
      for (final p in people)
        (
          value: p,
          icon: by.icon,
          title: p.label.isEmpty ? p.name : '${p.name} · ${p.label}',
          subtitle: by == ReachBy.email ? p.email : p.phone,
        ),
    ],
  );
  if (p == null || !context.mounted) return;
  await openClientLink(context, reachUri(p, by));
}

/// Directions to one of [client]'s addresses, always asking which.
Future<void> directionsToClient(
  BuildContext context,
  SavedAddress client,
) async {
  final all = client.allAddresses;
  final l = await _choose<ClientLocation>(
    context,
    title: 'Directions to which address?',
    options: [
      for (final l in all)
        (
          value: l,
          icon: Icons.directions_outlined,
          title: addressTitle(l),
          subtitle: l.address,
        ),
    ],
  );
  if (l == null || !context.mounted) return;
  await openClientLink(context, directionsUri(l.address, l.placeId));
}

/// A list to pick one of [options] from, sliding up from the bottom.
Future<T?> _choose<T>(
  BuildContext context, {
  required String title,
  required List<({T value, IconData icon, String title, String subtitle})>
  options,
}) => showModalBottomSheet<T>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        for (final o in options)
          ListTile(
            leading: Icon(o.icon),
            title: Text(o.title),
            subtitle: Text(o.subtitle),
            onTap: () => Navigator.pop(context, o.value),
          ),
      ],
    ),
  ),
);

/// Directions to [address]. On Android this offers every navigation app
/// (Google Maps, Waze, …); elsewhere it opens Google Maps in the browser.
Uri directionsUri(String address, String? placeId) {
  if (!kIsWeb && Platform.isAndroid) {
    return Uri.parse('geo:0,0?q=${Uri.encodeComponent(address)}');
  }
  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': address,
    'destination_place_id': ?placeId,
  });
}

/// Suggested names for a client's other addresses.
const locationLabelSuggestions = [
  'Home',
  'Second home',
  'Vacation home',
  'Storage unit',
  'Office',
];

String clientInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}

/// The client sidebar: a strip of initials, sliding out to names.
const _railWidth = 64.0;
const _railOpenWidth = 264.0;

/// One client's page: how to reach them, their details (tap any to edit),
/// notes and sessions. The other clients are a tap away in the slim
/// sidebar on the left, which slides out on hover (or its button).
class ClientPage extends ConsumerStatefulWidget {
  const ClientPage({super.key, required this.clientId});

  final String clientId;

  @override
  ConsumerState<ClientPage> createState() => _ClientPageState();
}

class _ClientPageState extends ConsumerState<ClientPage> {
  late String _id = widget.clientId;
  final _scaffold = GlobalKey<ScaffoldState>();

  /// Kept so a save still lands after the page closes (e.g. notes typed
  /// just before going back).
  late final ProviderContainer _container = ProviderScope.containerOf(
    context,
    listen: false,
  );

  /// Saves a change to client [id], applied to its latest version (so a
  /// change synced from the other device meanwhile isn't undone).
  Future<void> _change(
    String id,
    SavedAddress Function(SavedAddress c) edit,
  ) async {
    final latest = _container
        .read(addressesProvider)
        .where((c) => c.id == id)
        .firstOrNull;
    if (latest == null) return;
    await _container.read(addressesProvider.notifier).replace(edit(latest));
  }

  void _pick(String id) {
    if (id != _id) setState(() => _id = id);
  }

  /// Back to the list of all clients: off this page (wherever it was
  /// opened from), onto the Clients tab.
  void _allClients() {
    Navigator.of(context).popUntil((r) => r.isFirst);
    ref.read(mainTabRequestProvider.notifier).open(clientsTab);
  }

  Future<void> _delete(SavedAddress c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${c.name}"?'),
        content: const Text('Trips already logged to this client are kept.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).pop();
    await ref.read(addressesProvider.notifier).remove(c.id);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(addressesProvider);
    final client = all.where((c) => c.id == _id).firstOrNull;

    final Widget content = client == null
        // Deleted (possibly on the other device) while open.
        ? const Padding(
            padding: EdgeInsets.all(24),
            child: Text('This client was deleted.'),
          )
        : _ClientDetails(
            key: ValueKey(client.id),
            client: client,
            change: (edit) => _change(client.id, edit),
          );

    return Scaffold(
      key: _scaffold,
      appBar: AppBar(
        title: Text(client?.name ?? ''),
        actions: [
          if (client != null)
            IconButton(
              tooltip: 'Delete client',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(client),
            ),
          const RefreshAllButton(),
        ],
      ),
      // Like Billing's: book a session for this client.
      floatingActionButton:
          client == null || client.status == ClientStatus.archived
          ? null
          : FloatingActionButton.extended(
              onPressed: () =>
                  showAddSessionDialog(context, clientId: client.id),
              icon: const Icon(Icons.event_available_outlined),
              label: const Text('Add session'),
            ),
      // The page keeps its place; the sidebar slides out over it.
      body: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: _railWidth),
            child: content,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: _ClientSidebar(
              clients: all,
              currentId: _id,
              onPick: _pick,
              onAllClients: _allClients,
            ),
          ),
        ],
      ),
    );
  }
}

/// Every current client (and the open one, even if archived), by name:
/// a slim strip of initials that slides out (over the page) to show names
/// on hover, or with its button on a touch screen.
class _ClientSidebar extends StatefulWidget {
  const _ClientSidebar({
    required this.clients,
    required this.currentId,
    required this.onPick,
    required this.onAllClients,
  });

  final List<SavedAddress> clients;
  final String currentId;
  final void Function(String id) onPick;

  /// Back to the list of all clients.
  final VoidCallback onAllClients;

  @override
  State<_ClientSidebar> createState() => _ClientSidebarState();
}

class _ClientSidebarState extends State<_ClientSidebar> {
  bool _open = false;

  void _set(bool open) {
    if (open != _open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shown = [
      for (final c in widget.clients)
        if (c.status != ClientStatus.archived || c.id == widget.currentId) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    Widget avatar(SavedAddress c) => CircleAvatar(
      radius: 16,
      backgroundColor: statusColors(c.status, scheme).bg,
      foregroundColor: statusColors(c.status, scheme).fg,
      child: Text(clientInitials(c.name), style: theme.textTheme.labelMedium),
    );

    return MouseRegion(
      onEnter: (_) => _set(true),
      onExit: (_) => _set(false),
      child: TapRegion(
        onTapOutside: (_) => _set(false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          width: _open ? _railOpenWidth : _railWidth,
          decoration: BoxDecoration(
            boxShadow: _open
                ? [
                    BoxShadow(
                      color: scheme.shadow.withValues(alpha: 0.18),
                      blurRadius: 12,
                      offset: const Offset(2, 0),
                    ),
                  ]
                : null,
          ),
          // A Material (not a colored box) so the highlight on the open
          // client shows.
          child: Material(
            color: scheme.surfaceContainerLow,
            shape: Border(right: BorderSide(color: scheme.outlineVariant)),
            clipBehavior: Clip.hardEdge,
            child: LayoutBuilder(
              builder: (context, box) {
                // Names only once there's room (also while sliding).
                final names = box.maxWidth > 160;
                return ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    // First of all: back to everyone.
                    names
                        ? ListTile(
                            key: const Key('allClients'),
                            dense: true,
                            shape: const StadiumBorder(),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                            ),
                            leading: Icon(
                              Icons.arrow_back,
                              color: scheme.primary,
                            ),
                            title: Text(
                              'All clients',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: scheme.primary,
                              ),
                            ),
                            onTap: widget.onAllClients,
                          )
                        : SizedBox(
                            width: _railWidth - 1,
                            child: IconButton(
                              key: const Key('allClients'),
                              tooltip: 'All clients',
                              icon: Icon(
                                Icons.arrow_back,
                                color: scheme.primary,
                              ),
                              onPressed: widget.onAllClients,
                            ),
                          ),
                    const Divider(height: 8, indent: 8, endIndent: 8),
                    Row(
                      children: [
                        SizedBox(
                          // Inside the 1-pixel border.
                          width: _railWidth - 1,
                          child: IconButton(
                            tooltip: _open ? 'Hide clients' : 'Show clients',
                            icon: Icon(_open ? Icons.menu_open : Icons.menu),
                            onPressed: () => _set(!_open),
                          ),
                        ),
                        if (names)
                          Text(
                            'Clients',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                      ],
                    ),
                    for (final c in shown)
                      names
                          ? ListTile(
                              dense: true,
                              selected: c.id == widget.currentId,
                              selectedTileColor: scheme.secondaryContainer,
                              shape: const StadiumBorder(),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              leading: avatar(c),
                              title: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                c.status.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () {
                                widget.onPick(c.id);
                                _set(false);
                              },
                            )
                          : Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Tooltip(
                                message: c.name,
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () => widget.onPick(c.id),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: c.id == widget.currentId
                                          ? scheme.secondaryContainer
                                          : null,
                                    ),
                                    child: Center(child: avatar(c)),
                                  ),
                                ),
                              ),
                            ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The page itself for one client.
class _ClientDetails extends ConsumerWidget {
  const _ClientDetails({super.key, required this.client, required this.change});

  final SavedAddress client;
  final Future<void> Function(SavedAddress Function(SavedAddress c) edit)
  change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = client;
    final now = ref.read(clockProvider)();
    // This client's sessions and bills for extras, priced as on Billing.
    final sessions = [
      for (final r in ref.watch(allSessionsProvider))
        if (r.client.id == c.id) r,
    ];

    Future<void> save(SavedAddress Function(SavedAddress c) edit) =>
        change(edit);
    Future<void> saveAddresses(
      List<ClientLocation> Function(List<ClientLocation> current) edit,
    ) => change((x) => x.withAddresses(edit(x.allAddresses)));
    // Who needs to sign may have changed: they might be signed now.
    Future<void> recheckPolicies() =>
        ref.read(policySignaturesProvider.notifier).recheck(c.id);
    Future<void> saveContacts(
      List<ClientContact> Function(List<ClientContact> current) edit,
    ) async {
      await change((x) => x.copyWith(contacts: edit(x.contacts)));
      await recheckPolicies();
    }

    final progress = ref.watch(policyProgressProvider(c.id));
    String? policyNote(String? who) {
      if (!progress.required.contains(who)) return null;
      final sig = progress.signatures
          .where((s) => s.contactId == who)
          .firstOrNull;
      return sig == null
          ? 'Needs to sign policies'
          : 'Signed policies ${formatShortDate(sig.sig.at.toLocal())}';
    }

    final signed = c.policiesSignedOn != null;
    final policyDoc = [
      _SectionTitle('Policy doc'),
      _PolicyDocCard(
        client: c,
        today: now,
        progress: progress,
        onSave: (u) => save((_) => u),
      ),
    ];
    final addresses = c.allAddresses;

    return PageListView(
      // Room at the bottom for the Add session button.
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        _Header(
          key: ValueKey('header-${c.id}'),
          client: c,
          onStatus: (next) => save((x) => withStatus(x, next, now)),
          nameError: (name) => switch (clientNamed(
            ref.read(addressesProvider),
            name,
            exceptId: c.id,
          )) {
            final other? => nameTakenMessage(other),
            null => null,
          },
          // The main contact keeps their name (the client is a label).
          onRename: (name) =>
              save((x) => x.copyWith(name: name, contactName: x.primaryName)),
        ),
        const SizedBox(height: 16),
        _ContactButtons(client: c),
        if (consultationToShow(c) case final at?) ...[
          const SizedBox(height: 16),
          _ConsultationCard(at: at, now: now),
        ],
        if (!signed) ...[const SizedBox(height: 24), ...policyDoc],
        const SizedBox(height: 24),
        _SectionTitle('Notes'),
        NotesField(
          initial: c.notes,
          onSave: (v) => save((x) => x.copyWith(notes: v)),
        ),
        const SizedBox(height: 24),
        _SectionTitle('Contacts'),
        Card.outlined(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              // The client themself, then anyone else.
              ContactRow(
                clientId: c.id,
                key: ValueKey('contact-primary-${c.id}'),
                contact: c.primaryContact,
                policyNote: policyNote(null),
                policySays: progress.choicesOf(null),
                onSave: (updated) async {
                  await save(
                    (x) => x.copyWith(
                      contactName: updated.name,
                      phone: updated.phone,
                      email: updated.email,
                      contactLabel: updated.label,
                      primarySigns: updated.signsPolicies,
                      primaryPays: updated.pays,
                      primaryPayment: updated.payment,
                      clearPrimaryPayment: updated.payment == null,
                      primaryTaxReceipt: updated.taxReceipt,
                      clearPrimaryTaxReceipt: updated.taxReceipt == null,
                      primaryPhotos: updated.photos,
                      clearPrimaryPhotos: updated.photos == null,
                    ),
                  );
                  await recheckPolicies();
                },
              ),
              for (final p in c.contacts) ...[
                const Divider(height: 1),
                ContactRow(
                  clientId: c.id,
                  key: ValueKey('contact-${p.id}'),
                  contact: p,
                  policySays: progress.choicesOf(p.id),
                  policyNote: policyNote(p.id),
                  onSave: (updated) => saveContacts(
                    (all) => [for (final x in all) x.id == p.id ? updated : x],
                  ),
                  onRemove: () => saveContacts(
                    (all) => [
                      for (final x in all)
                        if (x.id != p.id) x,
                    ],
                  ),
                ),
              ],
              const Divider(height: 1),
              AddContact(
                clientId: c.id,
                key: ValueKey('add-contact-${c.id}'),
                onAdd: (p) => saveContacts((all) => [...all, p]),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _SectionTitle('Rate'),
        Card.outlined(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: _EditableText(
            key: ValueKey('rate-${c.id}'),
            label: 'Hourly rate',
            icon: Icons.attach_money,
            value: rateText(c.hourlyRate),
            display: (v) => '${formatDollars(c.hourlyRate)} per hour',
            prefixText: '\$ ',
            suffixText: '/ hour',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$]')),
            ],
            validate: (v) => parseRate(v) == null ? 'Enter an amount' : null,
            onSave: (v) => save((x) => x.copyWith(hourlyRate: parseRate(v))),
          ),
        ),
        const SizedBox(height: 8),
        _TravelFeeCard(
          client: c,
          onCharge: (on) => save((x) => x.copyWith(noTravelFee: !on)),
        ),
        const SizedBox(height: 24),
        _SectionTitle('Addresses'),
        Card.outlined(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, l) in addresses.indexed) ...[
                if (i > 0) const Divider(height: 1),
                LocationRow(
                  key: ValueKey('location-${c.id}-${l.id}'),
                  location: l,
                  onSave: (updated) => saveAddresses(
                    (all) => [for (final x in all) x.id == l.id ? updated : x],
                  ),
                  // A client always keeps at least one address.
                  onRemove: addresses.length < 2
                      ? null
                      : () => saveAddresses(
                          (all) => [
                            for (final x in all)
                              if (x.id != l.id) x,
                          ],
                        ),
                ),
              ],
              const Divider(height: 1),
              AddLocation(
                key: ValueKey('add-location-${c.id}'),
                onAdd: (label, place, large) => saveAddresses(
                  (all) => [
                    ...all,
                    ClientLocation(
                      id: _uuid.v4(),
                      label: label,
                      address: place.address,
                      placeId: place.placeId,
                      lat: place.lat,
                      lng: place.lng,
                      large: large,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _JobsSection(client: c, rows: sessions, now: now),
        if (signed) ...[const SizedBox(height: 24), ...policyDoc],
      ],
    );
  }
}

final _phoneChars = FilteringTextInputFormatter.allow(RegExp(r'[0-9+()\-. x]'));

String? _checkEmail(String v) =>
    v.isNotEmpty && !looksLikeEmail(v) ? 'Check the email address' : null;

/// [c] moved to status [next]. Finishing the consultation records its day
/// (today). Changing the status never asks for a date; the signed date
/// lives in the Policy doc section.
SavedAddress withStatus(SavedAddress c, ClientStatus next, DateTime today) {
  final consultationDone =
      (c.status == ClientStatus.consultation ||
          c.status == ClientStatus.consultationScheduled) &&
      next == ClientStatus.policyDoc &&
      c.consultationOn == null;
  // The day it was booked for, if that's passed; else today.
  final booked = c.consultationAt;
  final day = booked != null && !booked.isAfter(today) ? booked : today;
  return c.copyWith(
    status: next,
    consultationOn: consultationDone
        ? DateTime(day.year, day.month, day.day)
        : null,
  );
}

/// When [c]'s consultation is booked for, while they're still waiting on
/// it (status Pending consultation or Consultation scheduled); else null.
DateTime? consultationToShow(SavedAddress c) =>
    c.status == ClientStatus.consultation ||
        c.status == ClientStatus.consultationScheduled
    ? c.consultationAt
    : null;

/// "Today", "Tomorrow" or "Thursday, January 7, 2027" for [at], seen [now].
String consultationDay(DateTime at, DateTime now) {
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(now.year, now.month, now.day);
  final days = day.difference(today).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  return '${longDay(at)}, ${at.year}';
}

/// The booked consultation: its day and time (or that it's passed, so
/// the status can move on).
class _ConsultationCard extends StatelessWidget {
  const _ConsultationCard({required this.at, required this.now});

  final DateTime at;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final passed = at.isBefore(now);
    final when = '${consultationDay(at, now)} · ${clockTime(at)}';
    return Card.filled(
      key: const Key('consultationCard'),
      margin: EdgeInsets.zero,
      color: passed ? scheme.surfaceContainerHighest : scheme.primaryContainer,
      child: ListTile(
        leading: Icon(
          Icons.event_available_outlined,
          color: passed ? scheme.onSurfaceVariant : scheme.onPrimaryContainer,
        ),
        title: Text(
          passed ? 'Consultation was $when' : 'Consultation $when',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: passed ? null : scheme.onPrimaryContainer,
          ),
        ),
        subtitle: Text(
          passed
              ? 'Change the status once it\'s done.'
              : 'Booked on the calendar.',
          style: TextStyle(color: passed ? null : scheme.onPrimaryContainer),
        ),
      ),
    );
  }
}

/// Avatar, name (with a pencil to rename) and the status menu.
class _Header extends StatefulWidget {
  const _Header({
    super.key,
    required this.client,
    required this.onStatus,
    required this.onRename,
    required this.nameError,
  });
  final SavedAddress client;
  final void Function(ClientStatus next) onStatus;
  final Future<void> Function(String name) onRename;

  /// Why [name] can't be used (another client has it), or null.
  final String? Function(String name) nameError;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  final _name = TextEditingController();
  bool _editing = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _start() => setState(() {
    _name.text = widget.client.name;
    _name.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _name.text.length,
    );
    _editing = true;
    _error = null;
  });

  Future<void> _submit() async {
    final v = _name.text.trim();
    if (v.isEmpty) return;
    final error = widget.nameError(v);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _editing = false);
    if (v != widget.client.name) await widget.onRename(v);
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = client.status;
    final Widget name = _editing
        ? CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  setState(() => _editing = false),
            },
            child: TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: theme.textTheme.titleLarge,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: 'Client name',
                isDense: true,
                errorText: _error,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Cancel',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _editing = false),
                    ),
                    IconButton(
                      tooltip: 'Save name',
                      icon: Icon(Icons.check, color: scheme.primary),
                      onPressed: _submit,
                    ),
                  ],
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
          )
        : InkWell(
            onTap: _start,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    client.name,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Edit name',
                  child: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
    // Smaller on a phone, leaving the name more room.
    final narrow = isNarrow(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CircleAvatar(
          radius: narrow ? 24 : 32,
          backgroundColor: client.isVerified
              ? scheme.primaryContainer
              : scheme.errorContainer,
          child: client.isVerified
              ? Text(
                  clientInitials(client.name),
                  style:
                      (narrow
                              ? theme.textTheme.titleMedium
                              : theme.textTheme.titleLarge)
                          ?.copyWith(color: scheme.onPrimaryContainer),
                )
              : Icon(
                  Icons.warning_amber,
                  size: narrow ? 24 : 30,
                  color: scheme.error,
                ),
        ),
        SizedBox(width: narrow ? 12 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              const SizedBox(height: 6),
              PopupMenuButton<ClientStatus>(
                tooltip: 'Change status',
                onSelected: widget.onStatus,
                itemBuilder: (_) => [
                  for (final s in ClientStatus.values)
                    PopupMenuItem(
                      value: s,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(statusIcon(s)),
                        title: Text(s.label),
                        trailing: s == status ? const Icon(Icons.check) : null,
                      ),
                    ),
                ],
                child: ClientStatusBadge(client: client, dropdown: true),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Call, text, email and directions. Buttons for missing details are
/// greyed out.
class _ContactButtons extends StatelessWidget {
  const _ContactButtons({required this.client});
  final SavedAddress client;

  @override
  Widget build(BuildContext context) {
    final c = client;
    Widget button(
      IconData icon,
      String label,
      Uri? uri, {
      VoidCallback? onPressed,
    }) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: FilledButton.tonal(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed:
              onPressed ??
              (uri == null ? null : () => openClientLink(context, uri)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon),
              const SizedBox(height: 4),
              // Shrinks a little on a phone rather than cutting it off.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, softWrap: false),
              ),
            ],
          ),
        ),
      ),
    );
    return Row(
      children: [
        // With several contacts or addresses, each asks which.
        for (final by in ReachBy.values)
          button(
            by.icon,
            by.label,
            null,
            onPressed: reachable(c, by).isEmpty
                ? null
                : () => reachClient(context, c, by),
          ),
        button(
          Icons.directions_outlined,
          'Directions',
          null,
          onPressed: () => directionsToClient(context, c),
        ),
      ],
    );
  }
}

/// Notes (about a client, or a lead), saved as you type.
class NotesField extends StatefulWidget {
  const NotesField({
    super.key,
    required this.initial,
    required this.onSave,
    this.hint =
        'Anything to remember: preferences, access, what they\'re keeping…',
    this.minLines = 4,
  });

  final String initial;
  final Future<void> Function(String notes) onSave;
  final String hint;
  final int minLines;

  @override
  State<NotesField> createState() => _NotesFieldState();
}

class _NotesFieldState extends State<NotesField> {
  late final _controller = TextEditingController(text: widget.initial);
  final _focus = FocusNode();
  Timer? _pending;
  late String _saved = widget.initial;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _saveNow();
    });
  }

  @override
  void didUpdateWidget(NotesField old) {
    super.didUpdateWidget(old);
    // Changed on the other device: show it, unless typing here.
    if (!_focus.hasFocus &&
        widget.initial != _saved &&
        widget.initial != _controller.text) {
      _controller.text = widget.initial;
      _saved = widget.initial;
    }
  }

  void _saveNow() {
    _pending?.cancel();
    _pending = null;
    final text = _controller.text.trimRight();
    if (text == _saved) return;
    _saved = text;
    widget.onSave(text);
  }

  @override
  void dispose() {
    _saveNow();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    minLines: widget.minLines,
    maxLines: 12,
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(
      hintText: widget.hint,
      border: const OutlineInputBorder(),
      helperText: 'Saved as you type',
    ),
    onChanged: (_) {
      _pending?.cancel();
      _pending = Timer(const Duration(milliseconds: 800), _saveNow);
    },
  );
}

/// Whether (and when) the client signed the policies: the policies forms
/// they (and whoever pays) filled in, and what's still missing. Marking it
/// signed makes the client active; marking it not signed puts an active
/// client back to waiting on the policy doc. Archived clients stay
/// archived.
class _PolicyDocCard extends StatelessWidget {
  const _PolicyDocCard({
    required this.client,
    required this.today,
    required this.progress,
    required this.onSave,
  });

  final SavedAddress client;

  /// The policies forms matched to this client.
  final PolicyProgress progress;
  final DateTime today;
  final Future<void> Function(SavedAddress updated) onSave;

  bool get _archived => client.status == ClientStatus.archived;

  Future<void> _pickSignedDay(BuildContext context) async {
    final day = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      helpText: 'Policies signed on',
      initialDate: client.policiesSignedOn ?? day,
      firstDate: DateTime(2000),
      lastDate: day,
    );
    if (picked == null) return;
    await onSave(
      client.copyWith(
        policiesSignedOn: DateTime(picked.year, picked.month, picked.day),
        status: _archived ? null : ClientStatus.active,
      ),
    );
  }

  Future<void> _unsign() => onSave(
    client.copyWith(
      clearPoliciesSigned: true,
      status: client.status == ClientStatus.active
          ? ClientStatus.policyDoc
          : null,
    ),
  );

  /// What's still missing, if anything: a form from each person who needs
  /// to sign, and one agreeing to pay.
  String? get _waitingOn {
    if (progress.signatures.isEmpty) return null;
    final parts = [
      for (final m in progress.missing) signerName(client, m),
      if (!progress.paymentSigned) 'someone agreeing to pay',
    ];
    if (parts.isEmpty) return null;
    return parts.length == 1
        ? parts.single
        : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  }

  /// Who needs to sign, before anyone has.
  String get _whoSigns {
    final names = [for (final r in progress.required) signerName(client, r)];
    return names.isEmpty
        ? 'Nobody is marked as needing to sign (see Contacts)'
        : 'To sign: ${names.join(', ')}';
  }

  /// One line per form signed: who, which form, when. Tapping opens the
  /// answers.
  List<Widget> _signatures(BuildContext context) => [
    for (final s in progress.signatures)
      ListTile(
        dense: true,
        contentPadding: const EdgeInsets.only(left: 72, right: 16),
        leading: Icon(
          s.sig.includesPayment
              ? Icons.request_quote_outlined
              : Icons.how_to_reg,
          size: 20,
        ),
        title: Text(signerName(client, s.contactId)),
        subtitle: Text(
          '${formLabel(s.sig)} · ${formatShortDate(s.sig.at.toLocal())}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showSignatureAnswers(context, s.sig),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final signed = client.policiesSignedOn;
    if (signed == null) {
      final waiting = _waitingOn;
      return Card.outlined(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.edit_document),
              title: Text(
                waiting == null ? 'Not signed yet' : 'Waiting on $waiting',
              ),
              subtitle: Text(
                [
                  if (client.consultationOn != null)
                    'Consultation ${formatShortDate(client.consultationOn!)}',
                  if (progress.signatures.isEmpty) _whoSigns,
                  _archived
                      ? 'Signing won\'t change the archived status.'
                      : 'Marked signed when the policies form is in.',
                ].join(' · '),
              ),
              trailing: FilledButton(
                onPressed: () => _pickSignedDay(context),
                child: const Text('Mark signed'),
              ),
            ),
            ..._signatures(context),
          ],
        ),
      );
    }
    final rate = progress.rate;
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            onTap: () => _pickSignedDay(context),
            leading: Icon(Icons.verified_outlined, color: scheme.primary),
            title: Text('Signed ${formatShortDate(signed)}'),
            subtitle: Text(
              progress.signatures.isEmpty
                  ? 'Tap to change the date'
                  : rate == null
                  ? 'Signed with the policies form'
                  : 'Agreed to ${hourlyRateText(rate)}',
            ),
            trailing: PopupMenuButton<String>(
              tooltip: 'Policy doc options',
              onSelected: (choice) {
                if (choice == 'date') _pickSignedDay(context);
                if (choice == 'unsign') _unsign();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'date', child: Text('Change signed date')),
                PopupMenuItem(
                  value: 'unsign',
                  child: Text('Mark as not signed'),
                ),
              ],
            ),
          ),
          ..._signatures(context),
        ],
      ),
    );
  }
}

/// How far the client is from where travel fees are measured, and their
/// travel fee per session (which can be turned off for them).
class _TravelFeeCard extends ConsumerWidget {
  const _TravelFeeCard({required this.client, required this.onCharge});

  final SavedAddress client;
  final Future<void> Function(bool on) onCharge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final biz = ref.watch(settingsProvider.select((s) => s.business));
    // Drives measured from an earlier business address don't count.
    TravelMeasure? current(TravelMeasure? t) =>
        t != null && t.from == biz.travelFrom ? t : null;
    final t = current(client.travel);
    const from = 'the business';
    final far = t != null && t.extraMinutes > 0;
    final fee = far ? travelFee(t.extraMinutes, client.hourlyRate) : 0.0;
    String drive(TravelMeasure t) => t.backMinutes == null
        ? '${t.minutes} min'
        : '${t.minutes} min there, ${t.backMinutes} back';
    final String title;
    final String subtitle;
    if (!biz.travelOn) {
      title = 'No travel fees';
      subtitle = 'Travel fees are turned off in Settings.';
    } else if (biz.address == null) {
      title = 'Travel fee not worked out';
      subtitle =
          'Set the business address in Settings: drives are measured '
          'from it.';
    } else if (t == null) {
      title = 'Drive from $from not measured yet';
      subtitle =
          'Measured with Google Maps when the app starts or the address '
          'changes. Needs the API key in Settings.';
    } else if (!far) {
      title = '${drive(t)} from $from';
      subtitle =
          'Within ${biz.freeDriveMinutes} minutes each way on average: '
          'no travel fee.';
    } else {
      title = '${drive(t)} from $from · ${t.extraMinutes} min charged';
      subtitle = client.noTravelFee
          ? 'No travel fee for this client.'
          : '${formatDollars(fee)} travel fee per session: the average '
                'drive less ${biz.freeDriveMinutes} minutes, each way, at '
                'the hourly rate.';
    }
    // The other addresses' drives: a session going to several is charged
    // on the farthest.
    final others = [
      if (biz.travelOn && biz.address != null)
        for (final l in client.locations)
          switch (current(client.travelTo(l))) {
            null => '${l.label}: not measured yet',
            final lt when lt.extraMinutes <= 0 =>
              '${l.label}: ${drive(lt)}, no travel fee',
            final lt =>
              '${l.label}: ${drive(lt)} · ${lt.extraMinutes} min charged · '
                  '${formatDollars(travelFee(lt.extraMinutes, client.hourlyRate))}',
          },
    ];
    final fullSubtitle = others.isEmpty
        ? subtitle
        : [
            subtitle,
            ...others,
            'A session going to more than one address is charged for the '
                'farthest.',
          ].join('\n');
    final canTurnOff = far && biz.travelOn;
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: canTurnOff && isNarrow(context)
          // On a phone the switch goes under the text, which keeps the
          // width.
          ? ListTile(
              leading: const Icon(Icons.directions_car_outlined),
              title: Text(title),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(fullSubtitle),
                  Row(
                    children: [
                      const Expanded(child: Text('Charge the travel fee')),
                      Switch(value: !client.noTravelFee, onChanged: onCharge),
                    ],
                  ),
                ],
              ),
              onTap: () => onCharge(client.noTravelFee),
            )
          : canTurnOff
          ? SwitchListTile(
              secondary: const Icon(Icons.directions_car_outlined),
              title: Text(title),
              subtitle: Text(fullSubtitle),
              value: !client.noTravelFee,
              onChanged: onCharge,
            )
          : ListTile(
              leading: const Icon(Icons.directions_car_outlined),
              title: Text(title),
              subtitle: Text(fullSubtitle),
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

/// A detail shown as text; tap it (or the pencil) to edit it in place.
class _EditableText extends StatefulWidget {
  const _EditableText({
    super.key,
    required this.label,
    required this.icon,
    required this.value,
    required this.onSave,
    this.validate,
    this.keyboardType,
    this.inputFormatters,
    this.display,
    this.prefixText,
    this.suffixText,
  });

  final String label;
  final IconData icon;
  final String value;
  final String? Function(String value)? validate;
  final Future<void> Function(String value) onSave;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  /// How [value] reads when not editing (default: as is).
  final String Function(String value)? display;
  final String? prefixText;
  final String? suffixText;

  @override
  State<_EditableText> createState() => _EditableTextState();
}

class _EditableTextState extends State<_EditableText> {
  final _controller = TextEditingController();
  bool _editing = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _start() => setState(() {
    _controller.text = widget.value;
    _controller.selection = TextSelection.collapsed(
      offset: widget.value.length,
    );
    _error = null;
    _editing = true;
  });

  void _cancel() => setState(() => _editing = false);

  Future<void> _submit() async {
    final v = _controller.text.trim();
    final error = widget.validate?.call(v);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _editing = false);
    if (v != widget.value) await widget.onSave(v);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_editing) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
          child: TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: widget.keyboardType,
            inputFormatters: widget.inputFormatters,
            autocorrect: widget.keyboardType != TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: widget.label,
              prefixIcon: Icon(widget.icon),
              prefixText: widget.prefixText,
              suffixText: widget.suffixText,
              errorText: _error,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.close),
                    onPressed: _cancel,
                  ),
                  IconButton(
                    tooltip: 'Save ${widget.label.toLowerCase()}',
                    icon: Icon(Icons.check, color: scheme.primary),
                    onPressed: _submit,
                  ),
                ],
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
        ),
      );
    }
    final empty = widget.value.isEmpty;
    return ListTile(
      onTap: _start,
      leading: Icon(widget.icon),
      title: Text(
        empty ? '' : widget.display?.call(widget.value) ?? widget.value,
        style: empty ? TextStyle(color: scheme.onSurfaceVariant) : null,
      ),
      subtitle: Text(widget.label),
      trailing: IconButton(
        tooltip: 'Edit ${widget.label.toLowerCase()}',
        icon: const Icon(Icons.edit_outlined),
        onPressed: _start,
      ),
    );
  }
}

/// Someone to reach about the client (the client themself first), with
/// their label and call and email buttons. Tap the row to edit them, or
/// remove them ([onRemove] is null for the client themself).
class ContactRow extends StatefulWidget {
  const ContactRow({
    super.key,
    required this.clientId,
    required this.contact,
    required this.onSave,
    this.onRemove,
    this.policyNote,
    this.policySays,
  });

  final String clientId;
  final ClientContact contact;

  /// What the policies form they signed says about tax receipts and
  /// photos (null if they haven't signed one).
  final PolicyChoices? policySays;
  final Future<void> Function(ClientContact updated) onSave;
  final Future<void> Function()? onRemove;

  /// "Needs to sign policies" or "Signed policies …", if they sign them.
  final String? policyNote;

  @override
  State<ContactRow> createState() => _ContactRowState();
}

class _ContactRowState extends State<ContactRow> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.contact;
    if (_editing) {
      return ExpandedHeader(
        icon: Icons.person_outline,
        title: p.name,
        onCollapse: () => setState(() => _editing = false),
        child: _ContactEditor(
          clientId: widget.clientId,
          initial: p,
          policySays: widget.policySays,
          onCancel: () => setState(() => _editing = false),
          onSave: (updated) async {
            setState(() => _editing = false);
            await widget.onSave(updated);
          },
          onRemove: widget.onRemove == null
              ? null
              : () async {
                  setState(() => _editing = false);
                  await widget.onRemove!();
                },
        ),
      );
    }
    final theme = Theme.of(context);
    final details = [p.phone, p.email].where((x) => x.isNotEmpty).join('\n');
    final note = widget.policyNote;
    final signed = note != null && note.startsWith('Signed');
    final actions = [
      if (p.phone.isNotEmpty)
        IconButton(
          tooltip: 'Call ${p.name}',
          icon: const Icon(Icons.phone_outlined),
          onPressed: () =>
              openClientLink(context, Uri(scheme: 'tel', path: p.phone)),
        ),
      if (p.email.isNotEmpty)
        IconButton(
          tooltip: 'Email ${p.name}',
          icon: const Icon(Icons.email_outlined),
          onPressed: () =>
              openClientLink(context, Uri(scheme: 'mailto', path: p.email)),
        ),
    ];
    // On a phone the buttons go under the text, which keeps the width.
    final narrow = isNarrow(context);
    return ListTile(
      onTap: () => setState(() => _editing = true),
      leading: const Icon(Icons.person_outline),
      // The label goes under the name when both don't fit.
      title: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(p.name),
          if (p.label.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                p.label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            details.isEmpty ? 'Tap to add a phone number or email' : details,
            style: details.isEmpty
                ? TextStyle(color: theme.colorScheme.onSurfaceVariant)
                : null,
          ),
          if (p.pays)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.payments_outlined,
                    size: 16,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      [
                        'Pays',
                        p.payment == null
                            ? 'how not set'
                            : 'by ${p.payment!.label}',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Only the open editor warns when these differ from the policy
          // doc.
          if (p.taxReceipt != null || p.photos != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.checklist,
                    size: 16,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Tax receipts: ${yesNoText(p.taxReceipt)} · '
                      'Photos: ${yesNoText(p.photos)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Icon(
                    signed ? Icons.verified_outlined : Icons.edit_document,
                    size: 16,
                    color: signed
                        ? theme.colorScheme.primary
                        : theme.colorScheme.tertiary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      note,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: signed
                            ? theme.colorScheme.primary
                            : theme.colorScheme.tertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (narrow && actions.isNotEmpty) TileActions(children: actions),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!narrow) ...actions,
          ExpandMarker(
            expanded: false,
            name: p.name,
            onPressed: () => setState(() => _editing = true),
          ),
        ],
      ),
    );
  }
}

/// "Yes", "No" or "Not marked".
String yesNoText(bool? v) => switch (v) {
  true => 'Yes',
  false => 'No',
  null => 'Not marked',
};

/// A yes or no question that can also be left unmarked: tapping the
/// picked answer again (or Clear) unmarks it. [policySays] is what the
/// signed policies form says; a different answer shows a warning.
class YesNoChoice extends StatelessWidget {
  const YesNoChoice({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.policySays,
  });

  final String title;
  final String? subtitle;
  final bool? value;
  final bool? policySays;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final k = key is ValueKey<String> ? (key! as ValueKey<String>).value : '';
    Widget option(bool v, String label) => InkWell(
      key: Key('$k-${v ? 'yes' : 'no'}'),
      borderRadius: BorderRadius.circular(20),
      onTap: () => onChanged(value == v ? null : v),
      child: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Radio<bool>(value: v, toggleable: true),
            Text(label),
          ],
        ),
      ),
    );
    final says = policySays;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.bodyLarge),
          if (subtitle != null)
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          RadioGroup<bool>(
            groupValue: value,
            onChanged: onChanged,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                option(true, 'Yes'),
                option(false, 'No'),
                if (value != null)
                  TextButton(
                    onPressed: () => onChanged(null),
                    child: const Text('Clear'),
                  ),
              ],
            ),
          ),
          if (says != null && value != says)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    value == null
                        ? 'Not marked, but the signed policy doc says '
                              '${yesNoText(says)}.'
                        : 'This goes against the signed policy doc, which '
                              'says ${yesNoText(says)}.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// "Add a contact" button, which opens an empty editor.
class AddContact extends StatefulWidget {
  const AddContact({
    super.key,
    required this.clientId,
    required this.onAdd,
    this.defaults,
  });

  final String clientId;

  /// What a new contact starts with (its ID isn't used).
  final ClientContact? defaults;

  final Future<void> Function(ClientContact contact) onAdd;

  @override
  State<AddContact> createState() => _AddContactState();
}

class _AddContactState extends State<AddContact> {
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    if (_adding) {
      return _ContactEditor(
        clientId: widget.clientId,
        defaults: widget.defaults,
        onCancel: () => setState(() => _adding = false),
        onSave: (p) async {
          setState(() => _adding = false);
          await widget.onAdd(p);
        },
      );
    }
    final primary = Theme.of(context).colorScheme.primary;
    return ListTile(
      onTap: () => setState(() => _adding = true),
      leading: Icon(Icons.person_add_alt_1_outlined, color: primary),
      title: Text('Add a contact', style: TextStyle(color: primary)),
      subtitle: const Text('Spouse, family member, who pays, …'),
    );
  }
}

/// Suggested contact labels.
const contactLabelSuggestions = [
  'Client',
  'Spouse',
  'Partner',
  'Family',
  'Pays',
  'Property manager',
];

/// Name, label, phone and email for a contact.
class _ContactEditor extends ConsumerStatefulWidget {
  const _ContactEditor({
    required this.clientId,
    required this.onSave,
    required this.onCancel,
    this.onRemove,
    this.initial,
    this.defaults,
    this.policySays,
  });

  /// Whose contact this is.
  final String clientId;
  final ClientContact? initial;

  /// What the policies form they signed says (see [ContactRow]).
  final PolicyChoices? policySays;

  /// What a new contact starts with, when not editing [initial].
  final ClientContact? defaults;
  final Future<void> Function(ClientContact contact) onSave;
  final VoidCallback onCancel;
  final Future<void> Function()? onRemove;

  @override
  ConsumerState<_ContactEditor> createState() => _ContactEditorState();
}

class _ContactEditorState extends ConsumerState<_ContactEditor> {
  late final _start = widget.initial ?? widget.defaults;
  late final _name = TextEditingController(text: _start?.name ?? '');
  late final _phone = TextEditingController(text: _start?.phone ?? '');
  late final _email = TextEditingController(text: _start?.email ?? '');
  late final _label = TextEditingController(text: _start?.label ?? '');
  late bool _signs = _start?.signsPolicies ?? false;
  late bool _pays = _start?.pays ?? false;
  late PreferredPayment? _payment = _start?.payment;
  late bool? _taxReceipt = _start?.taxReceipt;
  late bool? _photos = _start?.photos;
  String? _emailError;

  @override
  void dispose() {
    _label.dispose();
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  void _save() {
    final email = _email.text.trim();
    final owner = emailOwner(
      ref.read(addressesProvider),
      email,
      clientId: widget.clientId,
      contactId: widget.initial?.id,
    );
    final error =
        _checkEmail(email) ?? (owner == null ? null : emailTakenMessage(owner));
    if (error != null) {
      setState(() => _emailError = error);
      return;
    }
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final label = _label.text.trim();
    widget.onSave(
      widget.initial?.copyWith(
            name: name,
            phone: phone,
            email: email,
            label: label,
            signsPolicies: _signs,
            pays: _pays,
            payment: _payment,
            clearPayment: _payment == null,
            taxReceipt: _taxReceipt,
            clearTaxReceipt: _taxReceipt == null,
            photos: _photos,
            clearPhotos: _photos == null,
          ) ??
          ClientContact(
            id: _uuid.v4(),
            name: name,
            phone: phone,
            email: email,
            label: label,
            signsPolicies: _signs,
            pays: _pays,
            payment: _payment,
            taxReceipt: _taxReceipt,
            photos: _photos,
          ),
    );
  }

  Future<void> _confirmRemove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "${widget.initial!.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) await widget.onRemove!();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: widget.initial == null,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Contact name',
              prefixIcon: Icon(Icons.person_outline),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _label,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Label (optional)',
              hintText: 'e.g. Spouse, Pays',
              prefixIcon: Icon(Icons.label_outline),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final l in contactLabelSuggestions)
                ActionChip(
                  label: Text(l),
                  onPressed: () => setState(() => _label.text = l),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            inputFormatters: [_phoneChars],
            decoration: const InputDecoration(
              labelText: 'Phone (optional)',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Email (optional)',
              prefixIcon: const Icon(Icons.email_outlined),
              errorText: _emailError,
            ),
            onChanged: (_) {
              if (_emailError != null) setState(() => _emailError = null);
            },
          ),
          CheckboxListTile(
            value: _signs,
            onChanged: (v) => setState(() => _signs = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Needs to sign policies'),
            subtitle: const Text(
              'The client is marked signed once everyone checked has '
              'signed a policies form.',
            ),
          ),
          CheckboxListTile(
            value: _pays,
            onChanged: (v) => setState(() => _pays = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Pays'),
            subtitle: const Text(
              'Pays for sessions. The first who pays is billed unless a '
              'session says otherwise.',
            ),
          ),
          if (_pays) ...[
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Prefers',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  for (final m in PreferredPayment.values)
                    ChoiceChip(
                      label: Text(m.label),
                      selected: _payment == m,
                      onSelected: (on) =>
                          setState(() => _payment = on ? m : null),
                    ),
                ],
              ),
            ),
          ],
          YesNoChoice(
            key: const Key('taxReceipt'),
            title: 'Needs tax receipts',
            value: _taxReceipt,
            policySays: widget.policySays?.taxReceipt,
            onChanged: (v) => setState(() => _taxReceipt = v),
          ),
          YesNoChoice(
            key: const Key('photos'),
            title: 'OK to take and post photos',
            subtitle: 'Of their space, on the website and social media',
            value: _photos,
            policySays: widget.policySays?.photos,
            onChanged: (v) => setState(() => _photos = v),
          ),
          Row(
            children: [
              if (widget.onRemove != null)
                IconButton(
                  tooltip: 'Remove this contact',
                  color: scheme.error,
                  onPressed: _confirmRemove,
                  icon: const Icon(Icons.delete_outline),
                ),
              const Spacer(),
              TextButton(
                onPressed: widget.onCancel,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _name.text.trim().isEmpty ? null : _save,
                child: Text(widget.initial == null ? 'Add' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What an address is called on screen: its label, or "Address".
String addressTitle(ClientLocation l) => l.label.isEmpty ? 'Address' : l.label;

/// One of the client's addresses (all equal). Tap to rename, move or
/// remove it ([onRemove] is null for the only address).
class LocationRow extends StatefulWidget {
  const LocationRow({
    super.key,
    required this.location,
    required this.onSave,
    required this.onRemove,
  });

  final ClientLocation location;
  final Future<void> Function(ClientLocation updated) onSave;
  final Future<void> Function()? onRemove;

  @override
  State<LocationRow> createState() => _LocationRowState();
}

class _LocationRowState extends State<LocationRow> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final l = widget.location;
    if (_editing) {
      return ExpandedHeader(
        icon: Icons.place_outlined,
        title: addressTitle(l),
        onCollapse: () => setState(() => _editing = false),
        child: _LocationEditor(
          initial: l,
          onCancel: () => setState(() => _editing = false),
          onSave: (label, place, large) async {
            setState(() => _editing = false);
            await widget.onSave(
              l.copyWith(label: label, place: place, large: large),
            );
          },
          onRemove: widget.onRemove == null
              ? null
              : () async {
                  setState(() => _editing = false);
                  await widget.onRemove!();
                },
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final verified = l.placeId != null;
    final actions = [
      IconButton(
        tooltip: 'Directions to ${addressTitle(l)}',
        icon: const Icon(Icons.directions_outlined),
        onPressed: () =>
            openClientLink(context, directionsUri(l.address, l.placeId)),
      ),
    ];
    // On a phone the buttons go under the address, which keeps the width.
    final narrow = isNarrow(context);
    return ListTile(
      onTap: () => setState(() => _editing = true),
      leading: Icon(
        verified ? Icons.place_outlined : Icons.warning_amber,
        color: verified ? null : scheme.error,
      ),
      title: Text(addressTitle(l)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.address),
          if (l.large) const Text('Large property: counted within ~1,000 ft'),
          if (!verified)
            Text(
              'Not verified. Tap to pick it from Google Maps.',
              style: TextStyle(color: scheme.error),
            ),
          if (narrow) TileActions(children: actions),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!narrow) ...actions,
          ExpandMarker(
            expanded: false,
            name: addressTitle(l),
            onPressed: () => setState(() => _editing = true),
          ),
        ],
      ),
    );
  }
}

/// The marker on an address or contact that opens it (a down arrow) or,
/// once open, closes it again (an up arrow) without saving.
class ExpandMarker extends StatelessWidget {
  const ExpandMarker({
    super.key,
    required this.expanded,
    required this.name,
    required this.onPressed,
  });

  final bool expanded;

  /// What it opens, for the tooltip.
  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: expanded ? 'Close $name' : 'Open $name',
    icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
    onPressed: onPressed,
  );
}

/// An open address or contact: its name with the marker that closes it,
/// over its editor.
class ExpandedHeader extends StatelessWidget {
  const ExpandedHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.onCollapse,
    required this.child,
  });

  final IconData icon;
  final String title;
  final VoidCallback onCollapse;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: onCollapse,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Icon(icon, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title.isEmpty ? 'Untitled' : title,
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ExpandMarker(
                    expanded: true,
                    name: title,
                    onPressed: onCollapse,
                  ),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// "Add another address" button, which opens an empty editor.
class AddLocation extends StatefulWidget {
  const AddLocation({super.key, required this.onAdd});

  final Future<void> Function(String label, Place place, bool large) onAdd;

  @override
  State<AddLocation> createState() => _AddLocationState();
}

class _AddLocationState extends State<AddLocation> {
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    if (_adding) {
      return _LocationEditor(
        onCancel: () => setState(() => _adding = false),
        onSave: (label, place, large) async {
          setState(() => _adding = false);
          await widget.onAdd(label, place, large);
        },
      );
    }
    return ListTile(
      onTap: () => setState(() => _adding = true),
      leading: Icon(
        Icons.add_location_alt_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        'Add an address',
        style: TextStyle(color: Theme.of(context).colorScheme.primary),
      ),
      subtitle: const Text('Second home, storage unit, …'),
    );
  }
}

/// Name (optional) and Google-picked address for one of the client's
/// addresses. [initial] is set when editing an existing one.
class _LocationEditor extends StatefulWidget {
  const _LocationEditor({
    required this.onSave,
    required this.onCancel,
    this.onRemove,
    this.initial,
  });

  final ClientLocation? initial;
  final Future<void> Function(String label, Place place, bool large) onSave;
  final VoidCallback onCancel;
  final Future<void> Function()? onRemove;

  @override
  State<_LocationEditor> createState() => _LocationEditorState();
}

class _LocationEditorState extends State<_LocationEditor> {
  late final _label = TextEditingController(text: widget.initial?.label ?? '');
  // An address not picked from Google Maps has to be picked again.
  late Place? _picked = widget.initial?.placeId == null
      ? null
      : Place(
          label: widget.initial!.label,
          address: widget.initial!.address,
          placeId: widget.initial!.placeId,
          lat: widget.initial!.lat,
          lng: widget.initial!.lng,
        );

  late bool _large = widget.initial?.large ?? false;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  bool get _ready => _picked != null;

  Future<void> _confirmRemove() async {
    final name = addressTitle(widget.initial!);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "$name"?'),
        content: const Text('Trips already logged there are kept.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) await widget.onRemove!();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _label,
            autofocus: widget.initial == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What is this place? (optional)',
              hintText: 'e.g. Home, Storage unit',
              prefixIcon: Icon(Icons.label_outline),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final s in locationLabelSuggestions)
                ActionChip(
                  label: Text(s),
                  onPressed: () => setState(() => _label.text = s),
                ),
            ],
          ),
          const SizedBox(height: 12),
          AddressSearchField(
            labelText: 'Address',
            initialText: _picked?.address ?? widget.initial?.address ?? '',
            onPicked: (place, _) async => setState(() => _picked = place),
            onEdited: () => setState(() => _picked = null),
          ),
          if (_picked != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.verified, size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _picked!.address,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _large,
            onChanged: (v) => setState(() => _large = v),
            title: const Text('Large property'),
            subtitle: const Text(
              'A school, campus or park. You\'re counted as there anywhere '
              'within about 1,000 ft of it, not just near the address.',
            ),
          ),
          Row(
            children: [
              if (widget.onRemove != null)
                IconButton(
                  tooltip: 'Remove this address',
                  color: scheme.error,
                  onPressed: _confirmRemove,
                  icon: const Icon(Icons.delete_outline),
                ),
              const Spacer(),
              TextButton(
                onPressed: widget.onCancel,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _ready
                    ? () => widget.onSave(_label.text.trim(), _picked!, _large)
                    : null,
                child: Text(widget.initial == null ? 'Add' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The client's sessions: booked ahead, running now, and done, and bills
/// for extra work. Each shows the time with the client, what it bills, and
/// whether it's been billed and paid (clients pre-pay, so upcoming
/// sessions can be paid too). Tapping one opens its details.
class _JobsSection extends ConsumerWidget {
  const _JobsSection({
    required this.client,
    required this.rows,
    required this.now,
  });

  final SavedAddress client;
  final List<SessionRow> rows;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final year = now.year;
    final doneThisYear = rows
        .map((r) => r.session)
        .where(
          (e) =>
              e.state == ClientJobState.completed &&
              !e.isCharge &&
              e.start.year == year &&
              !e.noTrips,
        );
    final hours = doneThisYear.fold(
      Duration.zero,
      (sum, e) => sum + (e.time ?? Duration.zero),
    );

    // The same tables as Billing: upcoming, to bill, billed, paid.
    List<SessionRow> where(bool Function(SessionRow r) keep) => [
      for (final r in rows)
        if (keep(r)) r,
    ];
    bool isUpcoming(SessionRow r) => r.session.state == ClientJobState.upcoming;
    int oldestFirst(SessionRow a, SessionRow b) =>
        a.session.start.compareTo(b.session.start);
    final upcoming = where(isUpcoming)..sort(upcomingOrder);
    final toBill = where(
      (r) => !isUpcoming(r) && r.status == BillingStatus.needToBill,
    )..sort(oldestFirst);
    final billed = where(
      (r) => !isUpcoming(r) && r.status == BillingStatus.billed,
    )..sort(oldestFirst);
    // Paid ahead stays under Upcoming until it happens.
    final paid = where((r) => !isUpcoming(r) && r.status == BillingStatus.paid)
      ..sort((a, b) => b.paidDay.compareTo(a.paidDay));
    final paidThisYear = rows
        .where((r) => r.status == BillingStatus.paid && r.paidDay.year == year)
        .fold<double>(0, (sum, r) => sum + (r.amount ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _SectionTitle('Sessions')),
            Flexible(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () =>
                          showExtraBillDialog(context, clientId: client.id),
                      icon: const Icon(Icons.post_add_outlined),
                      label: const Text('Bill for extras'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (rows.isEmpty)
          Card.outlined(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No sessions yet. Add one here, or just go: arriving at '
                'their address starts a session.',
                style: muted,
              ),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                _Stat('${doneThisYear.length}', 'sessions in $year'),
                _Stat(formatHours(hours), 'with the client'),
                _Stat(formatDollars(paidThisYear), 'paid in $year'),
              ],
            ),
          ),
          SessionTables(
            team: ref.watch(teamProvider),
            upcoming: upcoming,
            toBill: toBill,
            billed: billed,
            paid: paid,
            paidTitle: 'Paid',
            paidEmpty: '',
            hideEmpty: true,
            paidLimit: 5,
            now: now,
            onTap: (r) => openSessionDetails(context, r),
            onSendBill: (r) => showSendBillDialog(
              context,
              clientId: client.id,
              session: r.session,
            ),
          ),
        ],
      ],
    );
  }
}

/// Colors for each billing status.
({Color bg, Color fg}) billingColors(BillingStatus s, ColorScheme scheme) =>
    switch (s) {
      BillingStatus.needToBill => (
        bg: scheme.errorContainer,
        fg: scheme.onErrorContainer,
      ),
      BillingStatus.billed => (
        bg: scheme.tertiaryContainer,
        fg: scheme.onTertiaryContainer,
      ),
      BillingStatus.paid => (
        bg: scheme.primaryContainer,
        fg: scheme.onPrimaryContainer,
      ),
    };

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: theme.textTheme.titleLarge),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
