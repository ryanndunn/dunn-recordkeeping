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
import 'features/clients/client_page.dart' show ClientPage;
import 'features/payments/session_details_page.dart' show openSessionDetails;
import 'features/settings/team_section.dart' show askWhoseDevice;
import 'features/upcoming/day_overview.dart';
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

  /// In the order of the tab numbers in main_tab.dart: the bottom bar's
  /// four, then the header's two, then Settings.
  static const _pages = [
    ClientsScreen(),
    CalendarScreen(),
    PaymentsScreen(),
    ClubScreen(),
    UpcomingScreen(),
    LeadsScreen(),
    SettingsScreen(),
  ];

  /// The bottom-bar tab last open, shown under the header's tabs so the
  /// bar keeps its place (drawn as not selected while they're open).
  int _lastBottom = 0;

  /// Each tab has its own page stack, so the bottom bar stays on screen
  /// when a client page (or the Mileage Log) opens.
  final _tabs = [for (final _ in _pages) GlobalKey<NavigatorState>()];

  /// Every tap on a tab (bottom bar, header or gear) opens that tab's
  /// main page, not a page visited within it earlier.
  void _select(int i) {
    _tabs[i].currentState?.popUntil((r) => r.isFirst);
    if (i != _index) {
      setState(() {
        _index = i;
        if (i < bottomTabCount) _lastBottom = i;
      });
    }
  }

  /// The phone's back button: back within the tab, then to Clients, then
  /// out of the app.
  void _back() {
    final tab = _tabs[_index].currentState;
    if (tab != null && tab.canPop()) {
      tab.pop();
    } else if (_index != clientsTab) {
      setState(() => _index = _lastBottom = clientsTab);
    } else {
      SystemNavigator.pop();
    }
  }

  /// The day's overview. What's tapped in it opens on the Upcoming tab
  /// (a lead's consultation, on Leads).
  void _showDayOverview() {
    void onUpcoming(void Function(BuildContext tab) open) {
      _select(upcomingTab);
      final tab = _tabs[upcomingTab].currentContext;
      if (tab != null) open(tab);
    }

    showDayOverview(context, ref, (
      openSession: (row) => onUpcoming((tab) => openSessionDetails(tab, row)),
      openClient: (client) => onUpcoming(
        (tab) => Navigator.of(tab).push(
          MaterialPageRoute<void>(
            builder: (_) => ClientPage(clientId: client.id),
          ),
        ),
      ),
      openLeads: () => _select(leadsTab),
    ));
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
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: _AppHeader(
                index: _index,
                newLeads: newLeads,
                onSelect: _select,
                onOverview: _showDayOverview,
              ),
            ),
            // The header already keeps clear of the status bar, so the
            // pages' own top bars don't add that space again.
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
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
                                  onGenerateRoute: (_) =>
                                      MaterialPageRoute<void>(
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
            ),
          ],
        ),
      ),
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: _bottomBar(context),
      ),
    );
  }

  /// Clients, Calendar, Billing and Club. While a header tab or Settings
  /// is open, the bar still marks where you were, but drawn plainly so
  /// nothing on it looks selected.
  Widget _bottomBar(BuildContext context) {
    final onBar = _index < bottomTabCount;
    final bar = NavigationBar(
      selectedIndex: onBar ? _index : _lastBottom,
      onDestinationSelected: _select,
      destinations: [
        for (final d in _bottomDestinations)
          NavigationDestination(
            icon: Icon(d.icon),
            selectedIcon: Icon(onBar ? d.selected : d.icon),
            label: d.label,
          ),
      ],
    );
    if (onBar) return bar;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return NavigationBarTheme(
      data: theme.navigationBarTheme.copyWith(
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStatePropertyAll(
          IconThemeData(color: scheme.onSurfaceVariant),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
      child: bar,
    );
  }

  static const _bottomDestinations = [
    (icon: Icons.people_outline, selected: Icons.people, label: 'Clients'),
    (
      icon: Icons.calendar_month_outlined,
      selected: Icons.calendar_month,
      label: 'Calendar',
    ),
    (icon: Icons.payments_outlined, selected: Icons.payments, label: 'Billing'),
    (icon: Icons.groups_outlined, selected: Icons.groups, label: 'Club'),
  ];
}

/// Across the top of every page: the logo (back to Clients) on the left,
/// Upcoming and Leads on the right. The open one is highlighted like a
/// bottom-bar tab.
class _AppHeader extends StatelessWidget {
  const _AppHeader({
    required this.index,
    required this.newLeads,
    required this.onSelect,
    required this.onOverview,
  });

  final int index;
  final int newLeads;
  final ValueChanged<int> onSelect;

  /// Opens the day's overview (see [showDayOverview]).
  final VoidCallback onOverview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Clients',
                  excludeSemantics: true,
                  child: InkWell(
                    key: const Key('headerLogo'),
                    customBorder: const CircleBorder(),
                    onTap: () => onSelect(clientsTab),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Image.asset(
                        'assets/logo.png',
                        width: 40,
                        height: 40,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // On a narrow phone with large text, these shrink a little
                // rather than run off the edge.
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Upcoming, with a small light-blue day
                          // overview button joined to its left side: one
                          // outlined pill, like a split button.
                          Container(
                            height: 40,
                            clipBehavior: Clip.antiAlias,
                            decoration: ShapeDecoration(
                              shape: StadiumBorder(
                                side: BorderSide(color: scheme.outlineVariant),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: const Key('headerDay'),
                                  tooltip: 'Day overview',
                                  onPressed: onOverview,
                                  icon: const Icon(Icons.today, size: 18),
                                  style: IconButton.styleFrom(
                                    backgroundColor: scheme.tertiaryContainer,
                                    foregroundColor: scheme.onTertiaryContainer,
                                    fixedSize: const Size(34, 40),
                                    minimumSize: const Size(34, 40),
                                    padding: const EdgeInsets.only(left: 4),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    shape: const RoundedRectangleBorder(),
                                  ),
                                ),
                                _HeaderTab(
                                  key: const Key('headerUpcoming'),
                                  joinedLeft: true,
                                  icon: Icons.event_note_outlined,
                                  selectedIcon: Icons.event_note,
                                  label: 'Upcoming',
                                  selected: index == upcomingTab,
                                  onTap: () => onSelect(upcomingTab),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          _HeaderTab(
                            key: const Key('headerLeads'),
                            icon: Icons.mark_email_unread_outlined,
                            selectedIcon: Icons.mark_email_unread,
                            label: 'Leads',
                            badge: newLeads,
                            selected: index == leadsTab,
                            onTap: () => onSelect(leadsTab),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderTab extends StatelessWidget {
  const _HeaderTab({
    super.key,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.joinedLeft = false,
  });

  /// Sits in a pill with the day-overview button, which shapes it.
  final bool joinedLeft;

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          backgroundColor: selected ? scheme.secondaryContainer : null,
          // Joined: the pill around both rounds the ends.
          shape: joinedLeft
              ? const RoundedRectangleBorder()
              : const StadiumBorder(),
          padding: EdgeInsets.only(left: joinedLeft ? 8 : 12, right: 12),
        ),
        icon: Badge(
          // Sits on the icon, clear of the label.
          offset: const Offset(-10, -6),
          isLabelVisible: badge > 0,
          label: Text('$badge'),
          child: Icon(selected ? selectedIcon : icon),
        ),
        label: Text(label),
      ),
    );
  }
}
