import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'background/job_watcher.dart';
import 'features/calendar/calendar_screen.dart';
import 'features/club/club_screen.dart';
import 'features/clients/clients_screen.dart';
import 'features/leads/leads_screen.dart';
import 'features/payments/payments_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/team_section.dart' show askWhoseDevice;
import 'features/upcoming/upcoming_screen.dart';
import 'state/calendar_provider.dart';
import 'state/leads_provider.dart';
import 'state/main_tab.dart';
import 'state/providers.dart';
import 'state/session_alarms_provider.dart';
import 'state/session_calendar.dart';
import 'state/stripe_provider.dart';
import 'state/team_provider.dart';
import 'state/travel_measures.dart';

class MileageApp extends StatelessWidget {
  const MileageApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2E7D32);
    // Titles line up on the left everywhere (the Mac centers them by
    // default).
    const appBar = AppBarTheme(centerTitle: false);
    // Dialogs come closer to the sides of a phone screen (the default
    // leaves 40 on each side), so their text has room. Wider windows
    // aren't affected: dialogs are narrower than the window there.
    const dialog = DialogThemeData(
      insetPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    );
    return MaterialApp(
      title: 'Dunn Record Keeping',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: seed,
        appBarTheme: appBar,
        dialogTheme: dialog,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        appBarTheme: appBar,
        dialogTheme: dialog,
      ),
      home: const HomeShell(),
    );
  }
}

