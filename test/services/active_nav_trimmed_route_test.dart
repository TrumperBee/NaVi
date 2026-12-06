import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/services/polyline_renderer.dart';
import 'package:navi_app/services/distance_calculator.dart' as app_distance;
import 'package:navi_app/utils/distance_formatter.dart';
import 'package:navi_app/widgets/active_nav/active_nav_data.dart';

void main() {
  double lengthMeters(List<LatLng> coords) {
    var total = 0.0;
    for (var i = 0; i < coords.length - 1; i++) {
      total += app_distance.DistanceCalculator.distanceMeters(coords[i], coords[i + 1]);
    }
    return total;
  }

  test('GPS along route then off route keeps trimmed line, distance, and banner in sync', () {
    final segment = RouteSegment.walk(
      label: 'Walk to stage',
      coordinates: const [
        LatLng(0, 0),
        LatLng(0, 0.001),
        LatLng(0, 0.002),
        LatLng(0, 0.003),
      ],
      startPoint: const LatLng(0, 0),
      endPoint: const LatLng(0, 0.003),
    );
    final journey = ActiveJourney(segments: [segment]);

    journey.updatePosition(const LatLng(0, 0.001));
    var remaining = PolylineRendererService.remainingCoordinatesFromUser(journey);
    var data = ActiveNavData(journey: journey);

    expect(remaining.first, const LatLng(0, 0.001));
    expect(
      data.remainingDistanceMeters,
      closeTo(lengthMeters(remaining), 1.0),
    );
    expect(data.banner.trailing, DistanceFormatter.format(data.remainingDistanceMeters));

    journey.updatePosition(const LatLng(0.001, 0.0015));
    remaining = PolylineRendererService.remainingCoordinatesFromUser(journey);
    data = ActiveNavData(journey: journey);

    expect(remaining.first, const LatLng(0.001, 0.0015));
    expect(
      data.remainingDistanceMeters,
      closeTo(lengthMeters(remaining), 1.0),
    );
    expect(data.banner.trailing, DistanceFormatter.format(data.remainingDistanceMeters));
  });
}
