import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/services/gps_jitter_filter.dart';

const _origin = LatLng(-1.2833, 36.8167);

LatLng _north(LatLng point, double meters) => LatLng(
      point.latitude + meters / 111194.92664455873,
      point.longitude,
    );

Position _position({
  required LatLng latLng,
  double accuracy = 10.0,
  double speed = 0.0,
  DateTime? timestamp,
}) {
  return Position(
    latitude: latLng.latitude,
    longitude: latLng.longitude,
    timestamp: timestamp ?? DateTime.now(),
    accuracy: accuracy,
    altitude: 0.0,
    altitudeAccuracy: 0.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: speed,
    speedAccuracy: 0.0,
  );
}

void main() {
  group('GpsFilter', () {
    test('accepts the first fix', () {
      final filter = GpsFilter();
      final pos = _position(latLng: _origin, accuracy: 10.0, speed: 0.0);

      expect(filter.shouldAccept(pos), isTrue);
      expect(filter.lastAccepted, _origin);
    });

    test('ignores fixes under minMove and keeps the last accepted point',
        () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final jitter = _position(latLng: _north(_origin, 4.9), accuracy: 10.0);

      expect(filter.shouldAccept(jitter), isFalse);
      expect(filter.lastAccepted, _origin);

      // A second small move must be measured from the original accepted fix,
      // not from the jitter that was ignored.
      expect(
          filter.shouldAccept(_position(latLng: _north(_origin, 1.0))),
          isFalse);
    });

    test('accepts a move of at least minMove', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      // speed = 2.0 → rule (d): accept if moved >= 5 m. moved = 5.1 m.
      final moved = _position(
          latLng: _north(_origin, 5.1), accuracy: 10.0, speed: 2.0);

      expect(filter.shouldAccept(moved), isTrue);
      expect(filter.lastAccepted!.latitude, closeTo(moved.latitude, 1e-10));
    });

    test('reset lets the same coordinate be accepted again', () {
      final filter = GpsFilter()
        ..seed(_position(latLng: _origin))
        ..reset();

      expect(
          filter.shouldAccept(_position(latLng: _north(_origin, 1.0))),
          isTrue);
    });

    // Rule (b): accuracy worse than 100 m is always rejected.
    test('rejects fix with accuracy worse than 100 m', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final poor = _position(latLng: _north(_origin, 50.0), accuracy: 150.0);

      expect(filter.shouldAccept(poor), isFalse);
      expect(filter.lastAccepted, _origin);
    });

    // Rule (b): accuracy exactly 100 m is accepted.
    test('accepts fix with accuracy exactly 100 m', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final ok = _position(latLng: _north(_origin, 50.0), accuracy: 100.0);

      expect(filter.shouldAccept(ok), isTrue);
    });

    // Stationary device with 40 m accuracy and 8 m wobble is rejected.
    // minMove = clamp(40, 5, 30) = 30 m. Stationary: reject unless moved > 45 m.
    // moved = 8 m < 45 m → rejected.
    test('rejects stationary 40 m accuracy 8 m wobble', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final wobble = _position(
          latLng: _north(_origin, 8.0), accuracy: 40.0, speed: 0.0);

      expect(filter.shouldAccept(wobble), isFalse);
      expect(filter.lastAccepted, _origin);
    });

    // A 150 m accuracy fix is rejected (rule b).
    test('rejects fix with 150 m accuracy', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final poor = _position(latLng: _north(_origin, 500.0), accuracy: 150.0);

      expect(filter.shouldAccept(poor), isFalse);
    });

    // The 20 second safety valve works.
    test('safety valve accepts after 20 seconds with no acceptance', () {
      final now = DateTime.now();
      final filter = GpsFilter()
        ..seed(_position(latLng: _origin, timestamp: now));

      // 21 seconds later, moved 15 m (> minMove=10, accuracy=10 → minMove=10)
      final later = _position(
        latLng: _north(_origin, 15.0),
        accuracy: 10.0,
        speed: 0.0,
        timestamp: now.add(const Duration(seconds: 21)),
      );

      expect(filter.shouldAccept(later), isTrue);
    });

    // Safety valve does not fire before 20 seconds.
    test('safety valve does not fire before 20 seconds', () {
      final now = DateTime.now();
      final filter = GpsFilter()
        ..seed(_position(latLng: _origin, timestamp: now));

      // 19 seconds later, moved 15 m (> minMove=10)
      final earlier = _position(
        latLng: _north(_origin, 15.0),
        accuracy: 10.0,
        speed: 0.0,
        timestamp: now.add(const Duration(seconds: 19)),
      );

      // Stationary, minMove=10, reject unless moved > 15. moved=15, not > 15.
      expect(filter.shouldAccept(earlier), isFalse);
    });

    // Moving fast (>= 1.5 m/s) accepts if moved >= 5 m (rule d).
    test('accepts fast movement >= 1.5 m/s when moved >= 5 m', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final fast = _position(
          latLng: _north(_origin, 6.0), accuracy: 10.0, speed: 2.0);

      expect(filter.shouldAccept(fast), isTrue);
    });

    // Moving fast but less than 5 m is rejected (rule d).
    test('rejects fast movement < 5 m', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final fast = _position(
          latLng: _north(_origin, 4.0), accuracy: 10.0, speed: 2.0);

      expect(filter.shouldAccept(fast), isFalse);
    });

    // Stationary with large move (> minMove * 1.5) is accepted (rule e).
    test('accepts stationary move > minMove * 1.5', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      // accuracy = 10 → minMove = 10 → threshold = 15 m. Move 16 m.
      final big = _position(
          latLng: _north(_origin, 16.0), accuracy: 10.0, speed: 0.0);

      expect(filter.shouldAccept(big), isTrue);
    });

    // Stationary with move <= minMove * 1.5 is rejected (rule e).
    test('rejects stationary move <= minMove * 1.5', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      // accuracy = 10 → minMove = 10 → threshold = 15 m. Move 15 m exactly.
      final atLimit = _position(
          latLng: _north(_origin, 15.0), accuracy: 10.0, speed: 0.0);

      expect(filter.shouldAccept(atLimit), isFalse);
    });

    // Unknown speed (negative) with small move (< minMove) → stationary-rejected (rule e).
    test('rejects unknown speed with small move', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final unknown = _position(
          latLng: _north(_origin, 8.0), accuracy: 10.0, speed: -1.0);

      // minMove = 10, moved = 8 < minMove → stationary → reject unless moved > 15.
      expect(filter.shouldAccept(unknown), isFalse);
    });

    // Unknown speed (negative) with large move (> minMove) → accepted (rule f).
    test('accepts unknown speed with large move', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      final unknown = _position(
          latLng: _north(_origin, 12.0), accuracy: 10.0, speed: -1.0);

      // minMove = 10, moved = 12 >= minMove → rule (f): accept if moved > 10.
      expect(filter.shouldAccept(unknown), isTrue);
    });

    // Speed between 0.6 and 1.5 (rule f): accept if moved > minMove.
    test('accepts moderate speed move > minMove', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      // accuracy = 10 → minMove = 10. speed = 1.0 (between 0.6 and 1.5).
      // moved = 11 > 10 → accepted.
      final mod = _position(
          latLng: _north(_origin, 11.0), accuracy: 10.0, speed: 1.0);

      expect(filter.shouldAccept(mod), isTrue);
    });

    // Speed between 0.6 and 1.5 (rule f): reject if moved <= minMove.
    test('rejects moderate speed move <= minMove', () {
      final filter = GpsFilter()..seed(_position(latLng: _origin));
      // accuracy = 10 → minMove = 10. speed = 1.0. moved = 9 <= 10 → rejected.
      final mod = _position(
          latLng: _north(_origin, 9.0), accuracy: 10.0, speed: 1.0);

      expect(filter.shouldAccept(mod), isFalse);
    });
  });
}