/// Shown at the top of every page while this device's Google sign-in has
/// expired or couldn't be restored, since nothing syncs until you sign in
/// again.
class SignInExpiredBanner extends ConsumerWidget {
  const SignInExpiredBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    if (!sync.expired) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.sync_problem, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'This device isn\'t signed in to Google, so nothing is '
                  'syncing with your other device. Sign in again.',
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => ref.read(syncProvider.notifier).signIn(),
                child: const Text('Sign in'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;
  late final AppLifecycleListener _lifecycle;
  Timer? _inboxTimer;
  Timer? _clientsTimer;

  @override
  void initState() {
    super.initState();
    // Sign back in to Google (no UI), pick up settings from the other
    // device, add trips detected while the app was closed, and re-check
    // automatic trips. Repeat whenever the app comes back to the front.
    Future.microtask(() async {
      await _catchUp();
      await ref.read(autoTripProvider.notifier).refresh();
      await syncJobWatcher(ref.read(localStoreProvider));
      await ref.read(syncProvider.notifier).restore();
      await _sessionsCatchUp(startup: true);
      await _askWhosePhone();
    });
    _lifecycle = AppLifecycleListener(
      onResume: () async {
        await _catchUp();
        await ref.read(autoTripProvider.notifier).refresh();
        await syncJobWatcher(ref.read(localStoreProvider));
        await ref.read(syncProvider.notifier).syncNow();
        await ref.read(stripeProvider.notifier).watch();
        await _sessionsCatchUp();
      },
    );
    // Arrivals detected while the app is open show up within a minute, and
    // bills paid through Stripe within a couple of minutes.
    _inboxTimer = Timer.periodic(const Duration(minutes: 1), (_) async {
      await _catchUp();
      await ref.read(stripeProvider.notifier).watch();
    });
  }

  /// Adds trips and job changes made in the background.
  Future<void> _catchUp() async {
    await ref.read(jobsProvider.notifier).refresh();
    await ref.read(tripsProvider.notifier).mergeInbox();
  }

  /// Booked sessions: at [startup], loads the calendar (to spot booked
  /// consultations and sessions missing from it). Then puts sessions
  /// waiting for calendar access on it, sets the phone's reminders for
  /// the coming week, and measures drives for the travel fee.
  Future<void> _sessionsCatchUp({bool startup = false}) async {
    Future<void> quietly(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {
        // Tried again on the next start, resume or change.
      }
    }

    if (startup) {
      final now = ref.read(clockProvider)();
      final today = DateTime(now.year, now.month, now.day);
      await quietly(
        () => ref
            .read(calendarProvider.notifier)
            .show(today, today.add(const Duration(days: 28))),
      );
    }
    if (startup) {
      await quietly(
        () => ref.read(sessionCalendarProvider.notifier).retitleOnce(),
      );
    }
    await quietly(() => ref.read(sessionCalendarProvider.notifier).flush());
    await quietly(() => ref.read(sessionAlarmsProvider).reschedule());
    await quietly(() => ref.read(travelMeasuresProvider).run());
  }

  /// Clients changed (here or synced from the other device): set the
  /// reminders again and measure new addresses, once things settle.
  void _clientsChanged() {
    _clientsTimer?.cancel();
    _clientsTimer = Timer(const Duration(seconds: 3), () async {
      await ref.read(sessionAlarmsProvider).reschedule();
      await ref.read(travelMeasuresProvider).run();
    });
  }

  @override
  void dispose() {
    _inboxTimer?.cancel();
    _clientsTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  static const _pages = [
    ClientsScreen(),
    UpcomingScreen(),
    LeadsScreen(),
    ClubScreen(),
    CalendarScreen(),
    PaymentsScreen(),
    SettingsScreen(),
  ];

  /// Each tab has its own page stack, so the bottom bar stays on screen
  /// when a client page (or the Mileage Log) opens.
  final _tabs = [for (final _ in _pages) GlobalKey<NavigatorState>()];

  /// Every tap on the bottom bar opens that tab's main page, not a page
  /// visited within it earlier.
  void _select(int i) {
    _tabs[i].currentState?.popUntil((r) => r.isFirst);
    if (i != _index) setState(() => _index = i);
  }

  /// The phone's back button: back within the tab, then to Clients, then
  /// out of the app.
  void _back() {
    final tab = _tabs[_index].currentState;
    if (tab != null && tab.canPop()) {
      tab.pop();
    } else if (_index != 0) {
      setState(() => _index = 0);
    } else {
      SystemNavigator.pop();
    }
  }

  bool _asking = false;

  /// On a phone, once there's a team: whose phone it is (asked once).
  Future<void> _askWhosePhone() async {
    if (_asking || !mounted) return;
    if (Theme.of(context).platform != TargetPlatform.android) return;
    _asking = true;
    try {
      await askWhoseDevice(context, ref);
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final newLeads = ref.watch(openLeadsProvider).length;
    // The team came in from the other device, or was just set up.
    ref.listen(teamProvider, (before, now) {
      if ((before?.isEmpty ?? true) && now.isNotEmpty) _askWhosePhone();
    });
    ref.listen(addressesProvider, (_, _) => _clientsChanged());
    // A page asked for a main tab (All clients, from a client's page).
    ref.listen(mainTabRequestProvider, (_, tab) {
      if (tab == null) return;
      _select(tab);
      ref.read(mainTabRequestProvider.notifier).done();
    });
    ref.listen(
      settingsProvider.select(
        (s) => (
          s.home,
          s.business.travelOn,
          s.business.travelFrom,
          s.business.freeDriveMinutes,
          s.business.leaveBufferMinutes,
          s.business.wrapUpMinutes,
        ),
      ),
      (_, _) => _clientsChanged(),
    );
    // A bill just paid through Stripe: say so, wherever you are.
    ref.listen(stripePaidNoticesProvider, (_, notices) {
      if (notices.isEmpty) return;
      final messenger = ScaffoldMessenger.of(context);
      for (final n in notices) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(n),
            duration: const Duration(seconds: 8),
            showCloseIcon: true,
          ),
        );
      }
      Future.microtask(
        () => ref.read(stripePaidNoticesProvider.notifier).clear(),
      );
    });
    return Scaffold(
      body: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Column(
          children: [
            const SignInExpiredBanner(),
            Expanded(
              child: IndexedStack(
                index: _index,
                children: [
                  for (var i = 0; i < _pages.length; i++)
                    // Tabs out of sight keep their place but stop
                    // animating and rebuilding; they catch up when shown.
                    TickerMode(
                      enabled: i == _index,
                      child: HeroControllerScope.none(
                        child: Navigator(
                          key: _tabs[i],
                          onGenerateRoute: (_) => MaterialPageRoute<void>(
                            builder: (_) => _pages[i],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      // Seven labels share a phone's width: with large text they'd break
      // mid-word ("Calend-ar"), so they stop growing a little past normal.
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.1,
        child: _fitLabels(context, _navigationBar(newLeads)),
      ),
    );
  }

  /// On a phone, seven labels are tight ("Upcoming" would break onto two
  /// lines): their letters close up a little, and get a touch smaller on
  /// the narrowest phones. Same colors as usual.
  Widget _fitLabels(BuildContext context, Widget bar) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 440) return bar;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.textTheme.labelMedium!.copyWith(
      letterSpacing: 0,
      fontSize: width < 380 ? 11 : null,
    );
    return NavigationBarTheme(
      data: theme.navigationBarTheme.copyWith(
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => base.copyWith(
            color: states.contains(WidgetState.disabled)
                ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
                : states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      child: bar,
    );
  }

  Widget _navigationBar(int newLeads) => NavigationBar(
    selectedIndex: _index,
    onDestinationSelected: _select,
    destinations: [
      const NavigationDestination(
        icon: Icon(Icons.people_outline),
        selectedIcon: Icon(Icons.people),
        label: 'Clients',
      ),
      const NavigationDestination(
        icon: Icon(Icons.event_note_outlined),
        selectedIcon: Icon(Icons.event_note),
        label: 'Upcoming',
      ),
      NavigationDestination(
        icon: Badge(
          isLabelVisible: newLeads > 0,
          label: Text('$newLeads'),
          child: const Icon(Icons.mark_email_unread_outlined),
        ),
        selectedIcon: Badge(
          isLabelVisible: newLeads > 0,
          label: Text('$newLeads'),
          child: const Icon(Icons.mark_email_unread),
        ),
        label: 'Leads',
      ),
      const NavigationDestination(
        icon: Icon(Icons.groups_outlined),
        selectedIcon: Icon(Icons.groups),
        label: 'Club',
      ),
      const NavigationDestination(
        icon: Icon(Icons.calendar_month_outlined),
        selectedIcon: Icon(Icons.calendar_month),
        label: 'Calendar',
      ),
      const NavigationDestination(
        icon: Icon(Icons.payments_outlined),
        selectedIcon: Icon(Icons.payments),
        label: 'Billing',
      ),
      const NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        selectedIcon: Icon(Icons.settings),
        label: 'Settings',
      ),
    ],
  );
}
