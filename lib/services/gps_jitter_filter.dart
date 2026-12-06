import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;

import 'distance_calculator.dart';

/// Shared GPS filter used by every live-location consumer.
///
/// Combines accuracy gating, speed-based freeze and distance jitter
/// filtering into a single rule set so the dot never jumps while stationary
/// but genuine movement is never delayed by more than one fix.
///
/// Rules, in order:
///  a. The first fix is always accepted.
///  b. Reject any fix whose accuracy is worse than 100 m.
///  c. moved = distance from last accepted fix; minMove = accuracy clamped
///     between 5 m and 30 m.
///  d. speed >= 1.5 m/s → really moving: accept if moved >= 5 m.
///  e. speed < 0.6 m/s (or unknown and moved < minMove) → stationary:
///     reject unless moved > minMove * 1.5.
///  f. Otherwise: accept if moved > minMove.
///  g. Safety valve: if nothing accepted for 20 s and moved > minMove,
///     accept.
class GpsFilter {
  static const double defaultMinimumDistanceMeters = 5;

  /// Fixes with accuracy worse than this are always rejected.
  static const double maxAccuracyMeters = 100;

  /// At or above this speed the user is really moving.
  static const double movingSpeedMps = 1.5;

  /// Below this speed the user is treated as stationary.
  static const double stationarySpeedMps = 0.6;

  /// Safety valve: accept if nothing has been accepted for this long.
  static const Duration safetyValveSeconds = Duration(seconds: 20);

  final double minimumDistanceMeters;
  LatLng? _lastAccepted;
  DateTime? _lastAcceptedAt;

  GpsFilter({this.minimumDistanceMeters = defaultMinimumDistanceMeters});

  LatLng? get lastAccepted => _lastAccepted;

  /// Seeds the filter with a known position (used for the safety valve).
  void seed(Position position) {
    _lastAccepted = LatLng(position.latitude, position.longitude);
    _lastAcceptedAt = position.timestamp;
  }

  /// Seeds the filter with a known location but no timestamp (safety valve
  /// disabled until the first real fix is accepted).
  void seedLocation(LatLng point) {
    _lastAccepted = point;
    _lastAcceptedAt = null;
  }

  void reset() {
    _lastAccepted = null;
    _lastAcceptedAt = null;
  }

  /// Returns true only when [position] should be applied.
  bool shouldAccept(Position position) {
    // Rule (a): first fix is always accepted.
    final last = _lastAccepted;
    if (last == null) {
      seed(position);
      return true;
    }

    // Rule (b): reject fixes with accuracy worse than 100 m.
    final accuracy = position.accuracy;
    if (accuracy > maxAccuracyMeters) return false;

    // Rule (c): distance moved and clamped minimum move.
    final candidate = LatLng(position.latitude, position.longitude);
    final moved = DistanceCalculator.distanceMeters(last, candidate);
    final minMove = accuracy.clamp(5.0, 30.0);

    // Rule (g): safety valve — accept if nothing accepted for 20 s and
    // moved > minMove.
    final now = position.timestamp;
    if (_lastAcceptedAt != null &&
        now.difference(_lastAcceptedAt!) > safetyValveSeconds &&
        moved > minMove) {
      seed(position);
      return true;
    }

    final speed = position.speed;

    bool accept;
    // Rule (d): really moving — accept if moved at least 5 m.
    if (speed >= movingSpeedMps) {
      accept = moved >= 5.0;
    }
    // Rule (e): stationary (slow speed) — reject unless moved > minMove * 1.5.
    else if (speed >= 0.0 && speed < stationarySpeedMps) {
      accept = moved > minMove * 1.5;
    }
    // Speed unknown (negative): stationary only if moved < minMove.
    else if (speed < 0.0) {
      if (moved < minMove) {
        accept = moved > minMove * 1.5;
      } else {
        // Rule (f): otherwise accept if moved > minMove.
        accept = moved > minMove;
      }
    }
    // Rule (f): speed between 0.6 and 1.5 — accept if moved > minMove.
    else {
      accept = moved > minMove;
    }

    if (accept) seed(position);
    return accept;
  }
}
