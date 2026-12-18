import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/team.dart';
import '../../state/providers.dart';
import '../../state/team_provider.dart';

const _uuid = Uuid();

/// Settings: who goes to sessions (synced), and whose device this is
/// (only here).
class TeamSection extends ConsumerWidget {
  const TeamSection({super.key, required this.section});

  /// Builds a section heading.
  final Widget Function(String title) section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(teamProvider);
    final me = ref.watch(thisDeviceMemberProvider);
    final mine = team.where((m) => m.id == me).firstOrNull;
    Future<void> save(List<TeamMember> t) {
      final biz = ref.read(settingsProvider).business;
      return ref
          .read(settingsProvider.notifier)
          .setBusiness(biz.copyWith(team: t));
    }

    Future<void> edit(TeamMember? m) async {
      final result = await showDialog<_MemberResult>(
        context: context,
        builder: (_) => _MemberDialog(initial: m),
      );
      if (result == null) return;
      final now = ref.read(teamProvider);
      if (result.remove) {
        await save([
          for (final x in now)
            if (x.id != m!.id) x,
        ]);
        if (me == m!.id) {
          await ref.read(thisDeviceMemberProvider.notifier).set(null);
        }
        return;
      }
      final saved = result.member!;
      await save(
        m == null
            ? [...now, saved]
            : [for (final x in now) x.id == m.id ? saved : x],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section('Team'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            'Who goes to sessions. Each session lists its team, and is '
            'priced for each person on it. The first on the list drives '
            'when you go together.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        for (final m in team)
          ListTile(
            key: ValueKey('team-${m.id}'),
            leading: const Icon(Icons.person_outline),
            title: Text(m.name),
            subtitle: Text(
              [
                if (m.goesByDefault) 'Goes to sessions by default',
                if (m.email.isNotEmpty) m.email,
              ].join(' · ').ifEmpty('Ticked only when picked'),
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => edit(m),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton.icon(
              onPressed: () => edit(null),
              icon: const Icon(Icons.person_add_alt_outlined),
              label: const Text('Add team member'),
            ),
          ),
        ),
        if (team.isNotEmpty)
          ListTile(
            key: const Key('thisDevice'),
            leading: const Icon(Icons.smartphone_outlined),
            title: Text(
              mine == null
                  ? 'Whose device is this?'
                  : 'This device is ${mine.name}\'s',
            ),
            subtitle: const Text(
              'Only on this device. Its alarms ring for their sessions, and '
              'it doesn\'t record drives they ride along on.',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => askWhoseDevice(context, ref, force: true),
          ),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Asks "Whose phone is this?" once per device, when there's a team and
/// it hasn't been answered or skipped; with [force], asks anyway.
Future<void> askWhoseDevice(
  BuildContext context,
  WidgetRef ref, {
  bool force = false,
}) async {
  final team = ref.read(teamProvider);
  final mine = ref.read(thisDeviceMemberProvider.notifier);
  if (team.isEmpty || (!force && mine.asked)) return;
  final current = ref.read(thisDeviceMemberProvider);
  final picked = await showDialog<({String? id})>(
    context: context,
    barrierDismissible: force,
    builder: (context) => SimpleDialog(
      title: const Text('Whose phone is this?'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'Session alarms ring only for their sessions, and drives they '
            'ride along on aren\'t recorded twice. You can change it in '
            'Settings › Team.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        for (final m in team)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, (id: m.id)),
            child: Row(
              children: [
                Icon(
                  m.id == current
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(m.name)),
              ],
            ),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, (id: null)),
          child: Text(
            force ? 'No one' : 'Skip for now',
            textAlign: TextAlign.end,
          ),
        ),
      ],
    ),
  );
  if (picked == null) return;
  await mine.set(picked.id);
}

class _MemberResult {
  const _MemberResult.saved(TeamMember this.member) : remove = false;
  const _MemberResult.removed() : member = null, remove = true;

  final TeamMember? member;
  final bool remove;
}

class _MemberDialog extends StatefulWidget {
  const _MemberDialog({this.initial});

  final TeamMember? initial;

  @override
  State<_MemberDialog> createState() => _MemberDialogState();
}

class _MemberDialogState extends State<_MemberDialog> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _email = TextEditingController(text: widget.initial?.email);
  late bool _default = widget.initial?.goesByDefault ?? false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Add a name.');
      return;
    }
    if (email.isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'That email doesn\'t look right.');
      return;
    }
    final m = widget.initial;
    Navigator.pop(
      context,
      _MemberResult.saved(
        m == null
            ? TeamMember(
                id: _uuid.v4(),
                name: name,
                email: email,
                goesByDefault: _default,
              )
            : m.copyWith(name: name, email: email, goesByDefault: _default),
      ),
    );
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${widget.initial!.name} from the team?'),
        content: const Text(
          'Sessions they were on keep their price, and show them as '
          '"Removed member".',
        ),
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
    if (ok == true && mounted) {
      Navigator.pop(context, const _MemberResult.removed());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'Add team member' : 'Team member'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('teamName'),
              controller: _name,
              autofocus: widget.initial == null,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('teamEmail'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Email (optional)',
                helperText: 'Their sessions show on this Google calendar',
              ),
            ),
            CheckboxListTile(
              key: const Key('teamDefault'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _default,
              onChanged: (v) => setState(() => _default = v ?? false),
              title: const Text('Goes to sessions by default'),
              subtitle: const Text('Ticked when a session is added'),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        if (widget.initial != null)
          TextButton(onPressed: _remove, child: const Text('Remove')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
