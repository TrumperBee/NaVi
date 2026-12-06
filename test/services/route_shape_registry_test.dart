import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/services/route_shape_registry.dart';

RouteShapeRegistry buildRegistry({Map<String, dynamic>? shapes}) {
  return RouteShapeRegistry.fromJson(
    routesJson: const [
      {
        'route_id': 'RID1',
        'route_number': '33',
        'directions': [
          {'direction_id': '0'},
          {'direction_id': '1'},
        ],
      },
    ],
    shapesJson: shapes ??
        {
          'RID1_0': const [
            {'lat': 0.0, 'lng': 0.000},
            {'lat': 0.0, 'lng': 0.001},
            {'lat': 0.0, 'lng': 0.002},
            {'lat': 0.0, 'lng': 0.003},
            {'lat': 0.0, 'lng': 0.004},
          ],
        },
  );
}

void main() {
  group('RouteShapeRegistry', () {
    test('resolves a route number to its route_id and returns a slice', () {
      final registry = buildRegistry();

      // The asset is keyed by route_id+direction; the runtime asks by number.
      expect(registry.shapeCount, 1);
      expect(registry.shapeFor('33', '0'), hasLength(5));
      expect(registry.shapeFor('33', '1'), isNull);

      final slice = registry.slice(
        '33',
        '0',
        const LatLng(0.0, 0.001),
        const LatLng(0.0, 0.003),
      );

      expect(slice, isNotNull);
      expect(
        slice!.map((point) => point.longitude),
        [0.001, 0.002, 0.003],
      );
    });

    test('returns null when the route direction has no shape', () {
      final registry = buildRegistry(shapes: const {});

      expect(registry.shapeCount, 0);
      expect(registry.shapeFor('33', '0'), isNull);
      expect(
        registry.slice(
          '33',
          '0',
          const LatLng(0.0, 0.001),
          const LatLng(0.0, 0.003),
        ),
        isNull,
      );
    });

    test('returns null when boarding comes after alighting on the shape', () {
      final registry = buildRegistry();

      final slice = registry.slice(
        '33',
        '0',
        const LatLng(0.0, 0.003),
        const LatLng(0.0, 0.001),
      );

      expect(slice, isNull);
    });
  });
}
