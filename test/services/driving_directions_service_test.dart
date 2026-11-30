import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navi_app/services/driving_directions_service.dart';
import 'package:navi_app/services/walking_directions_service.dart';

const _from = LatLng(-1.2864, 36.8237);
const _to = LatLng(-1.2900, 36.8400);

Map<String, dynamic> _route(
  List<List<double>> coordinates, {
  required double distance,
  required double duration,
}) =>
    {
      'distance': distance,
      'duration': duration,
      'geometry': {
        'type': 'LineString',
        'coordinates': coordinates,
      },
    };

String _body(List<Map<String, dynamic>> routes) => json.encode({
      'routes': routes,
    });

void main() {
  test('uses the driving profile with geojson full alternatives', () async {
    Uri? requested;
    final client = MockClient((request) async {
      requested = request.url;
      return http.Response(
        _body([
          _route([
            [36.8237, -1.2864],
            [36.8330, -1.2880],
            [36.8400, -1.2900],
          ], distance: 1800, duration: 300),
        ]),
        200,
      );
    });

    final route = await DrivingDirectionsService(
      accessToken: 'pk.test',
      client: client,
    ).route(_from, _to);

    expect(route.approximate, isFalse);
    expect(route.distanceMeters, 1800);
    expect(route.durationSeconds, 300);
    expect(requested!.path, contains('/driving/'));
    expect(requested!.queryParameters['geometries'], 'geojson');
    expect(requested!.queryParameters['overview'], 'full');
    expect(requested!.queryParameters['alternatives'], 'true');
    expect(requested!.queryParameters['access_token'], 'pk.test');
  });

  test('pins the exact start and end onto a snapped geometry', () async {
    final client = MockClient((_) async => http.Response(
          _body([
            _route([
              [36.8240, -1.2866],
              [36.8330, -1.2880],
              [36.8398, -1.2901],
            ], distance: 900, duration: 180),
          ]),
          200,
        ));

    final route = await DrivingDirectionsService(
      accessToken: 'pk.test',
      client: client,
    ).route(_from, _to);

    expect(route.points.first, _from);
    expect(route.points.last, _to);
    expect(route.approximate, isFalse);
  });

  test('keeps the shortest alternative', () async {
    final client = MockClient((_) async => http.Response(
          _body([
            _route([
              [36.8237, -1.2864],
              [36.8500, -1.2900],
              [36.8400, -1.2900],
            ], distance: 3200, duration: 240),
            _route([
              [36.8237, -1.2864],
              [36.8300, -1.2872],
              [36.8400, -1.2900],
            ], distance: 2100, duration: 420),
          ]),
          200,
        ));

    final route = await DrivingDirectionsService(
      accessToken: 'pk.test',
      client: client,
    ).route(_from, _to);

    expect(route.distanceMeters, 2100);
    expect(route.durationSeconds, 420);
    expect(route.approximate, isFalse);
  });

  test('reuses the cached route on a repeat call', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(
        _body([
          _route([
            [36.8237, -1.2864],
            [36.8400, -1.2900],
          ], distance: 700, duration: 120),
        ]),
        200,
      );
    });
    final service = DrivingDirectionsService(
      accessToken: 'pk.test',
      client: client,
    );

    await service.route(_from, _to);
    await service.route(
      const LatLng(-1.28641, 36.82371),
      const LatLng(-1.29001, 36.84001),
    );

    expect(calls, 1);
    expect(service.cacheSize, 1);
  });

  test('walking and driving share one missing-token report', () async {
    WalkingDirectionsService.resetMissingTokenLog();
    final logs = <String?>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add(message);
    try {
      await WalkingDirectionsService(accessToken: '').route(_from, _to);
      await DrivingDirectionsService(accessToken: '').route(_from, _to);
    } finally {
      debugPrint = previousDebugPrint;
    }

    expect(
      logs.where((message) => message == 'MAPBOX_TOKEN missing'),
      hasLength(1),
    );
  });

  test('a timeout falls back to a straight line marked approximate', () async {
    final client = MockClient(
      (_) async => throw TimeoutException('5s directions timeout'),
    );

    final route = await DrivingDirectionsService(
      accessToken: 'pk.test',
      client: client,
    ).route(_from, _to);

    expect(route.approximate, isTrue);
    expect(route.points, [_from, _to]);
    expect(route.distanceMeters, greaterThan(1500));
    expect(route.distanceMeters, lessThan(2200));
  });
}
