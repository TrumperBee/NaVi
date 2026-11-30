import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/models/travel_mode.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/providers/navigation_provider.dart';

void main() {
  test('planned departure survives GPS-like updates until navigation clears', () {
    final provider = NavigationProvider();
    addTearDown(provider.dispose);

    const planned = LatLng(-1.2800, 36.8100);
    const drifted = LatLng(-1.2900, 36.8300);

    expect(provider.plannedDeparture, isNull);
    provider.confirmPlannedDeparture(planned);
    provider.confirmPlannedDeparture(drifted);

    expect(provider.plannedDeparture, planned);

    provider.clearNavigation();
    expect(provider.plannedDeparture, isNull);
  });

  test('selected travel mode is reflected by the provider, even after pick', () {
    final provider = NavigationProvider();
    addTearDown(provider.dispose);

    provider.startNavigation(
      'Utawala',
      const LatLng(-1.2950, 36.8400),
      mode: TravelMode.walk,
    );
    expect(provider.isTransportMode, isFalse);

    // The preview selector runs after startNavigation has already resolved its
    // shared Matatu path, so it must update the flag in place.
    provider.setTravelMode(TravelMode.matatu);
    expect(provider.isTransportMode, isTrue);
    provider.setTravelMode(TravelMode.car);
    expect(provider.isTransportMode, isFalse);
  });

  test('direct walk options are recognised so no matatu fare is rebuilt', () {
    final start = Node(
      id: 'start',
      name: 'Current location',
      lat: -1.2800,
      lng: 36.8100,
      type: 'temporary',
    );
    final end = Node(
      id: 'dest',
      name: 'Utawala',
      lat: -1.2950,
      lng: 36.8400,
      type: 'temporary',
    );
    PathOption optionWith(List<String> routeNumbers) => PathOption(
          path: [start, end],
          edges: [
            Edge(
              id: 'leg',
              from: start,
              to: end,
              distance: 1200,
              routeNumbers: routeNumbers,
              averageTime: 600,
              baseFare: 0,
              trafficLevel: 'low',
              lastUpdated: DateTime(2026, 1, 1),
            ),
          ],
          totalDistance: 1200,
          totalTime: 600,
          totalFare: 0,
          transferCount: 0,
          routeNumbers: routeNumbers,
          description: 'Walk to Utawala',
        );

    expect(
      NavigationProvider.isWalkOnlyOption(optionWith(const ['walk'])),
      isTrue,
    );
    expect(
      NavigationProvider.isWalkOnlyOption(optionWith(const ['34'])),
      isFalse,
    );
  });
}
