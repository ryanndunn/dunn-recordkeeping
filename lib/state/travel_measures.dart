import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/place.dart';
import '../models/saved_address.dart';
import 'providers.dart';

final travelMeasuresProvider = Provider<TravelMeasures>(TravelMeasures.new);

/// Whether [client]'s drive from [from] to their main address needs
/// measuring: never measured, or the address, starting point or free
/// drive time changed.
bool needsTravelMeasure(SavedAddress client, String from, int freeMinutes) {
  if (client.status == ClientStatus.archived) return false;
  return _stale(client.address, client.travel, from, freeMinutes);
}

/// The same for one of [client]'s other addresses.
bool needsLocationMeasure(
  SavedAddress client,
  ClientLocation l,
  String from,
  int freeMinutes,
) {
  if (client.status == ClientStatus.archived) return false;
  return _stale(l.address, l.travel, from, freeMinutes);
}

bool _stale(String to, TravelMeasure? t, String from, int freeMinutes) {
  if (to.trim().isEmpty || from.trim().isEmpty) return false;
  return t == null ||
      t.backMinutes == null ||
      t.from != from ||
      t.to != to ||
      t.freeMinutes != freeMinutes;
}

/// Measures each client's drives to and from the travel fee's starting
/// point (minutes there and back, and miles) and keeps them on the client,
/// for the travel fee. Runs when the app starts and whenever
/// addresses or the travel settings change; only drives not measured yet
/// are asked of Google.
class TravelMeasures {
  TravelMeasures(this._ref);

  final Ref _ref;
  bool _busy = false;
  bool _again = false;

  /// Drives Google couldn't measure while the app was open (client and
  /// address), so they aren't asked about again until it's restarted.
  final _failed = <String>{};

  Future<void> run() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        await _run();
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  Future<void> _run() async {
    final measurer = _ref.read(routeMeasurerProvider);
    if (measurer == null) return;
    final biz = _ref.read(settingsProvider).business;
    if (!biz.travelOn) return;
    final from = biz.travelFrom;
    final free = biz.freeDriveMinutes;
    final start = Place(label: from, address: from);
    // Each client's main address (null) and other addresses (their IDs).
    final waiting = [
      for (final c in _ref.read(addressesProvider)) ...[
        if (needsTravelMeasure(c, from, free) &&
            !_failed.contains('${c.id}|${c.address}'))
          (c.id, null),
        for (final l in c.locations)
          if (needsLocationMeasure(c, l, from, free) &&
              !_failed.contains('${c.id}|${l.address}'))
            (c.id, l.id),
      ],
    ];
    SavedAddress? latest(String id) =>
        _ref.read(addressesProvider).where((c) => c.id == id).firstOrNull;
    ClientLocation? locationOf(SavedAddress c, String? id) =>
        id == null ? null : c.locations.where((l) => l.id == id).firstOrNull;
    for (final (id, locationId) in waiting) {
      final c = latest(id);
      if (c == null) continue;
      final l = locationOf(c, locationId);
      if (locationId != null && l == null) continue;
      if (l == null
          ? !needsTravelMeasure(c, from, free)
          : !needsLocationMeasure(c, l, from, free)) {
        continue;
      }
      final address = l?.address ?? c.address;
      try {
        // There and back: the fee is on the average of the two.
        final there = await measurer.measure(start, c.placeAt(l));
        final back = await measurer.measure(c.placeAt(l), start);
        final travel = TravelMeasure(
          from: from,
          to: address,
          minutes: there.minutes,
          miles: there.miles,
          backMinutes: back.minutes,
          freeMinutes: free,
        );
        // Saved onto the client as it is now, if the address is the same.
        final now = latest(id);
        if (now == null) continue;
        if (locationId == null) {
          if (now.address != address) continue;
          await _ref
              .read(addressesProvider.notifier)
              .replace(now.copyWith(travel: travel));
        } else {
          final nowL = locationOf(now, locationId);
          if (nowL == null || nowL.address != address) continue;
          await _ref
              .read(addressesProvider.notifier)
              .replace(
                now.copyWith(
                  locations: [
                    for (final x in now.locations)
                      x.id == locationId ? x.copyWith(travel: travel) : x,
                  ],
                ),
              );
        }
      } catch (e) {
        // Offline or a bad address: tried again when the app restarts.
        _failed.add('$id|$address');
        debugPrint('Dunn Record Keeping: measuring ${c.name} failed: $e');
      }
    }
  }
}
