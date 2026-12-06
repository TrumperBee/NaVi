import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:navi_app/design/navi_colors.dart';
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/services/polyline_renderer.dart';
import 'package:navi_app/widgets/route_preview/route_preview_polyline.dart';

const _origin = LatLng(-1.2800, 36.8100);
const _boarding = LatLng(-1.2833, 36.8167);
const _alight = LatLng(-1.2900, 36.8300);

RouteSegment _walk() => RouteSegment.walk(
      label: 'Walk',
      coordinates: const [_origin, _boarding],
      startPoint: _origin,
      endPoint: _boarding,
    );

RouteSegment _ride() => RouteSegment.matatu(
      label: 'Ride',
      coordinates: const [_boarding, _alight],
      routeNumber: '34',
      startPoint: _boarding,
      endPoint: _alight,
    );

RouteSegment _car() => RouteSegment.car(
      label: 'Drive to Utawala',
      coordinates: const [_origin, _alight],
      startPoint: _origin,
      endPoint: _alight,
      distanceMeters: 2100,
      estimatedDuration: const Duration(minutes: 7),
    );

void main() {
  test('no line until real segments exist', () {
    expect(
      RoutePreviewPolyline.build(ActiveJourney(segments: const [])),
      isEmpty,
    );
  });

  List<PolylineAnnotationOptions> strokes(
          List<PolylineAnnotationOptions> options) =>
      options
          .where((o) => o.lineSortKey == PolylineRendererService.routeSortKey)
          .toList();

  List<PolylineAnnotationOptions> casings(
          List<PolylineAnnotationOptions> options) =>
      options
          .where((o) => o.lineSortKey == PolylineRendererService.casingSortKey)
          .toList();

  test('matatu ride is a solid 7dp #FF00875A stroke over a white casing', () {
    final options = RoutePreviewPolyline.build(
      ActiveJourney(segments: [_ride()]),
    );
    // One casing + one coloured stroke for the single mode run.
    expect(options, hasLength(2));
    final ride = strokes(options).single;
    expect(ride.lineColor, 0xFF00875A);
    expect(ride.lineColor, NaviColors.transitGreen.toARGB32());
    expect(ride.lineWidth, 7.0);
    expect(ride.lineOpacity, 1.0);
    expect(ride.lineJoin, LineJoin.ROUND);
    expect(ride.lineBorderColor, isNull);
    expect(ride.lineBorderWidth, isNull);

    final casing = casings(options).single;
    expect(casing.lineColor, 0xFFFFFFFF);
    expect(casing.lineColor, NaviColors.routeCasingLight.toARGB32());
    expect(casing.lineWidth, 11.0);
  });

  test('walk legs are one solid 6dp #FF1A73E8 stroke, never a dash line', () {
    final options = RoutePreviewPolyline.build(
      ActiveJourney(segments: [_walk(), _ride()]),
    );
    // Two annotations per mode run: casing + stroke, no dash stitching.
    expect(options, hasLength(4));
    final walk = strokes(options).firstWhere((o) => o.lineWidth == 6.0);
    expect(walk.lineColor, NaviColors.routeBlue.toARGB32());
    expect(walk.lineColor, 0xFF1A73E8);
    expect(walk.lineJoin, LineJoin.ROUND);
    expect(casings(options).map((o) => o.lineWidth), contains(10.0));
  });

  test('a Car leg uses the same emerald ride style as a matatu', () {
    final options = RoutePreviewPolyline.build(
      ActiveJourney(segments: [_car()]),
    );

    expect(options, hasLength(2));
    final drive = strokes(options).single;
    expect(drive.lineColor, 0xFF00875A);
    expect(drive.lineColor, NaviColors.transitGreen.toARGB32());
    expect(drive.lineWidth, 7.0);
    expect(drive.lineJoin, LineJoin.ROUND);
    expect(casings(options).single.lineWidth, 11.0);
  });

  test('dark mode lifts walk blue and keeps the casing white', () {
    final options = RoutePreviewPolyline.build(
      ActiveJourney(segments: [_walk()]),
      isDark: true,
    );
    expect(strokes(options).single.lineColor, 0xFF4D94FF);
    expect(
        strokes(options).single.lineColor, NaviColors.routeBlueDark.toARGB32());
    expect(NaviColors.routeBlueDark, const Color(0xFF4D94FF));
    expect(casings(options).single.lineColor,
        NaviColors.routeCasingDark.toARGB32());
    expect(NaviColors.routeCasingDark, const Color(0xFFFFFFFF));
  });

  test('walk geometry is passed through without simplification', () {
    final dense = <LatLng>[
      for (var i = 0; i <= 20; i++)
        LatLng(-1.2833 + i * 0.00002, 36.8167 + i * 0.00002),
    ];
    final options = RoutePreviewPolyline.build(
      ActiveJourney(segments: [
        RouteSegment.walk(
          label: 'Walk',
          coordinates: dense,
          startPoint: dense.first,
          endPoint: dense.last,
        ),
      ]),
    );
    final coords = strokes(options).single.geometry.coordinates;
    expect(coords.length, dense.length,
        reason: 'no point closer than 5 m may be dropped');
  });
}
