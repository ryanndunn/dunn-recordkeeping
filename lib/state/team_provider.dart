import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/team.dart';
import 'providers.dart';
import 'session_alarms_provider.dart';

/// The team (synced between devices), in order.
final teamProvider = Provider<List<TeamMember>>(
  (ref) => ref.watch(settingsProvider.select((s) => s.business.team)),
);

/// Which team member this device belongs to (only on this device), or
/// null if not picked.
final thisDeviceMemberProvider = NotifierProvider<ThisDeviceMember, String?>(
  ThisDeviceMember.new,
);

class ThisDeviceMember extends Notifier<String?> {
  @override
  String? build() => ref.read(localStoreProvider).teamMemberId;

  /// Whether "Whose phone is this?" was answered or skipped here.
  bool get asked => ref.read(localStoreProvider).teamMemberAsked;

  /// Sets whose device this is (null: no one, or skipped). Alarms are set
  /// again for that person's sessions.
  Future<void> set(String? id) async {
    await ref.read(localStoreProvider).setTeamMemberId(id);
    state = id;
    await ref.read(sessionAlarmsProvider).reschedule();
  }
}
