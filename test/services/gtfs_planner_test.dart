import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/services/gtfs_import_service.dart';
import 'package:navi_app/services/gtfs_planner.dart';
import 'package:navi_app/services/route_shape_registry.dart';
import 'package:navi_app/services/transit_graph.dart';

/// Real coordinates from the bundled data, so the tests exercise the same
/// points a rider would pick:
/// - Makadara Stage: `makadara_1` in `assets/data/gtfs_import/stages.json`.
/// - UoN Chiromo Campus: `PL0005` in `lib/data/nairobi_places_seed.dart`.
/// - Landimawe: `PL0897` in `assets/data/places/places_osm.json`.
const LatLng kMakadaraStage = LatLng(-1.296446, 36.862351);

/// The audit's seed coordinate for "Makadara Stage" (`lib/data/nairobi_stages_seed.dart`),
/// kept so the planner's answer can be compared with the 71-minute walk figure
/// in `docs/audit_network.md` §4.
const LatLng kMakadaraSeedStage = LatLng(-1.2900, 36.8400);
const LatLng kChiromo = LatLng(-1.2770, 36.8050);
const LatLng kLandimawe = LatLng(-1.2959865, 36.8320084);
const LatLng kChiromoBusStage = LatLng(-1.270893, 36.8070935);

TransitGraph buildRealGraph(List<dynamic> stages, List<dynamic> routes) =>
    TransitGraph.build(
      stagesJson: stages,
      routesJson: routes,
      logBuild: false,
    );

GtfsPlan planFor(
  TransitGraph graph,
  LatLng origin,
  LatLng destination, {
  String label = 'destination',
}) =>
    GtfsPlanner.plan(
      origin: origin,
      destination: destination,
      destinationLabel: label,
      graph: graph,
    );

