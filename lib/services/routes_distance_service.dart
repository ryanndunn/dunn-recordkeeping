import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/place.dart';
import 'distance_service.dart';
import 'pricing.dart';

/// A drive as Google maps it: how far, how long without traffic, and how
/// far past a free drive time (see [RouteMeasurer.measure]).
typedef RouteMeasure = ({double miles, int minutes, double extraMiles});

/// Measures drives: for travel fees and the phone's "time to leave".
abstract class RouteMeasurer {
  /// The drive from [from] to [to]; [extraMiles] is how far it goes past
  /// [freeSeconds] into the drive.
  Future<RouteMeasure> measure(Place from, Place to, {int freeSeconds = 0});
}

/// Real driving distance from Google Routes API (computeRoutes).
///
/// Asks for distance only, without live traffic, which keeps every call in
/// Google's "Compute Routes Essentials" tier (10,000 free per month).
class RoutesDistanceService implements DistanceService, RouteMeasurer {
  RoutesDistanceService({required this.apiKey, required this.client});

  final String apiKey;
  final http.Client client;

  static const _url =
      'https://routes.googleapis.com/directions/v2:computeRoutes';
  static const _metersPerMile = 1609.344;

  @override
  bool get isDemo => false;

  @override
  Future<double> drivingMiles(Place from, Place to) async {
    final route = await _route(from, to, 'routes.distanceMeters');
    // Zero is left out of Google's JSON, so a missing distance means 0 m.
    final meters = (route['distanceMeters'] as num?) ?? 0;
    return (meters / _metersPerMile * 10).round() / 10;
  }

  @override
  Future<RouteMeasure> measure(
    Place from,
    Place to, {
    int freeSeconds = 0,
  }) async {
    final route = await _route(
      from,
      to,
      'routes.distanceMeters,routes.duration,'
      'routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration',
    );
    final meters = (route['distanceMeters'] as num?) ?? 0;
    final steps = <RouteStep>[
      for (final leg in (route['legs'] as List?) ?? const [])
        for (final step in ((leg as Map)['steps'] as List?) ?? const [])
          (
            meters: (((step as Map)['distanceMeters'] as num?) ?? 0).toDouble(),
            seconds: _seconds(step['staticDuration']),
          ),
    ];
    return (
      miles: (meters / _metersPerMile * 10).round() / 10,
      minutes: (_seconds(route['duration']) / 60).round(),
      extraMiles: milesPast(steps, freeSeconds),
    );
  }

  /// "1234s" as seconds.
  static int _seconds(Object? v) =>
      int.tryParse('${v ?? '0s'}'.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

  /// The first route Google finds, with the fields in [fieldMask].
  Future<Map<String, dynamic>> _route(
    Place from,
    Place to,
    String fieldMask,
  ) async {
    final http.Response response;
    try {
      response = await client.post(
        Uri.parse(_url),
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask': fieldMask,
        },
        body: jsonEncode({
          'origin': waypoint(from),
          'destination': waypoint(to),
          'travelMode': 'DRIVE',
          'routingPreference': 'TRAFFIC_UNAWARE',
        }),
      );
    } catch (_) {
      throw const DistanceException(
        'Can\'t reach Google to measure the drive. Check your internet '
        'connection and try again.',
      );
    }

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw DistanceException(
        'Unexpected reply from Google (HTTP ${response.statusCode}).',
      );
    }

    if (response.statusCode != 200) {
      final googleMessage =
          (json['error'] as Map<String, dynamic>?)?['message'] as String? ?? '';
      throw DistanceException(switch (response.statusCode) {
        400 when googleMessage.contains('API key') =>
          'Google rejected the API key. Check it in Settings.',
        403 =>
          'This API key isn\'t allowed to use the Routes API. '
              'See docs/GOOGLE_CLOUD_SETUP.md steps 2 and 5.',
        429 => 'Too many distance lookups right now. Try again in a minute.',
        _ =>
          'Google couldn\'t measure the drive (HTTP '
                  '${response.statusCode}). $googleMessage'
              .trim(),
      });
    }

    final routes = (json['routes'] as List?) ?? const [];
    if (routes.isEmpty) {
      throw DistanceException(
        'Google found no driving route from '
        '${from.label} to ${to.label}.',
      );
    }
    return routes.first as Map<String, dynamic>;
  }

  /// Most precise description available: Google place ID, then
  /// coordinates, then the address text.
  static Map<String, dynamic> waypoint(Place p) {
    if (p.placeId != null) return {'placeId': p.placeId};
    if (p.hasCoordinates) {
      return {
        'location': {
          'latLng': {'latitude': p.lat, 'longitude': p.lng},
        },
      };
    }
    return {'address': p.address};
  }
}
