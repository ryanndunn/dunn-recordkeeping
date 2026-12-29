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
