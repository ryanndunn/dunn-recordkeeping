import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/jobs.dart';
import '../../state/providers.dart';
import '../../widgets/page_body.dart';
import '../payments/stripe_page.dart';
import '../policy_forms/policy_forms_page.dart';
import '../log_trip/log_trip_screen.dart';
import '../../widgets/place_dialog.dart';
import '../../widgets/refresh_all_button.dart';
import 'business_settings_section.dart';
import 'team_section.dart';
import 'tracking_activity_page.dart';
import '../import/import_page.dart';
import '../../background/job_watcher.dart'
    show openTrackingNotificationSettings;
import '../../services/open_link.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _editHome(BuildContext context, WidgetRef ref) async {
    final home = ref.read(settingsProvider).home;
    final input = await showPlaceDialog(
      context,
      title: 'Home / office address',
      initialName: home?.label ?? 'Home',
      initialPlace: home,
      nameHint: 'Home or Office',
    );
    if (input == null) return;
    await ref
        .read(settingsProvider.notifier)
        .setHome(input.place.relabel(input.name));
  }

  Future<void> _editApiKey(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<_KeyResult>(
      context: context,
      builder: (_) => _ApiKeyDialog(hasKey: ref.read(apiKeyProvider) != null),
    );
    if (result == null) return;
    try {
      await ref.read(apiKeyProvider.notifier).set(result.key);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t save the key securely: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final apiKey = ref.watch(apiKeyProvider);
    final home = settings.home;
    final header = Theme.of(context).textTheme.titleSmall
        ?.copyWith(color: Theme.of(context).colorScheme.primary);

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(title, style: header),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: const [RefreshAllButton(settings: false)],
      ),
      body: PageListView(
        children: [
          const _MileageLogTile(),
          if (ref.watch(autoTripProvider).supported) ...[
            section('Automatic trips'),
            const _AutoTripsSection(),
          ],
          section('Google account'),
          const _GoogleAccountSection(),
          if (ref.watch(settingsProvider).spreadsheetId != null) ...[
            section('Business records'),
            const _RecordsSection(),
          ],
          if (ref.watch(settingsProvider).spreadsheetId != null) ...[
            section('Policies forms'),
            const PolicyFormsSettings(),
          ],
          TeamSection(section: section),
          BusinessSettingsSection(section: section),
          section('Stripe'),
          const StripeSettings(),
          section('Starting point'),
          ListTile(
            leading: home == null || home.isVerified
                ? const Icon(Icons.home_outlined)
                : Icon(
                    Icons.warning_amber,
                    color: Theme.of(context).colorScheme.error,
                  ),
            title: Text(home?.label ?? 'Home / office'),
            subtitle: Text(
              home == null
                  ? 'Not set'
                  : home.isVerified
                  ? home.address
                  : '${home.address}\nNot verified. Tap to pick it '
                        'from Google Maps.',
            ),
            isThreeLine: home != null && !home.isVerified,
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editHome(context, ref),
          ),
          section('Google Maps'),
          ListTile(
            leading: const Icon(Icons.key_outlined),
            title: const Text('API key'),
            subtitle: Text(
              apiKey == null
                  ? 'Not set. Needed for address search and driving '
                        'miles. See docs/GOOGLE_CLOUD_SETUP.md.'
                  : 'Saved on this device (ending '
                        '…${apiKey.substring(apiKey.length - 4)})',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editApiKey(context, ref),
          ),
          // One-time import of the business's data. Remove once done.
          section('Import'),
          ListTile(
            leading: const Icon(Icons.upload_file),
            title: const Text('Import clients and history'),
            subtitle: const Text(
              'From the import spreadsheet (Import template.xlsx)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const ImportPage())),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Opens the Mileage Log (trips, jobs, donation centers), with the job
/// status at a glance.
class _MileageLogTile extends ConsumerWidget {
  const _MileageLogTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = activeJob(
      ref.watch(jobsProvider),
      ref.read(clockProvider)(),
    );
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: ListTile(
        leading: Icon(
          running == null ? Icons.add_road : Icons.work,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: const Text('Mileage Log'),
        subtitle: Text(
          running == null
              ? 'Log trips, see time in sessions, and manage donation centers'
              : 'In a session since ${formatClock(running.start)}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const LogTripScreen())),
      ),
    );
  }
}

/// Turns arrival detection on/off and explains what it needs.
class _AutoTripsSection extends ConsumerWidget {
  const _AutoTripsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auto = ref.watch(autoTripProvider);
    final notifier = ref.read(autoTripProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    final String status;
    if (!auto.enabled) {
      status =
          'Off. When on, the phone logs your sessions, even with the app closed: '
          'arriving at a client starts one, and every drive is logged until '
          'you stop anywhere but a client, donation center or gas station. '
          'Works with Google Maps, Waze, or no navigation app.';
    } else if (!auto.permissionOk) {
      status =
          'Paused: location is not set to "Allow all the time". Tap to fix.';
    } else {
      status =
          'Watching ${auto.watching} '
          '${auto.watching == 1 ? 'place' : 'places'}. A stop counts after '
          '5 minutes. During a session the phone also watches for other stops '
          'to know when it ends.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          secondary: Icon(
            auto.enabled && auto.permissionOk
                ? Icons.share_location
                : Icons.location_off_outlined,
            color: auto.enabled && !auto.permissionOk ? scheme.error : null,
          ),
          title: const Text('Log trips automatically'),
          subtitle: Text(status),
          isThreeLine: true,
          value: auto.enabled,
          onChanged: (on) => on ? notifier.enable() : notifier.disable(),
        ),
        if (auto.enabled && !auto.permissionOk)
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: FilledButton(
              onPressed: notifier.enable,
              child: const Text('Allow location all the time'),
            ),
          ),
        if (auto.enabled && auto.skipped > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Text(
              '${auto.skipped} saved '
              '${auto.skipped == 1 ? 'place isn\'t' : 'places aren\'t'} '
              'watched because '
              '${auto.skipped == 1 ? 'it wasn\'t' : 'they weren\'t'} picked '
              'from Google Maps. Re-pick '
              '${auto.skipped == 1 ? 'it' : 'them'} to include '
              '${auto.skipped == 1 ? 'it' : 'them'}.',
              style: TextStyle(color: scheme.error),
            ),
          ),
        if (auto.message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Text(auto.message!, style: TextStyle(color: scheme.error)),
          ),
        if (auto.enabled)
          const Padding(
            padding: EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Text(
              'Samsung phones: also add Dunn Record Keeping under Settings → Battery '
              '→ Background usage limits → Never sleeping apps, so arrivals '
              'aren\'t delayed.',
            ),
          ),
        if (auto.enabled &&
            Theme.of(context).platform == TargetPlatform.android)
          ListTile(
            leading: const Icon(Icons.notifications_off_outlined),
            title: const Text('Hide the tracking notification'),
            subtitle: const Text(
              'Android shows a silent "Tracking this session" notification '
              'while it watches for stops. Turn it off here; tracking and '
              'the session started/ended notifications keep working.',
            ),
            trailing: const Icon(Icons.open_in_new),
            onTap: () async {
              final opened = await openTrackingNotificationSettings();
              if (!opened && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Couldn\'t open Android\'s settings. Tap and hold the '
                      'notification instead, then turn it off.',
                    ),
                  ),
                );
              }
            },
          ),
        ListTile(
          leading: const Icon(Icons.timeline),
          title: const Text('Tracking activity'),
          subtitle: const Text(
            'What the phone noticed: arrivals, departures, stops and '
            'sessions starting or ending',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const TrackingActivityPage(),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sign-in status and sync controls.
class _GoogleAccountSection extends ConsumerWidget {
  const _GoogleAccountSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    final notifier = ref.read(syncProvider.notifier);
    final spreadsheetId = ref.watch(
      settingsProvider.select((s) => s.spreadsheetId),
    );
    final scheme = Theme.of(context).colorScheme;
    // On a phone, buttons go under the text rather than beside it.
    final narrow = isNarrow(context);

    String syncedText() {
      final at = sync.lastSynced;
      if (at == null) return 'Not synced yet';
      return 'Synced at ${TimeOfDay.fromDateTime(at).format(context)}';
    }

    // Asks whether to start fresh or bring this device's data, then signs
    // in to the account picked.
    Future<void> switchAccount() async {
      final keepData = await showDialog<bool>(
        context: context,
        builder: (_) => _SwitchAccountDialog(email: sync.email),
      );
      if (keepData == null) return;
      await notifier.switchAccount(keepData: keepData);
    }

    // This device has data from an account: signing in to another one
    // from here should ask what to do with it (Switch account), not just
    // carry it over.
    final hasData = ref.read(localStoreProvider).dataAccount != null;
    final switchButton = Padding(
      padding: const EdgeInsets.fromLTRB(64, 0, 8, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: switchAccount,
          child: const Text('Switch account'),
        ),
      ),
    );

    switch (sync.phase) {
      case SyncPhase.unavailable:
        return const ListTile(
          enabled: false,
          leading: Icon(Icons.account_circle_outlined),
          title: Text('Sign in with Google'),
          subtitle: Text(
            'Not set up in this build (Google client IDs missing).',
          ),
        );
      case SyncPhase.signedOut:
        return Column(
          children: [
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: const Text('Sign in with Google'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Keeps your clients, payments and settings the same on '
                    'your phone and Mac, and keeps your business records '
                    'spreadsheet up to date.',
                  ),
                  if (narrow) ...[
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: notifier.signIn,
                      child: const Text('Sign in'),
                    ),
                  ],
                ],
              ),
              trailing: narrow
                  ? null
                  : FilledButton(
                      onPressed: notifier.signIn,
                      child: const Text('Sign in'),
                    ),
            ),
            if (sync.message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                child: Text(sync.message!),
              ),
            if (hasData) switchButton,
          ],
        );
      case SyncPhase.working:
        return ListTile(
          leading: const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          title: Text(sync.email ?? 'Google account'),
          subtitle: Text(sync.message ?? 'Syncing…'),
        );
      case SyncPhase.ready:
      case SyncPhase.error:
        final failed = sync.phase == SyncPhase.error;
        if (sync.expired) {
          return Column(
            children: [
              ListTile(
                leading: Icon(Icons.sync_problem, color: scheme.error),
                title: Text(sync.email ?? 'Google account'),
                // On a phone the button goes under the message.
                subtitle: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sync.message ?? ''),
                          const SizedBox(height: 8),
                          FilledButton(
                            onPressed: notifier.signIn,
                            child: const Text('Sign in again'),
                          ),
                        ],
                      )
                    : Text(sync.message ?? ''),
                trailing: narrow
                    ? null
                    : FilledButton(
                        onPressed: notifier.signIn,
                        child: const Text('Sign in again'),
                      ),
              ),
              if (hasData) switchButton,
            ],
          );
        }
        if (!sync.signedIn && failed) {
          return Column(
            children: [
              ListTile(
                leading: Icon(Icons.error_outline, color: scheme.error),
                title: const Text('Sign-in didn\'t work'),
                // On a phone the button goes under the message.
                subtitle: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sync.message ?? ''),
                          const SizedBox(height: 8),
                          FilledButton(
                            onPressed: notifier.signIn,
                            child: const Text('Try again'),
                          ),
                        ],
                      )
                    : Text(sync.message ?? ''),
                trailing: narrow
                    ? null
                    : FilledButton(
                        onPressed: notifier.signIn,
                        child: const Text('Try again'),
                      ),
              ),
              if (hasData) switchButton,
            ],
          );
        }
        return Column(
          children: [
            ListTile(
              leading: Icon(
                failed ? Icons.sync_problem : Icons.cloud_done_outlined,
                color: failed ? scheme.error : scheme.primary,
              ),
              title: Text(sync.email ?? 'Signed in'),
              subtitle: Text(failed ? (sync.message ?? '') : syncedText()),
              trailing: IconButton(
                tooltip: 'Sync now',
                icon: const Icon(Icons.sync),
                onPressed: notifier.syncNow,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              // At both ends; on a phone, on two lines.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (spreadsheetId != null)
                    TextButton.icon(
                      icon: const Icon(Icons.table_chart_outlined),
                      label: const Text('Open business records'),
                      onPressed: () => openLink(
                        Uri.parse(
                          'https://docs.google.com/spreadsheets/d/$spreadsheetId',
                        ),
                      ),
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: switchAccount,
                        child: const Text('Switch account'),
                      ),
                      TextButton(
                        onPressed: notifier.signOut,
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }
}

/// Asks whether to start fresh or bring this device's data to the new
/// account. Returns keepData, or null if cancelled.
class _SwitchAccountDialog extends StatefulWidget {
  const _SwitchAccountDialog({this.email});

  final String? email;

  @override
  State<_SwitchAccountDialog> createState() => _SwitchAccountDialogState();
}

class _SwitchAccountDialogState extends State<_SwitchAccountDialog> {
  bool? _keepData;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final old = widget.email ?? 'this account';
    return AlertDialog(
      title: const Text('Switch Google account'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You\'ll sign out of $old and pick another account, which '
              'gets its own business records spreadsheet. Nothing in '
              '$old\'s Drive or spreadsheet is changed.',
            ),
            const SizedBox(height: 12),
            RadioGroup<bool>(
              groupValue: _keepData,
              onChanged: (v) => setState(() => _keepData = v),
              child: const Column(
                children: [
                  RadioListTile<bool>(
                    value: false,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Start fresh'),
                    subtitle: Text(
                      'Erase clients, trips, sessions, payments and expenses '
                      'on this device. For moving from a test account to '
                      'the real one.',
                    ),
                  ),
                  RadioListTile<bool>(
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Bring this device\'s data'),
                    subtitle: Text(
                      'Copy clients, trips, sessions, payments and expenses '
                      'into the new account.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Kept either way: home address, donation centers and the Maps '
              'API key. Leads, Dunn Club sign-ups, signed policy docs and '
              'Calendar come from the new account: link its forms, and '
              'connect Drive and Calendar again. Do this on your phone and '
              'your Mac.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _keepData == null
              ? null
              : () => Navigator.pop(context, _keepData),
          child: Text(
            _keepData == false ? 'Erase and switch' : 'Switch account',
          ),
        ),
      ],
    );
  }
}

class _KeyResult {
  const _KeyResult(this.key);

  /// Null removes the saved key.
  final String? key;
}

class _ApiKeyDialog extends StatefulWidget {
  const _ApiKeyDialog({required this.hasKey});
  final bool hasKey;

  @override
  State<_ApiKeyDialog> createState() => _ApiKeyDialogState();
}

class _ApiKeyDialogState extends State<_ApiKeyDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final key = _controller.text.trim();
    if (key.length < 20 || key.contains(' ')) {
      setState(() => _error = 'That doesn\'t look like a Google API key.');
      return;
    }
    Navigator.pop(context, _KeyResult(key));
  }

  /// Asks first: without the key, addresses can't be searched and drives
  /// can't be measured, on every device.
  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove the Google Maps key?'),
        content: const Text(
          'Address search and drive measuring stop on every device until '
          'a key is added again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove key'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.pop(context, const _KeyResult(null));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Google Maps API key'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: widget.hasKey ? 'New key' : 'Key',
          helperText: 'Stored in this device\'s secure storage',
          errorText: _error,
        ),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        if (widget.hasKey)
          TextButton(onPressed: _remove, child: const Text('Remove key')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// What's in the business records spreadsheet, and a way to open it.
class _RecordsSection extends ConsumerWidget {
  const _RecordsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(settingsProvider).spreadsheetId!;
    return ListTile(
      leading: const Icon(Icons.table_chart_outlined),
      title: const Text('Dunn Record Keeping - Business Records'),
      subtitle: const Text(
        'A Google Sheet for taxes, kept up to date by the app: Mileage Log, '
        'Sessions, Payments (sessions, Dunn Club and other income), '
        'Expenses, and a Summary with income, expenses and the mileage '
        'deduction by month and category.',
      ),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: 'Open the spreadsheet',
        icon: const Icon(Icons.open_in_new),
        onPressed: () =>
            openLink(Uri.parse('https://docs.google.com/spreadsheets/d/$id')),
      ),
    );
  }
}
