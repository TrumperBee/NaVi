import 'package:latlong2/latlong.dart';

import '../utils/geo_utils.dart';

/// Read-only lookup of the bundled Digital Matatus GTFS road geometry.
///
/// The asset (`assets/data/gtfs_import/route_shapes.json`) is keyed by
/// `{route_id}_{direction_id}`. `TransitEdge` only carries the route *number*
/// and direction, so [fromJson] resolves each route number to its `route_id`
/// once and stores the shapes under `{route_number}|{direction_id}`.
///
/// Route numbers are unique across the bundle, so this mapping is lossless.
/// Shapes are geometry only: they never change ride durations, labels or fares.
class RouteShapeRegistry {
  RouteShapeRegistry._(this._shapesByRouteDirection);

  final Map<String, List<LatLng>> _shapesByRouteDirection;

  static RouteShapeRegistry? _instance;

  /// The registry installed at startup, or null before/without a shape import.
  static RouteShapeRegistry? get instance => _instance;

  static void install(RouteShapeRegistry registry) {
    _instance = registry;
  }

  /// Test hook: forget the installed registry.
  static void resetInstance() {
    _instance = null;
  }

  /// Number of route-direction shapes loaded.
  int get shapeCount => _shapesByRouteDirection.length;

  static String keyFor(String routeNumber, String directionId) =>
      '$routeNumber|$directionId';

  /// The full ordered shape for a route direction, or null when the bundle has
  /// no shape for it.
  List<LatLng>? shapeFor(String routeNumber, String directionId) =>
      _shapesByRouteDirection[keyFor(routeNumber, directionId)];

  /// The part of the route's shape between [from] and [to].
  ///
  /// Finds the shape point nearest each endpoint and returns the slice only
  /// when the boarding point comes before the alighting point on the shape
  /// (strictly, so a shape that runs the other way is rejected). The exact
  /// stage coordinates are kept as the first and last points so the ride leg
  /// joins the walk legs without a visual gap.
  ///
  /// Returns null when the shape is missing, too short, or ordered the wrong
  /// way; the caller then falls back to corridor geometry, then a straight
  /// line.
  List<LatLng>? slice(
    String routeNumber,
    String directionId,
    LatLng from,
    LatLng to,
  ) {
    final shape = shapeFor(routeNumber, directionId);
    if (shape == null || shape.length < 2) return null;

    final fromIndex = _nearestIndex(shape, from);
    final toIndex = _nearestIndex(shape, to);
    if (fromIndex >= toIndex) return null;

    final points = <LatLng>[
      from,
      ...shape.sublist(fromIndex, toIndex + 1),
      to,
    ];
    final deduped = <LatLng>[];
    for (final point in points) {
      if (deduped.isEmpty || !_sameCoordinate(deduped.last, point)) {
        deduped.add(point);
      }
    }
    if (deduped.length < 2) return null;
    return List<LatLng>.unmodifiable(deduped);
  }

  /// Builds the registry from the decoded `routes.json` list and the
  /// `route_shapes.json` map. Pure: no file or Flutter access.
  static RouteShapeRegistry fromJson({
    required List<dynamic> routesJson,
    required Map<String, dynamic> shapesJson,
  }) {
    final shapes = <String, List<LatLng>>{};

    for (final rawRoute in routesJson) {
      if (rawRoute is! Map) continue;
      final routeId = (rawRoute['route_id'] as String?) ?? '';
      final routeNumber = (rawRoute['route_number'] as String?) ?? '';
      if (routeId.isEmpty || routeNumber.isEmpty) continue;

      final directions = rawRoute['directions'];
      if (directions is! List) continue;

      for (final rawDirection in directions) {
        if (rawDirection is! Map) continue;
        final directionId = (rawDirection['direction_id'] ?? '0').toString();
        final rawShape = shapesJson['${routeId}_$directionId'];
        if (rawShape is! List) continue;

        final points = <LatLng>[];
        for (final rawPoint in rawShape) {
          if (rawPoint is! Map) continue;
          final lat = (rawPoint['lat'] as num?)?.toDouble();
          final lng = (rawPoint['lng'] as num?)?.toDouble();
          if (lat == null || lng == null) continue;
          points.add(LatLng(lat, lng));
        }
        if (points.length < 2) continue;

        shapes[keyFor(routeNumber, directionId)] =
            List<LatLng>.unmodifiable(points);
      }
    }

    return RouteShapeRegistry._(Map<String, List<LatLng>>.unmodifiable(shapes));
  }

  static int _nearestIndex(List<LatLng> shape, LatLng point) {
    var bestIndex = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < shape.length; i++) {
      final distance = haversineDistance(
        point.latitude,
        point.longitude,
        shape[i].latitude,
        shape[i].longitude,
      );
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  /// Equal coordinates to ~1 m (stage coords often sit exactly on a shape
  /// vertex, so the same point can be supplied twice).
  static bool _sameCoordinate(LatLng a, LatLng b) =>
      (a.latitude - b.latitude).abs() < 1e-5 &&
      (a.longitude - b.longitude).abs() < 1e-5;
}
