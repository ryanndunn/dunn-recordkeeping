import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A page asking the app to open one of its main tabs (0: Clients),
/// back on its main page. The app shell does it, then clears this.
final mainTabRequestProvider = NotifierProvider<MainTabRequest, int?>(
  MainTabRequest.new,
);

class MainTabRequest extends Notifier<int?> {
  @override
  int? build() => null;

  void open(int tab) => state = tab;
  void done() => state = null;
}

/// The Clients tab.
const clientsTab = 0;

/// The Calendar tab.
const calendarTab = 1;

/// The Billing tab.
const billingTab = 2;

/// The Club tab.
const clubTab = 3;

/// The tabs on the bottom bar come first; the rest open from the header
/// (Upcoming, Leads) or the gear by the refresh button (Settings).
const bottomTabCount = 4;

/// The Upcoming tab: sessions and consultations booked ahead.
const upcomingTab = 4;

/// The Leads tab.
const leadsTab = 5;

/// Settings.
const settingsTab = 6;
