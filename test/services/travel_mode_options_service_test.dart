import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/models/search_result.dart';
import 'package:navi_app/models/travel_mode.dart';
import 'package:navi_app/services/driving_directions_service.dart';
import 'package:navi_app/services/route_builder_service.dart';
import 'package:navi_app/services/travel_mode_options_service.dart';
import 'package:navi_app/services/walking_directions_service.dart';

const _origin = LatLng(-1.2842, 36.8172);
const _destination = LatLng(-1.2892, 36.8212);

class _FakeWalking extends WalkingDirectionsService {
  @override
  Future<WalkingRoute> route(LatLng from, LatLng to) async => WalkingRoute(
        points: [from, to],
        distanceMeters: 650,
        durationSeconds: 480,
        approximate: false,
      );
}

class _FakeDriving extends DrivingDirectionsService {
  @override
  Future<DrivingRoute> route(LatLng from, LatLng to) async => DrivingRoute(
        points: [from, to],
        distanceMeters: 3300,
        durationSeconds: 1020,
        approximate: false,
      );
}

void main() {
  final originalWalking = RouteBuilderService.walkingDirections;
  final originalDriving = RouteBuilderService.drivingDirections;

  setUp(() {
    RouteBuilderService.overrideWalkingDirections(_FakeWalking());
    RouteBuilderService.overrideDrivingDirections(_FakeDriving());
  });

  tearDown(() {
    RouteBuilderService.overrideWalkingDirections(originalWalking);
    RouteBuilderService.overrideDrivingDirections(originalDriving);
  });

  test('buildAll derives one consistent option per travel mode', () async {
    final options = await TravelModeOptionsService.buildAll(
      origin: _origin,
      destination: SearchResult(
        query: 'Railways Bus Station',
        lat: _destination.latitude,
        lng: _destination.longitude,
        resolvedLabel: 'Railways Bus Station',
        nearestStageName: 'Railways Bus Station',
        nearestStageLat: _destination.latitude,
        nearestStageLng: _destination.longitude,
        routeNumbers: const ['34'],
        distanceToStageMeters: 0,
        source: SearchResultSource.exactStage,
      ),
    );

    expect(options.keys,
        unorderedEquals(<TravelMode>{...TravelMode.values}));

    final walk = options[TravelMode.walk]!;
    expect(walk.distanceMeters, 650);
    expect(walk.duration, const Duration(seconds: 480));
    expect(walk.fareKsh, 0);
    expect(walk.isApproximate, isFalse);

    final car = options[TravelMode.car]!;
    expect(car.distanceMeters, 3300);
    expect(car.duration, const Duration(seconds: 1020));
    expect(car.fareKsh, 0);
    expect(car.isApproximate, isFalse);

    // Matatu is the only option that can surface a fare.
    expect(options[TravelMode.matatu]!.mode, TravelMode.matatu);
  });
}
