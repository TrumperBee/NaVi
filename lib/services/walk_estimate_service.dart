import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;

import 'distance_calculator.dart';
import 'walking_directions_service.dart';

/// A single walking estimate between two points.
///
/// [distanceMeters] is the walking distance in metres and [duration] is the
/// walking time. [isApproximate] is true when the value is a straight-line
/// approximation: either the immediate pre-road preview, or a Mapbox
/// straight-line fallback because directions were unavailable.
///
/// [isRoadResult] distinguishes a resolved Mapbox answer from the temporary
/// preview, so the "Approximate route" note is only shown for a real fallback.
class WalkEstimate {
  final double distanceMeters;
  final Duration duration;
  final bool isApproximate;
  final bool isRoadResult;

  const WalkEstimate({
    required this.distanceMeters,
    required this.duration,
    required this.isApproximate,
    this.isRoadResult = false,
  });

  /// Leading "~" the UI writes before an approximate number.
  String get prefix => isApproximate ? '~' : '';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WalkEstimate &&
          runtimeType == other.runtimeType &&
          distanceMeters == other.distanceMeters &&
          duration == other.duration &&
          isApproximate == other.isApproximate &&
          isRoadResult == other.isRoadResult;

  @override
  int get hashCode =>
      Object.hash(distanceMeters, duration, isApproximate, isRoadResult);

  @override
  String toString() => 'WalkEstimate(${distanceMeters.round()} m, '
      '${duration.inSeconds} s, approximate: $isApproximate)';
}

/// Central walking-estimate service.
///
/// One source of truth for "how far / how long to walk" on the stage sheet,
/// Route Preview and Active Navigation, so the same pair of points always
/// shows the same numbers.
///
/// [estimate] first emits a straight-line preview (crow-flies distance × 1.3
/// to account for road detours) then, when the Mapbox walking directions
/// answer arrives, emits the road-based distance and the API's own duration.
/// [resolve] returns the road result directly, and [preview] the synchronous
/// straight-line value. All three share one cache, keyed by the same rounded
/// coordinates as [WalkingDirectionsService].
class WalkEstimateService {
  /// Process-wide instance used by the screens.
  static final WalkEstimateService shared = WalkEstimateService();

  /// Road detour factor applied to the straight-line preview.
  static const double straightLineFactor = 1.3;

  final WalkingDirectionsService _directions;

  WalkEstimateService({WalkingDirectionsService? directions})
      : _directions = directions ?? WalkingDirectionsService();

  /// Resolved estimates, keyed by rounded coordinate pair. Only road answers
  /// are cached; a fallback is retried next time because the network may be
  /// back.
  final Map<String, WalkEstimate> _cache = {};

  /// In-flight resolves, so two screens asking for the same walk share one
  /// request instead of racing two.
  final Map<String, Future<WalkEstimate>> _pending = {};

  /// Synchronous straight-line preview: crow-flies distance × 1.3, walked at
  /// the single shared pace ([DistanceCalculator.kWalkingSpeedMps]).
  WalkEstimate preview(LatLng from, LatLng to) {
    final direct = DistanceCalculator.distanceMeters(from, to);
    final distance = direct * straightLineFactor;
    return WalkEstimate(
      distanceMeters: distance,
      duration: Duration(
        seconds: (distance / DistanceCalculator.kWalkingSpeedMps).round(),
      ),
      isApproximate: true,
    );
  }

  /// Resolves the road-following estimate, using the shared directions cache.
  ///
  /// The road answer's distance and Mapbox duration are used as-is. When
  /// directions fail, the service returns its straight-line fallback, which
  /// stays marked approximate so the UI keeps the "~" and the
  /// "Approximate route" note.
  Future<WalkEstimate> resolve(LatLng from, LatLng to) {
    final key = _cacheKey(from, to);
    final cached = _cache[key];
    if (cached != null) return Future.value(cached);

    final pending = _pending[key];
    if (pending != null) return pending;

    final future = _directions.route(from, to).then((route) {
      final estimate = WalkEstimate(
        distanceMeters: route.distanceMeters,
        duration: Duration(seconds: route.durationSeconds.round()),
        isApproximate: route.approximate,
        isRoadResult: true,
      );
      if (!route.approximate) _cache[key] = estimate;
      _pending.remove(key);
      return estimate;
    }).catchError((Object _) {
      _pending.remove(key);
      // Keep the straight-line preview rather than failing the screen.
      return preview(from, to);
    });

    _pending[key] = future;
    return future;
  }

  /// Emits the straight-line preview immediately, then the resolved road
  /// estimate. Screens display the first with a leading "~" and replace it
  /// when the second arrives.
  Stream<WalkEstimate> estimate(LatLng from, LatLng to) async* {
    yield preview(from, to);
    yield await resolve(from, to);
  }

  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _pending.clear();
  }

  /// Same rounding as [WalkingDirectionsService] (~11 m) so both caches agree.
  static String _cacheKey(LatLng from, LatLng to) =>
      '${_round4(from)}|${_round4(to)}';

  static String _round4(LatLng p) =>
      '${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}';
}
