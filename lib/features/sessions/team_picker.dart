import 'package:material_ui/material_ui.dart';

import '../../models/team.dart';

/// Checkboxes for who goes to a session, and whether they drive
/// separately (with two or more).
class TeamPicker extends StatelessWidget {
  const TeamPicker({
    super.key,
    required this.team,
    required this.picked,
    required this.droveSeparately,
    required this.onChanged,
  });

  final List<TeamMember> team;
  final List<String> picked;
  final bool droveSeparately;
  final void Function(List<String> picked, bool droveSeparately) onChanged;

  @override
  Widget build(BuildContext context) {
    final going = [
      for (final m in team)
        if (picked.contains(m.id)) m,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in team)
          CheckboxListTile(
            key: ValueKey('teamPick-${m.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: picked.contains(m.id),
            title: Text(m.name),
            // At least one goes.
            onChanged: picked.contains(m.id) && picked.length == 1
                ? null
                : (on) => onChanged([
                    for (final x in team)
                      if (x.id == m.id ? on ?? false : picked.contains(x.id))
                        x.id,
                  ], droveSeparately),
          ),
        if (going.length > 1)
          CheckboxListTile(
            key: const Key('teamApart'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: droveSeparately,
            onChanged: (v) => onChanged(picked, v ?? false),
            title: const Text('Driving separately'),
            subtitle: Text(
              droveSeparately
                  ? 'Each phone records its own drive.'
                  : 'Riding together: only ${going.first.name}\'s phone '
                        'records the drive.',
            ),
          ),
      ],
    );
  }
}

/// Asks who goes to a session. Returns the team picked and whether they
/// drive separately, or null if cancelled.
Future<({List<String> team, bool apart})?> showTeamDialog(
  BuildContext context, {
  required List<TeamMember> team,
  required List<String> picked,
  required bool droveSeparately,
}) => showDialog(
  context: context,
  builder: (context) {
    var now = picked.isEmpty ? defaultTeam(team) : picked;
    var apart = droveSeparately;
    return StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Who\'s going?'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: TeamPicker(
              team: team,
              picked: now,
              droveSeparately: apart,
              onChanged: (p, a) => setState(() {
                now = p;
                apart = a;
              }),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (team: now, apart: apart)),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  },
);

/// "1 person", "2 people".
String peopleText(int people) => people == 1 ? '1 person' : '$people people';
