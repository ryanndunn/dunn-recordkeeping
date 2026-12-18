import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:uuid/uuid.dart';

import '../features/clients/client_page.dart'
    show AddContact, AddLocation, ContactRow, LocationRow;
import '../models/place.dart';
import '../models/saved_address.dart';
import '../services/client_list.dart';
import '../services/people_match.dart';
import '../state/providers.dart';
import 'address_search_field.dart';

/// What the client dialog returns. Editing a client: its [name], main
/// [contactName], [email], [phone] and address ([place]). A new client:
/// its [name], and its [addresses] and [contacts], all equal, each with its
/// own label and details ([place] is the first address).
typedef ClientInput = ({
  String name,
  String contactName,
  String email,
  String phone,
  Place place,
  List<ClientLocation> addresses,
  List<ClientContact> contacts,
});

/// Saves a new client from what [showClientDialog] returned. The first
/// address and contact are kept where trips and older app versions look
/// for them; the app treats them all alike.
Future<SavedAddress> addClient(AddressesNotifier clients, ClientInput i) {
  final first = i.contacts.firstOrNull;
  final main = i.addresses.firstOrNull;
  return clients.add(
    name: i.name,
    place: main == null
        ? i.place
        : Place(
            label: main.label,
            address: main.address,
            placeId: main.placeId,
            lat: main.lat,
            lng: main.lng,
          ),
    addressLabel: main?.label ?? '',
    largeSite: main?.large ?? false,
    locations: i.addresses.skip(1).toList(),
    contactName: first == null || first.name.trim() == i.name.trim()
        ? i.contactName
        : first.name,
    email: first?.email ?? i.email,
    phone: first?.phone ?? i.phone,
    contactLabel: first?.label ?? '',
    primarySigns: first?.signsPolicies ?? true,
    primaryPays: first?.pays ?? true,
    primaryPayment: first?.payment,
    primaryTaxReceipt: first?.taxReceipt,
    primaryPhotos: first?.photos,
    contacts: i.contacts.skip(1).toList(),
  );
}

const _uuid = Uuid();

/// Asks for a client: a new one's name, addresses and contacts, or (with
/// [client]) an existing one's name, address, phone and email. Returns
/// null if cancelled.
///
/// [initialPlace] starts a new client at an address the user already
/// picked. [prefill] fills in details someone gave (e.g. on the website's
/// form); its address is shown as a hint to search for. An address counts
/// as already picked only if it carries a Google place ID; older
/// unverified entries must be searched again.
Future<ClientInput?> showClientDialog(
  BuildContext context, {
  required String title,
  SavedAddress? client,
  Place? initialPlace,
  String saveLabel = 'Save',
  ({String name, String phone, String email, String address})? prefill,
}) {
  return showDialog<ClientInput>(
    context: context,
    builder: (_) => client == null
        ? _NewClientDialog(
            title: title,
            initialPlace: initialPlace,
            saveLabel: saveLabel,
            prefill: prefill,
          )
        : _ClientDialog(
            title: title,
            client: client,
            initialPlace: client.toPlace(),
            saveLabel: saveLabel,
          ),
  );
}

/// A loose check that catches typos like a missing @, not a full validator.
bool looksLikeEmail(String s) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s.trim());

class _ClientDialog extends ConsumerStatefulWidget {
  const _ClientDialog({
    required this.title,
    required this.client,
    required this.initialPlace,
    required this.saveLabel,
  });

  final String title;
  final SavedAddress? client;
  final Place? initialPlace;
  final String saveLabel;

  @override
  ConsumerState<_ClientDialog> createState() => _ClientDialogState();
}

class _ClientDialogState extends ConsumerState<_ClientDialog> {
  late final _name = TextEditingController(
    text: widget.client?.name ?? widget.initialPlace?.label ?? '',
  );
  late final _contact = TextEditingController(
    text: widget.client?.contactName ?? '',
  );
  late final _phone = TextEditingController(text: widget.client?.phone ?? '');
  late final _email = TextEditingController(text: widget.client?.email ?? '');
  late Place? _picked = widget.initialPlace?.placeId != null
      ? widget.initialPlace
      : null;
  String? _nameError;
  String? _emailError;