void printPlan(String title, GtfsPlan plan) {
  print('\n=== $title ===');
  print('boarding candidates: '
      '${plan.boardingCandidates.map((c) => '${c.stage.stageId}@${c.distanceMeters.round()}m').join(', ')}');
  print('alighting candidates: '
      '${plan.alightingCandidates.map((c) => '${c.stage.stageId}@${c.distanceMeters.round()}m').join(', ')}');
  if (plan.message != null) print('message: ${plan.message}');
  for (final journey in plan.journeys) {
    print(journey.describe());
    print('');
  }
  if (!plan.journeys.any((journey) => journey.walkOnly)) {
    print('(walk-only baseline, not shown as an alternative)');
    print(plan.walkOnly.describe());
    print('');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TransitGraph graph;
  late List<dynamic> routesJson;

  setUpAll(() async {
    final stages = jsonDecode(
      await rootBundle.loadString(GtfsImportService.stagesAsset),
    ) as List<dynamic>;
    routesJson = jsonDecode(
      await rootBundle.loadString(GtfsImportService.routesAsset),
    ) as List<dynamic>;
    graph = buildRealGraph(stages, routesJson);
    TransitGraph.install(graph);
  });

  tearDownAll(TransitGraph.resetInstance);

  group('GTFS planner on real Nairobi data', () {
    test('Makadara Stage -> UoN Chiromo Campus', () {
      final plan = planFor(
        graph,
        kMakadaraStage,
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      printPlan('Makadara Stage -> UoN Chiromo Campus', plan);

      expect(plan.hasTransit, isTrue);
      expect(plan.journeys, isNotEmpty);
      expect(plan.journeys.length, lessThanOrEqualTo(3));

      for (final journey in plan.journeys) {
        if (journey.walkOnly) continue;
        expect(journey.rides, lessThanOrEqualTo(kPlannerMaxRides));
        expect(journey.finalWalkMeters,
            lessThanOrEqualTo(kPlannerMaxFinalWalkMeters));
        expect(journey.routeNumbers, isNotEmpty);
        // Every claimed route must exist at every ride's boarding stage.
        for (final segment in journey.segments) {
          if (segment.routeNumber == null) continue;
          expect(
            graph.routesAt(segment.fromStageId!),
            contains(segment.routeNumber),
            reason: '${segment.routeNumber} is not present at '
                '${segment.fromStageId}',
          );
        }
      }

      final fastest = plan.journeys
          .where((journey) => !journey.walkOnly)
          .reduce((a, b) => a.totalDuration <= b.totalDuration ? a : b);
      print('Chosen Matatu answer: ${fastest.describe()}');
    });

    test('Makadara Stage (seed/audit coordinate) -> UoN Chiromo Campus', () {
      final plan = planFor(
        graph,
        kMakadaraSeedStage,
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      printPlan(
          'Makadara Stage (audit coordinate) -> UoN Chiromo Campus', plan);

      expect(plan.hasTransit, isTrue);
      final fastest = plan.journeys
          .where((journey) => !journey.walkOnly)
          .reduce((a, b) => a.totalDuration <= b.totalDuration ? a : b);
      print('Chosen Matatu answer: ${fastest.describe()}');
      print('Walk-only baseline: ${plan.walkOnly.totalDuration.inMinutes} min');
    });

    test('Landimawe -> UoN Chiromo Campus', () {
      final plan = planFor(
        graph,
        kLandimawe,
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      printPlan('Landimawe -> UoN Chiromo Campus', plan);

      expect(plan.hasTransit, isTrue);
      expect(plan.journeys, isNotEmpty);
      final fastest = plan.journeys
          .where((journey) => !journey.walkOnly)
          .reduce((a, b) => a.totalDuration <= b.totalDuration ? a : b);
      print('Chosen Matatu answer: ${fastest.describe()}');
    });

    test('a short trip returns walk-only first because transit waits lose', () {
      final plan = planFor(
        graph,
        kChiromo,
        kChiromoBusStage,
        label: 'Chiromo Bus Stage',
      );
      printPlan('Chiromo -> Chiromo Bus Stage', plan);

      expect(plan.hasTransit, isTrue);
      expect(plan.journeys.first.walkOnly, isTrue);
      expect(
        plan.journeys.first.totalDuration,
        lessThan(plan.journeys
            .firstWhere((journey) => !journey.walkOnly)
            .totalDuration),
      );
    });

    test('origin with no stages in range returns no transit journey', () {
      // Inside Nairobi National Park, a real place in the city: the nearest
      // bundled stage is 1,397 m away, beyond the 1,000 m boarding radius, so
      // the planner must not invent a ride.
      final plan = planFor(
        graph,
        const LatLng(-1.34, 36.84),
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      printPlan('Nairobi National Park -> UoN Chiromo Campus', plan);

      expect(plan.boardingCandidates, isEmpty);
      expect(plan.hasTransit, isFalse);
      expect(plan.message, contains('No matatu connection'));
      expect(plan.journeys, hasLength(1));
      expect(plan.journeys.first.walkOnly, isTrue);
    });

    test('a synthetic long final walk is rejected when nothing else exists',
        () {
      final synthetic = TransitGraph.build(
        stagesJson: const [
          {
            'stage_id': 'a',
            'stage_name': 'A',
            'latitude': 0.0,
            'longitude': 0.0,
          },
          {
            'stage_id': 'b',
            'stage_name': 'B',
            'latitude': 0.0,
            'longitude': 0.0106,
          },
        ],
        routesJson: const [
          {
            'route_number': 'R1',
            'directions': [
              {
                'direction_id': '0',
                'headsign': 'B',
                'ordered_stages': ['a', 'b'],
              },
            ],
          },
        ],
        logBuild: false,
      );

      final plan = GtfsPlanner.plan(
        origin: const LatLng(0.0, 0.0),
        destination: const LatLng(0.0, 0.0212),
        destinationLabel: 'far point',
        graph: synthetic,
      );
      printPlan('Synthetic long final walk', plan);

      expect(plan.hasTransit, isTrue);
      expect(plan.journeys, hasLength(1));
      expect(plan.journeys.first.warning, 'Long walk at the end');
      expect(plan.journeys.first.finalWalkMeters,
          greaterThan(kPlannerMaxFinalWalkMeters));
    });
  });

  group('GTFS planner edge rules', () {
    test('no ride is claimed beyond the third ride', () {
      final plan = planFor(
        graph,
        kMakadaraStage,
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      for (final journey in plan.journeys) {
        expect(journey.rides, lessThanOrEqualTo(kPlannerMaxRides));
      }
    });

    test('headway is read from the bundle and missing routes fall back', () {
      expect(graph.headwayMinutes('33GTB'), closeTo(7.5, 1e-9));
      expect(graph.headwayMinutes('046P'), isNull);
    });
  });

  group('GTFS planner ride geometry', () {
    const stages = [
      {
        'stage_id': 'a',
        'stage_name': 'A',
        'latitude': 0.0,
        'longitude': 0.0,
      },
      {
        'stage_id': 'b',
        'stage_name': 'B',
        'latitude': 0.0,
        'longitude': 0.02,
      },
    ];
    const routes = [
      {
        'route_number': 'ZZZ',
        'directions': [
          {
            'direction_id': '0',
            'headsign': 'B',
            'ordered_stages': ['a', 'b'],
          },
        ],
      },
    ];

    late TransitGraph synthetic;

    setUp(() {
      synthetic = TransitGraph.build(
        stagesJson: stages,
        routesJson: routes,
        logBuild: false,
      );
    });

    tearDown(RouteShapeRegistry.resetInstance);

    RouteSegment rideSegmentOf(GtfsPlan plan) {
      final journey = plan.journeys
          .where((journey) => !journey.walkOnly)
          .reduce((a, b) => a.totalDuration <= b.totalDuration ? a : b);
      return journey.segments.firstWhere(
        (segment) => segment.mode == SegmentMode.matatu,
      );
    }

    void installShape(List<Map<String, double>> points) {
      RouteShapeRegistry.install(RouteShapeRegistry.fromJson(
        routesJson: const [
          {
            'route_id': 'RID',
            'route_number': 'ZZZ',
            'directions': [
              {'direction_id': '0'},
            ],
          },
        ],
        shapesJson: {'RID_0': points},
      ));
    }

    test('uses the shape slice when the shape runs in the ride direction', () {
      installShape(const [
        {'lat': 0.0, 'lng': 0.0},
        {'lat': 0.0, 'lng': 0.005},
        {'lat': 0.0, 'lng': 0.01},
        {'lat': 0.0, 'lng': 0.015},
        {'lat': 0.0, 'lng': 0.02},
      ]);

      final plan = GtfsPlanner.plan(
        origin: const LatLng(0.0, 0.0),
        destination: const LatLng(0.0, 0.02),
        destinationLabel: 'B',
        graph: synthetic,
      );

      final segment = rideSegmentOf(plan);
      expect(segment.coordinates, hasLength(5));
      expect(segment.coordinates[1].longitude, 0.005);
      expect(segment.coordinates.last.longitude, 0.02);
    });

    test('falls back to the straight line when the shape is the wrong way', () {
      installShape(const [
        {'lat': 0.0, 'lng': 0.02},
        {'lat': 0.0, 'lng': 0.015},
        {'lat': 0.0, 'lng': 0.01},
        {'lat': 0.0, 'lng': 0.005},
        {'lat': 0.0, 'lng': 0.0},
      ]);

      final plan = GtfsPlanner.plan(
        origin: const LatLng(0.0, 0.0),
        destination: const LatLng(0.0, 0.02),
        destinationLabel: 'B',
        graph: synthetic,
      );

      final segment = rideSegmentOf(plan);
      expect(segment.coordinates, hasLength(2));
      expect(segment.coordinates.first.longitude, 0.0);
      expect(segment.coordinates.last.longitude, 0.02);
    });

    test('falls back to the straight line when no shape is installed', () {
      final plan = GtfsPlanner.plan(
        origin: const LatLng(0.0, 0.0),
        destination: const LatLng(0.0, 0.02),
        destinationLabel: 'B',
        graph: synthetic,
      );

      final segment = rideSegmentOf(plan);
      expect(segment.coordinates, hasLength(2));
    });

    test('a real route rides its bundled shape on the Makadara trip', () async {
      final shapesJson = jsonDecode(
        await rootBundle.loadString(GtfsImportService.shapesAsset),
      ) as Map<String, dynamic>;
      final registry = RouteShapeRegistry.fromJson(
        routesJson: routesJson,
        shapesJson: shapesJson,
      );
      RouteShapeRegistry.install(registry);
      expect(registry.shapeCount, 271);

      final plan = planFor(
        graph,
        kMakadaraStage,
        kChiromo,
        label: 'UoN Chiromo Campus',
      );
      expect(plan.hasTransit, isTrue);

      final journey = plan.journeys
          .where((journey) => !journey.walkOnly)
          .reduce((a, b) => a.totalDuration <= b.totalDuration ? a : b);
      final ride = journey.segments
          .firstWhere((segment) => segment.mode == SegmentMode.matatu);

      // The first ride is 33GTB; its shape has many road vertices between the
      // boarding and alighting stages, not just the two stage points.
      expect(ride.routeNumber, isNotNull);
      expect(ride.coordinates.length, greaterThan(10));
      expect(ride.coordinates.first, ride.startPoint);
      expect(ride.coordinates.last, ride.endPoint);

      // Following Jogoo Road is measurably longer than the straight stage-to-
      // stage line, which the old straight-line rendering produced.
      const distance = Distance();
      var shapeMeters = 0.0;
      for (var i = 0; i < ride.coordinates.length - 1; i++) {
        shapeMeters += distance.as(
          LengthUnit.Meter,
          ride.coordinates[i],
          ride.coordinates[i + 1],
        );
      }
      final straightMeters = distance.as(
        LengthUnit.Meter,
        ride.startPoint,
        ride.endPoint,
      );
      print('[GTFS:test] 33GTB ride shape: ${ride.coordinates.length} points, '
          '${shapeMeters.round()} m along the road vs '
          '${straightMeters.round()} m straight '
          '(ratio ${(shapeMeters / straightMeters).toStringAsFixed(2)})');
      expect(shapeMeters, greaterThan(straightMeters * 1.05),
          reason: 'the bundled shape should follow the road, not the '
              'straight stage-to-stage line');
    });
  });
}
