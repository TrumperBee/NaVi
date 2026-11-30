import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'mapbox_config.dart';
import 'mapbox_token_diagnostics.dart';

/// One Car leg resolved against the real road network.
class DrivingRoute {
  /// Road-following geometry. Starts at the exact origin and ends at the exact
  /// destination so the drawn line touches the user's puck and the pin.
  final List<LatLng> points;

  /// Road distance in metres, as reported by the directions API.
  final double distanceMeters;

  /// Estimated driving time in seconds.
  final double durationSeconds;

  /// True when the geometry is the straight-line fallback (no token, network
  /// failure, timeout or a malformed response) rather than a real route.
  final bool approximate;

  const DrivingRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.approximate,
  });
}

/// Road-following Car geometry from the Mapbox Directions driving profile.
///
/// Mirrors the walking directions service's contract but never decides transit
/// routing: it only answers "how do I drive from A to B on real roads?".
/// Failures are always logged and fall back to an approximate straight line.
class DrivingDirectionsService {
  static String get baseUrl => '${MapboxConfig.directionsBaseUrl}/driving';

  static const Duration requestTimeout = Duration(seconds: 5);

  /// Fallback city driving speed (~30 km/h) used only when the API cannot give
  /// a duration or when the request fails entirely.
  static const double fallbackSpeedMs = 8.33;

  final String? _accessToken;
  final http.Client _client;
  final Map<String, DrivingRoute> _cache = {};

  DrivingDirectionsService({String? accessToken, http.Client? client})
      : _accessToken = accessToken,
        _client = client ?? http.Client();

  @visibleForTesting
  int get cacheSize => _cache.length;

  @visibleForTesting
  void clearCache() => _cache.clear();

  /// Resolves the shortest road-following driving route between two points.
  ///
  /// Cached by start/end rounded to 4 decimals (~11 m). Only real answers are
  /// cached; a fallback is retried next time in case the network recovered.
  Future<DrivingRoute> route(LatLng from, LatLng to) async {
    final key = _cacheKey(from, to);
    final cached = _cache[key];
    if (cached != null) return cached;

    final direct = _distanceBetween(from, to);
    if (direct < 1.0) {
      return DrivingRoute(
        points: [from, to],
        distanceMeters: direct,
        durationSeconds: direct / fallbackSpeedMs,
        approximate: false,
      );
    }

    final token = await _token();
    if (token.isEmpty) {
      MapboxTokenDiagnostics.logMissingTokenOnce();
      return _straightLine(from, to);
    }

    final url = Uri.parse(
      '$baseUrl/${_coord(from)};${_coord(to)}'
      '?geometries=geojson'
      '&overview=full'
      '&alternatives=true'
      '&access_token=$token',
    );

    try {
      final response = await _client.get(url).timeout(requestTimeout);
      if (response.statusCode != 200) {
        _logFailure(from, to, 'HTTP ${response.statusCode}');
        return _straightLine(from, to);
      }
      final parsed = _parse(response.body, from, to);
      if (parsed == null) {
        _logFailure(from, to, 'unparseable response');
        return _straightLine(from, to);
      }
      _cache[key] = parsed;
      return parsed;
    } on TimeoutException {
      _logFailure(from, to, 'timed out after ${requestTimeout.inSeconds}s');
      return _straightLine(from, to);
    } catch (e) {
      _logFailure(from, to, '$e');
      return _straightLine(from, to);
    }
  }

  String? _resolvedToken;

  static bool get _isTestProcess =>
      Platform.environment['FLUTTER_TEST'] == 'true';

  Future<String> _token() async {
    final override = _accessToken;
    if (override != null) return override;
    if (_isTestProcess) return '';
    return _resolvedToken ??= MapboxConfig.accessToken;
  }

  /// Picks the shortest usable route from Mapbox's alternatives.
  DrivingRoute? _parse(String body, LatLng from, LatLng to) {
    final dynamic decoded;
    try {
      decoded = json.decode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;

    final routes = decoded['routes'];
    if (routes is! List || routes.isEmpty) return null;

    DrivingRoute? shortest;
    for (final rawRoute in routes) {
      if (rawRoute is! Map<String, dynamic>) continue;
      final geometry = rawRoute['geometry'];
      if (geometry is! Map<String, dynamic>) continue;
      final coordinates = geometry['coordinates'];
      if (coordinates is! List || coordinates.length < 2) continue;

      final points = <LatLng>[];
      for (final raw in coordinates) {
        if (raw is! List || raw.length < 2) continue;
        final lng = (raw[0] as num).toDouble();
        final lat = (raw[1] as num).toDouble();
        points.add(LatLng(lat, lng));
      }
      if (points.length < 2) continue;

      final pinned = _pinEndpoints(points, from, to);
      final distance = (rawRoute['distance'] as num?)?.toDouble() ??
          _pathLength(pinned);
      final duration = (rawRoute['duration'] as num?)?.toDouble() ??
          (distance / fallbackSpeedMs);

      final candidate = DrivingRoute(
        points: pinned,
        distanceMeters: distance,
        durationSeconds: duration,
        approximate: false,
      );
      if (shortest == null || candidate.distanceMeters < shortest.distanceMeters) {
        shortest = candidate;
      }
    }
    return shortest;
  }

  List<LatLng> _pinEndpoints(List<LatLng> points, LatLng from, LatLng to) {
    final result = List<LatLng>.of(points);
    if (_samePoint(result.first, from)) {
      result[0] = from;
    } else {
      result.insert(0, from);
    }
    if (_samePoint(result.last, to)) {
      result[result.length - 1] = to;
    } else {
      result.add(to);
    }
    return result;
  }

  DrivingRoute _straightLine(LatLng from, LatLng to) {
    final distance = _distanceBetween(from, to);
    return DrivingRoute(
      points: [from, to],
      distanceMeters: distance,
      durationSeconds: distance / fallbackSpeedMs,
      approximate: true,
    );
  }

  void _logFailure(LatLng from, LatLng to, String reason) {
    debugPrint('[DRIVE] directions failed (${_coord(from)} -> ${_coord(to)}): '
        '$reason - falling back to a straight line');
  }

  static String _cacheKey(LatLng from, LatLng to) =>
      '${_round4(from)}|${_round4(to)}';

  static String _round4(LatLng p) =>
      '${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}';

  static String _coord(LatLng p) =>
      '${p.longitude.toStringAsFixed(6)},${p.latitude.toStringAsFixed(6)}';

  static bool _samePoint(LatLng a, LatLng b) =>
      (a.latitude - b.latitude).abs() < 1e-5 &&
      (a.longitude - b.longitude).abs() < 1e-5;

  static double _pathLength(List<LatLng> points) {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += _distanceBetween(points[i - 1], points[i]);
    }
    return total;
  }

  static double _distanceBetween(LatLng a, LatLng b) {
    const earthRadius = 6371000.0;
    const degToRad = math.pi / 180;
    final dLat = (b.latitude - a.latitude) * degToRad;
    final dLng = (b.longitude - a.longitude) * degToRad;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(a.latitude * degToRad) *
            math.cos(b.latitude * degToRad) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * earthRadius * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }
}
