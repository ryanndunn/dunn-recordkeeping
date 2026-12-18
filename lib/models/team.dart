import 'place.dart';
import 'saved_address.dart';

/// Someone in the business who goes to sessions.
class TeamMember {
  const TeamMember({
    required this.id,
    required this.name,
    this.email = '',
    this.goesByDefault = false,
  });

  final String id;
  final String name;

  /// Added as a guest on the calendar events of their sessions, if set.
  final String email;

  /// Ticked when a session is added.
  final bool goesByDefault;

  TeamMember copyWith({String? name, String? email, bool? goesByDefault}) =>
      TeamMember(
        id: id,
        name: name ?? this.name,
        email: email ?? this.email,
        goesByDefault: goesByDefault ?? this.goesByDefault,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (email.isNotEmpty) 'email': email,
    if (goesByDefault) 'default': true,
  };

  factory TeamMember.fromJson(Map<String, dynamic> json) => TeamMember(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    email: json['email'] as String? ?? '',
    goesByDefault: json['default'] as bool? ?? false,
  );

  @override
  bool operator ==(Object other) =>
      other is TeamMember &&
      other.id == id &&
      other.name == name &&
      other.email == email &&
      other.goesByDefault == goesByDefault;

  @override
  int get hashCode => Object.hash(id, name, email, goesByDefault);
}

/// Who's ticked when a session is added: those who go by default, else
/// the first of the team (none for an empty team).
List<String> defaultTeam(List<TeamMember> team) {
  final usual = [
    for (final m in team)
      if (m.goesByDefault) m.id,
  ];
  if (usual.isNotEmpty) return usual;
  return team.isEmpty ? const [] : [team.first.id];
}

/// How many people a session is priced for: its team, or one person for
/// a session with none picked (booked before teams, or no team set up).
int peopleOn(ScheduledJob? booking) {
  final n = booking?.team.length ?? 0;
  return n < 1 ? 1 : n;
}

/// The members going to [booking], in the team's order. Someone since
/// removed from the team shows as "Removed member".
List<TeamMember> teamOn(ScheduledJob booking, List<TeamMember> team) {
  final byId = {for (final m in team) m.id: m};
  final order = {for (var i = 0; i < team.length; i++) team[i].id: i};
  final ids = [...booking.team]
    ..sort((a, b) => (order[a] ?? 1 << 20).compareTo(order[b] ?? 1 << 20));
  return [
    for (final id in ids)
      byId[id] ?? TeamMember(id: id, name: 'Removed member'),
  ];
}

/// "Alex", "Alex & Sam", "Alex, Sam & Jo"; empty with no team picked.
String teamNames(ScheduledJob booking, List<TeamMember> team) {
  final names = [for (final m in teamOn(booking, team)) m.name];
  if (names.length < 2) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} & ${names.last}';
}

/// Who drives to a team session (the others ride along): the first of
/// its team in the team's order.
String? driverOf(ScheduledJob booking, List<TeamMember> team) {
  final on = teamOn(booking, team);
  return on.isEmpty ? null : on.first.id;
}

/// Whether the phone of team member [me] goes to [booking]: when it's on
/// its team, or the session has no team picked, or the phone isn't set to
/// anyone yet (as before teams).
bool goesTo(ScheduledJob booking, String? me) =>
    me == null || booking.team.isEmpty || booking.team.contains(me);

/// Whether a drive [from]–[to] at [at] is one team member [me] rides
/// along on, so their phone shouldn't record it (the driver's does): to or
/// from a team session's address that day, where [me] is on the team but
/// isn't the driver, and the team didn't drive separately.
bool ridesAlong({
  required Place from,
  required Place to,
  required DateTime at,
  required List<SavedAddress> clients,
  required List<TeamMember> team,
  required String? me,
}) {
  if (me == null) return false;
  bool same(Place a, Place b) =>
      (a.placeId != null && a.placeId == b.placeId) ||
      (a.address.isNotEmpty && a.address == b.address);
  for (final c in clients) {
    for (final b in c.scheduled) {
      if (b.undated || b.droveSeparately || b.team.length < 2) continue;
      if (!b.team.contains(me) || driverOf(b, team) == me) continue;
      final s = b.start;
      if (s.year != at.year || s.month != at.month || s.day != at.day) {
        continue;
      }
      for (final stop in c.stopsOf(b)) {
        final p = c.placeAt(stop);
        if (same(p, to) || same(p, from)) return true;
      }
    }
  }
  return false;
}
