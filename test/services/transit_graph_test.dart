import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navi_app/services/gtfs_import_service.dart';
import 'package:navi_app/services/transit_graph.dart';
import 'package:navi_app/utils/geo_utils.dart';

/// Real-bundle counts. Keep these in one place so a data refresh updates the
/// test in one edit.
const int kExpectedStageEntries = 2773;
const int kExpectedStageIds = 2771; // riverside_2 and umoja_2 are duplicated.
const int kExpectedDirections = 271;
const int kExpectedRideEdges = 7231;

/// Unordered stage pairs within 400 m before the "consecutive on a route
/// direction" rule is applied. The audit's 8,363 counts both duplicate-id
/// entries; over the 2,771 unique ids the real number is 8,350.
const int kExpectedPairsWithin400m = 8350;
const int kExpectedConsecutivePairs = 2469;
const int kExpectedTransferPairs = 5881;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<dynamic> stagesJson;
  late List<dynamic> routesJson;
  late TransitGraph graph;

  setUpAll(() async {
    stagesJson = jsonDecode(
      await rootBundle.loadString(GtfsImportService.stagesAsset),
    ) as List<dynamic>;
    routesJson = jsonDecode(
      await rootBundle.loadString(GtfsImportService.routesAsset),
    ) as List<dynamic>;
    graph = TransitGraph.build(
      stagesJson: stagesJson,
      routesJson: routesJson,
      logBuild: false,
    );
  });

  tearDown(TransitGraph.resetInstance);

  group('TransitGraph over the bundled GTFS data', () {
    test('has one node per unique stage id (2,773 entries, 2,771 ids)', () {
      expect(graph.stageCountWithDuplicates, kExpectedStageEntries);
      expect(graph.stageCount, kExpectedStageIds);

      final expectedIds = <String>{
        for (final raw in stagesJson)
          if (raw is Map && (raw['stage_id'] as String?)?.isNotEmpty == true)
            raw['stage_id'] as String,
      };
      expect(expectedIds.length, kExpectedStageIds);
      for (final id in expectedIds) {
        expect(graph.containsStage(id), isTrue, reason: 'missing node $id');
      }
    });

    test('has one ride edge per consecutive stage pair in every direction', () {
      expect(graph.directionCount, kExpectedDirections);
      expect(graph.rideEdgeCount, kExpectedRideEdges);

      final expectedKeys = <String>{};
      for (final rawRoute in routesJson) {
        if (rawRoute is! Map) continue;
        final routeNumber = rawRoute['route_number'] as String? ?? '';
        for (final rawDirection
            in rawRoute['directions'] as List? ?? const []) {
          if (rawDirection is! Map) continue;
          final directionId = (rawDirection['direction_id'] ?? '0').toString();
          final ordered = (rawDirection['ordered_stages'] as List? ?? const [])
              .whereType<String>()
              .toList();
          for (var i = 0; i + 1 < ordered.length; i++) {
            expectedKeys.add(
              '$routeNumber|$directionId|${ordered[i]}|${ordered[i + 1]}',
            );
          }
        }
      }

      var rideEdges = 0;
      for (final node in graph.nodes.values) {
        for (final edge in graph.neighbours(node.stageId)) {
          if (!edge.isRide) continue;
          rideEdges++;
          final key = '${edge.routeNumber}|${edge.directionId}|'
              '${edge.fromStageId}|${edge.toStageId}';
          expect(
            expectedKeys.contains(key),
            isTrue,
            reason: 'ride edge not present in routes.json: $key',
          );
          expect(edge.estimated, isTrue);
          expect(
            edge.timeSeconds,
            closeTo(
              edge.distanceMeters / kRideSpeedMetersPerSecond +
                  kRideStopPenaltySeconds,
              1e-9,
            ),
          );
        }
      }
      expect(rideEdges, kExpectedRideEdges);
    });

    test('transfer pairs are within 400 m and not consecutive on any route',
        () {
      expect(graph.transferPairCount, kExpectedTransferPairs);
      expect(graph.transferEdgeCount, kExpectedTransferPairs * 2);
      // The pre-exclusion pair count from the audit, for the record:
      expect(kExpectedPairsWithin400m - kExpectedConsecutivePairs,
          kExpectedTransferPairs);

      final seenPairs = <String>{};
      for (final node in graph.nodes.values) {
        for (final edge in graph.neighbours(node.stageId)) {
          if (!edge.isTransfer) continue;
          expect(edge.distanceMeters, lessThanOrEqualTo(kTransferRadiusMeters));
          expect(edge.estimated, isTrue);
          expect(
            edge.timeSeconds,
            closeTo(
              edge.distanceMeters *
                  kWalkDetourFactor /
                  kWalkSpeedMetersPerSecond,
              1e-9,
            ),
          );
          final pair = edge.fromStageId.compareTo(edge.toStageId) <= 0
              ? '${edge.fromStageId}|${edge.toStageId}'
              : '${edge.toStageId}|${edge.fromStageId}';
          seenPairs.add(pair);
        }
      }
      expect(seenPairs.length, kExpectedTransferPairs);
    });

    test('makadara_1 and makadara-mwisho are transfer-connected', () {
      final from = graph.stage('makadara_1');
      final to = graph.stage('makadara-mwisho');
      expect(from, isNotNull);
      expect(to, isNotNull);

      final distance = haversineDistance(
        from!.latitude,
        from.longitude,
        to!.latitude,
        to.longitude,
      );
      expect(distance, lessThan(kTransferRadiusMeters));

      final forward = graph.neighbours('makadara_1').where(
          (edge) => edge.isTransfer && edge.toStageId == 'makadara-mwisho');
      final backward = graph
          .neighbours('makadara-mwisho')
          .where((edge) => edge.isTransfer && edge.toStageId == 'makadara_1');
      expect(forward, hasLength(1));
      expect(backward, hasLength(1));
      expect(forward.first.distanceMeters, closeTo(distance, 1e-6));

      // They are not consecutive on a route direction, so no ride edge exists.
      expect(
        graph.neighbours('makadara_1').any(
              (edge) => edge.isRide && edge.toStageId == 'makadara-mwisho',
            ),
        isFalse,
      );
    });

    test('routesAt is derived from the ride edges, not routes_served', () {
      final expected = <String>{};
      for (final rawRoute in routesJson) {
        if (rawRoute is! Map) continue;
        final routeNumber = rawRoute['route_number'] as String? ?? '';
        for (final rawDirection
            in rawRoute['directions'] as List? ?? const []) {
          if (rawDirection is! Map) continue;
          final ordered = (rawDirection['ordered_stages'] as List? ?? const [])
              .whereType<String>()
              .toList();
          if (ordered.contains('railways')) expected.add(routeNumber);
        }
      }
      expect(expected, isNotEmpty);
      expect(graph.routesAt('railways').toSet(), expected);
      expect(graph.routesAt('no-such-stage'), isEmpty);
      expect(graph.neighbours('no-such-stage'), isEmpty);
    });

    test('stagesNear walks the spatial grid and sorts by distance', () {
      final makadara = graph.stage('makadara_1')!;
      final within100 = graph.stagesNear(
        makadara.latitude,
        makadara.longitude,
        100,
      );
      expect(within100.first.stage.stageId, 'makadara_1');
      expect(within100.first.distanceMeters, 0);
      expect(
        within100.map((nearby) => nearby.stage.stageId),
        contains('makadara-mwisho'),
      );
      for (var i = 1; i < within100.length; i++) {
        expect(
          within100[i].distanceMeters,
          greaterThanOrEqualTo(within100[i - 1].distanceMeters),
        );
      }

      final within20 = graph.stagesNear(
        makadara.latitude,
        makadara.longitude,
        20,
      );
      expect(
        within20.map((nearby) => nearby.stage.stageId),
        isNot(contains('makadara-mwisho')),
      );
      expect(
          graph.stagesNear(makadara.latitude, makadara.longitude, 0), isEmpty);

      // A wider radius (still grid-backed) returns neighbours too.
      expect(
        graph.stagesNear(makadara.latitude, makadara.longitude, 2000),
        isNotEmpty,
      );
    });

    test('build stays well inside the 2 second budget', () {
      expect(graph.buildDuration.inMilliseconds,
          lessThan(kTransitGraphBuildBudgetMs));
    });
  });

  group('TransitGraph edge rules', () {
    test('a synthetic A -> B -> C route never grows a shortcut', () {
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
            'longitude': 0.001,
          },
          {
            'stage_id': 'c',
            'stage_name': 'C',
            'latitude': 0.0,
            'longitude': 0.002,
          },
          {
            'stage_id': 'd',
            'stage_name': 'D',
            'latitude': 0.0005,
            'longitude': 0.001,
          },
        ],
        routesJson: const [
          {
            'route_number': 'R1',
            'directions': [
              {
                'direction_id': '0',
                'headsign': 'C',
                'ordered_stages': ['a', 'b', 'c'],
              },
            ],
          },
        ],
        logBuild: false,
      );

      List<TransitEdge> ridesFrom(String id) =>
          synthetic.neighbours(id).where((edge) => edge.isRide).toList();

      expect(ridesFrom('a').map((edge) => edge.toStageId), ['b']);
      expect(ridesFrom('b').map((edge) => edge.toStageId), ['c']);
      expect(ridesFrom('c'), isEmpty);
      // No shortcut A -> C and no invented B <-> D ride.
      expect(
          ridesFrom('a').map((edge) => edge.toStageId), isNot(contains('c')));
      expect(
          ridesFrom('b').map((edge) => edge.toStageId), isNot(contains('d')));
      expect(ridesFrom('d'), isEmpty);

      // D is within 400 m of B but is not on the route: walking transfer only.
      expect(
        synthetic.neighbours('b').any(
              (edge) => edge.isTransfer && edge.toStageId == 'd',
            ),
        isTrue,
      );
      expect(
        synthetic.neighbours('d').any(
              (edge) => edge.isTransfer && edge.toStageId == 'b',
            ),
        isTrue,
      );
      // B <-> C are consecutive on R1, so they get a ride, not a walk.
      expect(
        synthetic
            .neighbours('b')
            .where((edge) => edge.isTransfer && edge.toStageId == 'c'),
        isEmpty,
      );
      expect(
        synthetic
            .neighbours('b')
            .any((edge) => edge.isRide && edge.toStageId == 'c'),
        isTrue,
      );
    });

    test('unresolved route references are reported, never connected', () {
      final synthetic = TransitGraph.build(
        stagesJson: const [
          {
            'stage_id': 'a',
            'stage_name': 'A',
            'latitude': 0.0,
            'longitude': 0.0,
          },
        ],
        routesJson: const [
          {
            'route_number': 'R1',
            'directions': [
              {
                'direction_id': '0',
                'ordered_stages': ['a', 'ghost'],
              },
            ],
          },
        ],
        logBuild: false,
      );

      expect(synthetic.unresolvedStageIds, {'ghost'});
      expect(synthetic.neighbours('a'), isEmpty);
      expect(synthetic.containsStage('ghost'), isFalse);
    });

    test('duplicate stage ids collapse to the first occurrence', () {
      final synthetic = TransitGraph.build(
        stagesJson: const [
          {
            'stage_id': 'a',
            'stage_name': 'First',
            'latitude': 0.0,
            'longitude': 0.0,
          },
          {
            'stage_id': 'a',
            'stage_name': 'Second',
            'latitude': 1.0,
            'longitude': 1.0,
          },
        ],
        routesJson: const [],
        logBuild: false,
      );
      expect(synthetic.stageCount, 1);
      expect(synthetic.stageCountWithDuplicates, 2);
      expect(synthetic.stage('a')!.name, 'First');
    });

    test('install exposes the built graph and resets cleanly', () {
      expect(TransitGraph.instance, isNull);
      TransitGraph.install(graph);
      expect(TransitGraph.instance, same(graph));
      TransitGraph.resetInstance();
      expect(TransitGraph.instance, isNull);
    });
  });
}