  bool get _unverifiedOriginal =>
      widget.initialPlace != null && widget.initialPlace!.placeId == null;

  @override
  void dispose() {
    _name.dispose();
    _contact.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _onPicked(Place place, _) async {
    setState(() {
      _picked = place;
      // Fill the name from Google (business name or street line) if blank.
      if (_name.text.trim().isEmpty) _name.text = place.label;
    });
  }

  void _submit() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    setState(() {
      final same = clientNamed(
        ref.read(addressesProvider),
        name,
        exceptId: widget.client?.id,
      );
      _nameError = name.isEmpty
          ? 'Required'
          : same != null
          ? nameTakenMessage(same)
          : null;
      final owner = emailOwner(
        ref.read(addressesProvider),
        email,
        clientId: widget.client?.id,
        contactId: SavedAddress.primaryContactId,
      );
      _emailError = email.isNotEmpty && !looksLikeEmail(email)
          ? 'Check the email address'
          : owner != null
          ? emailTakenMessage(owner)
          : null;
    });
    if (_nameError != null || _emailError != null || _picked == null) return;
    final contact = _contact.text.trim();
    Navigator.of(context).pop((
      name: name,
      contactName: contact == name ? '' : contact,
      email: email,
      phone: _phone.text.trim(),
      place: _picked!,
      addresses: const <ClientLocation>[],
      contacts: const <ClientContact>[],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: _name.text.isEmpty,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Client name',
                  hintText: 'A person, family or business',
                  prefixIcon: const Icon(Icons.badge_outlined),
                  errorText: _nameError,
                ),
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _contact,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Main contact (optional)',
                  hintText: 'e.g. the owner, for a business',
                  helperText:
                      'The person you deal with. Leave blank if '
                      'it\'s the client.',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 16),
              AddressSearchField(
                labelText: 'Address',
                initialText: _picked?.address ?? '',
                onPicked: _onPicked,
                onEdited: () => setState(() => _picked = null),
              ),
              if (_unverifiedOriginal && _picked == null) ...[
                const SizedBox(height: 8),
                Text(
                  'Currently "${widget.initialPlace!.address}", which wasn\'t '
                  'picked from Google Maps. Search for it to verify.',
                  style: TextStyle(color: scheme.error),
                ),
              ],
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
              const SizedBox(height: 16),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9+()\-. x]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'Phone (optional)',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 16),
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
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _picked == null ? null : _submit,
          child: Text(widget.saveLabel),
        ),
      ],
    );
  }
}

/// A new client: their name, then their addresses and contacts, all equal,
/// each with its own label and details. At least one address is needed.
class _NewClientDialog extends ConsumerStatefulWidget {
  const _NewClientDialog({
    required this.title,
    required this.initialPlace,
    required this.saveLabel,
    this.prefill,
  });

  final String title;
  final Place? initialPlace;
  final String saveLabel;
  final ({String name, String phone, String email, String address})? prefill;

  @override
  ConsumerState<_NewClientDialog> createState() => _NewClientDialogState();
}

class _NewClientDialogState extends ConsumerState<_NewClientDialog> {
  late final _name = TextEditingController(
    text: widget.prefill?.name ?? widget.initialPlace?.label ?? '',
  );
  late List<ClientLocation> _addresses = [
    if (widget.initialPlace case final p? when p.placeId != null)
      _locationAt('', p, false),
  ];
  late List<ClientContact> _contacts = [
    if (widget.prefill case final p?
        when p.name.isNotEmpty || p.phone.isNotEmpty || p.email.isNotEmpty)
      ClientContact(
        id: _uuid.v4(),
        name: p.name,
        phone: p.phone,
        email: p.email,
        signsPolicies: true,
        pays: true,
      ),
  ];
  String? _nameError;
  String? _contactsError;

  /// Stands in for the new client's ID while checking contacts' emails.
  final _draftId = _uuid.v4();

