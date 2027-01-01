import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/main_tab.dart';
import '../state/providers.dart';
import '../state/refresh_all.dart';

/// Refreshes everything (see [RefreshAllNotifier.run]). Shown at the top
/// of every page; spins while a refresh is running. Followed by a gear
/// that opens Settings, except on Settings' own pages.
class RefreshAllButton extends ConsumerWidget {
  const RefreshAllButton({super.key, this.onDone, this.settings = true});

  /// Called after refreshing, for a page that keeps its own copy of
  /// something.
  final VoidCallback? onDone;

  /// Whether the Settings gear follows the button.
  final bool settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refresh = _refresh(context, ref);
    if (!settings) return refresh;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        refresh,
        IconButton(
          key: const Key('openSettings'),
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () =>
              ref.read(mainTabRequestProvider.notifier).open(settingsTab),
        ),
      ],
    );
  }

  Widget _refresh(BuildContext context, WidgetRef ref) {
    final running = ref.watch(refreshAllProvider);
    return IconButton(
      tooltip: 'Refresh',
      icon: running
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      onPressed: running
          ? null
          : () async {
              final messenger = ScaffoldMessenger.of(context);
              await ref.read(refreshAllProvider.notifier).run();
              onDone?.call();
              // Say when syncing didn't work, rather than look refreshed.
              final sync = ref.read(syncProvider);
              final problem = switch (sync.phase) {
                SyncPhase.error => sync.message,
                SyncPhase.signedOut =>
                  'Not signed in to Google, so nothing syncs with your other '
                      'device. Sign in from Settings.',
                _ => null,
              };
              if (problem != null) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(problem),
                    duration: const Duration(seconds: 8),
                    showCloseIcon: true,
                  ),
                );
              }
            },
    );
  }
}