  static ClientLocation _locationAt(String label, Place p, bool large) =>
      ClientLocation(
        id: _uuid.v4(),
        label: label,
        address: p.address,
        placeId: p.placeId,
        lat: p.lat,
        lng: p.lng,
        large: large,
      );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final clients = ref.read(addressesProvider);
    final same = clientNamed(clients, name);
    // Emails filled in from a form weren't checked when added.
    String? taken;
    for (final c in _contacts) {
      final owner = emailOwner(
        clients,
        c.email,
        clientId: _draftId,
        contactId: c.id,
      );
      if (owner != null) {
        taken = '${c.name}: ${emailTakenMessage(owner)}';
        break;
      }
    }
    setState(() {
      _nameError = name.isEmpty
          ? 'Required'
          : same != null
          ? nameTakenMessage(same)
          : null;
      _contactsError = taken;
    });
    if (_nameError != null || _contactsError != null || _addresses.isEmpty) {
      return;
    }
    final first = _addresses.first;
    Navigator.of(context).pop((
      name: name,
      contactName: '',
      email: '',
      phone: '',
      place: Place(
        label: first.label,
        address: first.address,
        placeId: first.placeId,
        lat: first.lat,
        lng: first.lng,
      ),
      addresses: _addresses,
      contacts: _contacts,
    ));
  }

  Widget _heading(BuildContext context, String text, {String? note}) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: Theme.of(context).textTheme.titleSmall),
        if (note != null)
          Text(note, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      // Room for the lists on a phone.
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: _name.text.isEmpty,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Client name',
                  hintText: 'A person, family or business',
                  prefixIcon: const Icon(Icons.badge_outlined),
                  errorText: _nameError,
                ),
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
              ),
              _heading(
                context,
                'Addresses',
                note: 'Home, a storage unit, a second home… At least one.',
              ),
              if (widget.prefill case final p?
                  when p.address.isNotEmpty && _addresses.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'From the form: "${p.address}". Add it by searching '
                    'Google Maps.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Card.outlined(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final l in _addresses) ...[
                      LocationRow(
                        key: ValueKey('newClient:location:${l.id}'),
                        location: l,
                        onSave: (updated) async => setState(
                          () => _addresses = [
                            for (final x in _addresses)
                              x.id == l.id ? updated : x,
                          ],
                        ),
                        onRemove: () async => setState(
                          () => _addresses = [
                            for (final x in _addresses)
                              if (x.id != l.id) x,
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    AddLocation(
                      onAdd: (label, place, large) async => setState(() {
                        _addresses = [
                          ..._addresses,
                          _locationAt(label, place, large),
                        ];
                        // Name the client from Google if left blank.
                        if (_name.text.trim().isEmpty) _name.text = place.label;
                      }),
                    ),
                  ],
                ),
              ),
              _heading(
                context,
                'Contacts',
                note:
                    'The client, family, who pays… Each has their own '
                    'label, policies, payment and tax receipt details.',
              ),
              Card.outlined(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final p in _contacts) ...[
                      ContactRow(
                        key: ValueKey('newClient:contact:${p.id}'),
                        clientId: _draftId,
                        contact: p,
                        onSave: (updated) async => setState(
                          () => _contacts = [
                            for (final x in _contacts)
                              x.id == p.id ? updated : x,
                          ],
                        ),
                        onRemove: () async => setState(
                          () => _contacts = [
                            for (final x in _contacts)
                              if (x.id != p.id) x,
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    AddContact(
                      clientId: _draftId,
                      // Usually the first person signs and pays.
                      defaults: _contacts.isEmpty
                          ? ClientContact(
                              id: '',
                              name: _name.text.trim(),
                              signsPolicies: true,
                              pays: true,
                            )
                          : null,
                      onAdd: (p) async =>
                          setState(() => _contacts = [..._contacts, p]),
                    ),
                  ],
                ),
              ),
              if (_contactsError != null) ...[
                const SizedBox(height: 8),
                Text(_contactsError!, style: TextStyle(color: scheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _addresses.isEmpty ? null : _submit,
          child: Text(widget.saveLabel),
        ),
      ],
    );
  }
}
