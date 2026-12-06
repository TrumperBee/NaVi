import 'dart:developer' as developer;
import 'dart:math' as math;

import '../utils/geo_utils.dart';

/// Speed used for every ride edge. The GTFS bundle carries no run times, so
/// 18 km/h is the documented planning estimate (matatus in Nairobi traffic),
/// not measured data.
const double kRideSpeedMetersPerSecond = 18000 / 3600;

/// Fixed per-stop penalty added to every ride edge, approximating dwell time.
const double kRideStopPenaltySeconds = 30;

/// Walking detour factor applied to straight-line transfer distances, and the
/// assumed walking speed (spec §7 estimate).
const double kWalkDetourFactor = 1.3;
const double kWalkSpeedMetersPerSecond = 1.4;

/// Two stages further apart than this are not transfer candidates.
const double kTransferRadiusMeters = 400;

/// Side length of the spatial grid used when building transfer edges. Chosen
/// equal to the transfer radius so a 3×3 cell lookup cannot miss a pair.
const double kTransferGridCellMeters = 400;

/// The build budget from the task: if a mid-range phone ever exceeds it, the
/// edges must be precomputed into an asset instead of built at startup.
const int kTransitGraphBuildBudgetMs = 2000;

/// A stage in the graph. Coordinates are copied from `stages.json`; nothing is
/// snapped or invented.
class TransitStageNode {
  const TransitStageNode({
    required this.stageId,
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  final String stageId;
  final String name;
  final double latitude;
  final double longitude;

  @override
  String toString() => 'TransitStageNode($stageId, $name)';
}

enum TransitEdgeKind {
  /// A directional hop inside one route direction's ordered stop list.
  ride,

  /// A short walk between two nearby stages that are not consecutive on any
  /// route direction.
  transfer,
}

/// One directed graph edge.
///
/// Ride edges only ever exist between stages that are consecutive in that
/// route direction's `ordered_stages`; [routeNumber] / [directionId] /
/// [headsign] come straight from `routes.json`.
class TransitEdge {
  const TransitEdge({
    required this.fromStageId,
    required this.toStageId,
    required this.kind,
    required this.distanceMeters,
    required this.timeSeconds,
    required this.estimated,
    this.routeNumber,
    this.directionId,
    this.headsign,
  });

  final String fromStageId;
  final String toStageId;
  final TransitEdgeKind kind;

  /// Straight-line metres between the two stages.
  final double distanceMeters;

  /// Ride: [distanceMeters] / [kRideSpeedMetersPerSecond] + stop penalty.
  /// Transfer: [distanceMeters] × [kWalkDetourFactor] / walk speed.
  final double timeSeconds;

  /// True when [timeSeconds] is a planning estimate rather than measured data.
  /// Every ride edge is estimated; transfer walks are estimated too because of
  /// the 1.3 detour factor.
  final bool estimated;

  /// Populated for [TransitEdgeKind.ride] only.
  final String? routeNumber;
  final String? directionId;
  final String? headsign;

  bool get isRide => kind == TransitEdgeKind.ride;
  bool get isTransfer => kind == TransitEdgeKind.transfer;

  @override
  String toString() {
    if (isRide) {
      return 'TransitEdge.ride($fromStageId -> $toStageId, route $routeNumber, '
          '${timeSeconds.toStringAsFixed(0)} s)';
    }
    return 'TransitEdge.transfer($fromStageId -> $toStageId, '
        '${distanceMeters.toStringAsFixed(0)} m)';
  }
}

/// Result row for [TransitGraph.stagesNear].
class NearbyStage {
  const NearbyStage({required this.stage, required this.distanceMeters});

  final TransitStageNode stage;
  final double distanceMeters;

  @override
  String toString() =>
      'NearbyStage(${stage.stageId}, ${distanceMeters.toStringAsFixed(0)} m)';
}

/// Immutable stage graph built from the bundled GTFS data.
///
/// Nodes: every unique stage id in `stages.json` (the bundle repeats
/// `riverside_2` and `umoja_2`, so 2,773 entries collapse to 2,771 ids).
///
/// Ride edges: one per consecutive pair in each route direction's
/// `ordered_stages` (7,231 in the current bundle). Nothing is inferred — a
/// route never gains an edge that the stop order does not contain.
///
/// Transfer edges: both directions between any two stages within
/// [kTransferRadiusMeters] that are not consecutive on any route direction.
/// A spatial grid ([kTransferGridCellMeters]) keeps the build near-linear.
///
/// Pure Dart: no Flutter, no map widgets, no I/O. The caller supplies the
/// already-decoded `stages.json` / `routes.json` lists.
class TransitGraph {
  TransitGraph._({
    required Map<String, TransitStageNode> nodes,
    required List<TransitStageNode> nodeList,
    required Map<String, List<TransitEdge>> neighbours,
    required Map<String, List<String>> routesByStage,
    required Map<String, double> headwayMinutesByRoute,
    required Map<int, Map<int, List<int>>> grid,
    required this.metersPerDegreeLongitude,
    required this.stageCountWithDuplicates,
    required this.directionCount,
    required this.rideEdgeCount,
    required this.transferPairCount,
    required this.transferEdgeCount,
    required this.unresolvedStageIds,
    required this.buildDuration,
  })  : _nodes = nodes,
        _nodeList = nodeList,
        _neighbours = neighbours,
        _routesByStage = routesByStage,
        _headwayMinutesByRoute = headwayMinutesByRoute,
        _grid = grid;

  final Map<String, TransitStageNode> _nodes;
  final List<TransitStageNode> _nodeList;
  final Map<String, List<TransitEdge>> _neighbours;
  final Map<String, List<String>> _routesByStage;
  final Map<String, double> _headwayMinutesByRoute;
  final Map<int, Map<int, List<int>>> _grid;

  /// Metres per degree of longitude at the bundle's mean latitude; shared by
  /// the build grid and [stagesNear].
  final double metersPerDegreeLongitude;

  /// Entries in `stages.json` before duplicate ids collapsed (2,773).
  final int stageCountWithDuplicates;

  /// Direction-expanded route records built (271).
  final int directionCount;

  /// Directed ride edges (7,231 with the current bundle).
  final int rideEdgeCount;

  /// Unordered stage pairs linked by walking transfers (5,881).
  final int transferPairCount;

  /// Directed transfer edges — two per pair, since walking works both ways.
  final int transferEdgeCount;

  /// Stage ids referenced by a route direction but absent from `stages.json`.
  /// Empty for a healthy bundle; such references are skipped rather than
  /// connected to a guessed stage.
  final Set<String> unresolvedStageIds;

  final Duration buildDuration;

  static TransitGraph? _instance;

  /// The graph built at startup, once [install] has run.
  static TransitGraph? get instance => _instance;

  static void install(TransitGraph graph) {
    _instance = graph;
  }

  /// Test hook: forget the installed graph.
  static void resetInstance() {
    _instance = null;
  }

  int get stageCount => _nodes.length;

  bool containsStage(String stageId) => _nodes.containsKey(stageId);

  TransitStageNode? stage(String stageId) => _nodes[stageId];

  /// Read-only view of every stage node, in `stages.json` order.
  Map<String, TransitStageNode> get nodes => Map.unmodifiable(_nodes);

  /// Every outgoing edge for a stage (ride + transfer). Empty for an unknown
  /// id or a stage with no routes and no neighbours.
  List<TransitEdge> neighbours(String stageId) =>
      _neighbours[stageId] ?? const <TransitEdge>[];

  /// Route numbers passing through a stage, derived strictly from the ride
  /// edges. Sorted for stable output.
  List<String> routesAt(String stageId) =>
      _routesByStage[stageId] ?? const <String>[];

  /// Mean declared headway for a route, in minutes, or null when the bundle
  /// carries no headway for it (only 54 of the 136 routes do).
  ///
  /// The bundle stores a range per time band (`peak_headway_min_range`,
  /// `offpeak_headway_min_range`), not a timetable. This takes each band's
  /// midpoint and averages the bands that exist. It is a planning estimate and
  /// must not be presented as a scheduled wait.
  double? headwayMinutes(String routeNumber) =>
      _headwayMinutesByRoute[routeNumber];

  /// All stages within [radiusMeters] of ([latitude], [longitude]), nearest
  /// first (ties broken by stage id). Includes the stage exactly at the point
  /// (distance 0) when there is one.
  List<NearbyStage> stagesNear(
    double latitude,
    double longitude,
    double radiusMeters,
  ) {
    if (radiusMeters <= 0 || _nodeList.isEmpty) return const <NearbyStage>[];

    final span = (radiusMeters / kTransferGridCellMeters).ceil();
    // A huge radius would make the 3×3-style cell walk expensive; fall back to
    // a single linear pass instead.
    final nearby = <NearbyStage>[];
    if (span > 100) {
      for (final node in _nodeList) {
        final distance = haversineDistance(
          latitude,
          longitude,
          node.latitude,
          node.longitude,
        );
        if (distance <= radiusMeters) {
          nearby.add(NearbyStage(stage: node, distanceMeters: distance));
        }
      }
    } else {
      final centerX = _latitudeCell(latitude);
      final centerY = _longitudeCell(longitude, metersPerDegreeLongitude);
      for (var dx = -span; dx <= span; dx++) {
        for (var dy = -span; dy <= span; dy++) {
          final bucket = _grid[centerX + dx]?[centerY + dy];
          if (bucket == null) continue;
          for (final index in bucket) {
            final node = _nodeList[index];
            final distance = haversineDistance(
              latitude,
              longitude,
              node.latitude,
              node.longitude,
            );
            if (distance <= radiusMeters) {
              nearby.add(NearbyStage(stage: node, distanceMeters: distance));
            }
          }
        }
      }
    }

    nearby.sort((a, b) {
      final byDistance = a.distanceMeters.compareTo(b.distanceMeters);
      if (byDistance != 0) return byDistance;
      return a.stage.stageId.compareTo(b.stage.stageId);
    });
    return List<NearbyStage>.unmodifiable(nearby);
  }

  /// Builds the graph from the already-decoded contents of `stages.json` and
  /// `routes.json`. No file or Flutter access happens here.
  ///
  /// Route references to stage ids that do not exist are collected in
  /// [unresolvedStageIds] and skipped; they never become edges.
  static TransitGraph build({
    required List<dynamic> stagesJson,
    required List<dynamic> routesJson,
    bool logBuild = true,
  }) {
    final stopwatch = Stopwatch()..start();

    // 1. Nodes: every unique stage id, first occurrence wins (the bundle has
    //    two duplicated ids with different coordinates).
    final nodes = <String, TransitStageNode>{};
    final nodeList = <TransitStageNode>[];
    for (final raw in stagesJson) {
      if (raw is! Map) continue;
      final stageId = (raw['stage_id'] as String?)?.trim() ?? '';
      if (stageId.isEmpty || nodes.containsKey(stageId)) continue;
      final node = TransitStageNode(
        stageId: stageId,
        name: (raw['stage_name'] ?? raw['name'] ?? stageId) as String,
        latitude: (raw['latitude'] as num?)?.toDouble() ?? 0.0,
        longitude: (raw['longitude'] as num?)?.toDouble() ?? 0.0,
      );
      nodes[stageId] = node;
      nodeList.add(node);
    }

    final neighbours = <String, List<TransitEdge>>{
      for (final node in nodeList) node.stageId: <TransitEdge>[],
    };

    // Latitude used for the equirectangular grid conversion.
    var latitudeSum = 0.0;
    for (final node in nodeList) {
      latitudeSum += node.latitude;
    }
    final originLatitude =
        nodeList.isEmpty ? 0.0 : latitudeSum / nodeList.length;
    final metersPerDegreeLongitude =
        111320.0 * math.cos(originLatitude * math.pi / 180);

    // 2. Ride edges, straight from each direction's ordered stop list.
    final consecutivePairs = <String>{};
    final unresolved = <String>{};
    final headwayMinutesByRoute = <String, double>{};
    var directionCount = 0;
    var rideEdgeCount = 0;

    for (final rawRoute in routesJson) {
      if (rawRoute is! Map) continue;
      final routeNumber = (rawRoute['route_number'] as String?) ?? '';
      final headway = _routeHeadwayMinutes(rawRoute);
      if (routeNumber.isNotEmpty && headway != null) {
        headwayMinutesByRoute.putIfAbsent(routeNumber, () => headway);
      }
      final directions = rawRoute['directions'];
      if (directions is! List) continue;

      for (final rawDirection in directions) {
        if (rawDirection is! Map) continue;
        final rawStages = rawDirection['ordered_stages'];
        if (rawStages is! List) continue;
        final orderedIds = rawStages.whereType<String>().toList();
        if (orderedIds.isEmpty) continue;

        directionCount++;
        final directionId = (rawDirection['direction_id'] ?? '0').toString();
        final headsign = rawDirection['headsign'] as String?;

        for (var i = 0; i + 1 < orderedIds.length; i++) {
          final fromId = orderedIds[i];
          final toId = orderedIds[i + 1];

          if (!nodes.containsKey(fromId)) unresolved.add(fromId);
          if (!nodes.containsKey(toId)) unresolved.add(toId);
          if (fromId != toId) {
            consecutivePairs.add(_pairKey(fromId, toId));
          }
          if (!nodes.containsKey(fromId) || !nodes.containsKey(toId)) {
            continue;
          }
          if (fromId == toId) continue;

          final from = nodes[fromId]!;
          final to = nodes[toId]!;
          final distance = haversineDistance(
            from.latitude,
            from.longitude,
            to.latitude,
            to.longitude,
          );
          neighbours[fromId]!.add(
            TransitEdge(
              fromStageId: fromId,
              toStageId: toId,
              kind: TransitEdgeKind.ride,
              distanceMeters: distance,
              timeSeconds: distance / kRideSpeedMetersPerSecond +
                  kRideStopPenaltySeconds,
              estimated: true,
              routeNumber: routeNumber,
              directionId: directionId,
              headsign: headsign,
            ),
          );
          rideEdgeCount++;
        }
      }
    }

    // 3. Transfer edges via a 400 m grid. Pairs that are already consecutive on
    //    a route direction are skipped: that connection is a ride, not a walk.
    final grid = <int, Map<int, List<int>>>{};
    for (var index = 0; index < nodeList.length; index++) {
      final node = nodeList[index];
      grid
          .putIfAbsent(_latitudeCell(node.latitude), () => {})
          .putIfAbsent(
            _longitudeCell(node.longitude, metersPerDegreeLongitude),
            () => <int>[],
          )
          .add(index);
    }

    var transferPairCount = 0;
    var transferEdgeCount = 0;
    for (var i = 0; i < nodeList.length; i++) {
      final from = nodeList[i];
      final x = _latitudeCell(from.latitude);
      final y = _longitudeCell(from.longitude, metersPerDegreeLongitude);
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          final bucket = grid[x + dx]?[y + dy];
          if (bucket == null) continue;
          for (final j in bucket) {
            if (j <= i) continue;
            final to = nodeList[j];
            final distance = haversineDistance(
              from.latitude,
              from.longitude,
              to.latitude,
              to.longitude,
            );
            if (distance > kTransferRadiusMeters) continue;
            if (consecutivePairs.contains(_pairKey(from.stageId, to.stageId))) {
              continue;
            }

            final walkSeconds =
                distance * kWalkDetourFactor / kWalkSpeedMetersPerSecond;
            neighbours[from.stageId]!.add(
              TransitEdge(
                fromStageId: from.stageId,
                toStageId: to.stageId,
                kind: TransitEdgeKind.transfer,
                distanceMeters: distance,
                timeSeconds: walkSeconds,
                estimated: true,
              ),
            );
            neighbours[to.stageId]!.add(
              TransitEdge(
                fromStageId: to.stageId,
                toStageId: from.stageId,
                kind: TransitEdgeKind.transfer,
                distanceMeters: distance,
                timeSeconds: walkSeconds,
                estimated: true,
              ),
            );
            transferPairCount++;
            transferEdgeCount += 2;
          }
        }
      }
    }

    // 4. Freeze edge lists and derive per-stage route numbers from the ride
    //    edges (never from `routes_served`, which disagrees for 3 stages).
    final frozenNeighbours = <String, List<TransitEdge>>{};
    final routesByStage = <String, Set<String>>{};
    for (final entry in neighbours.entries) {
      frozenNeighbours[entry.key] = List<TransitEdge>.unmodifiable(entry.value);
      for (final edge in entry.value) {
        if (!edge.isRide) continue;
        final routeNumber = edge.routeNumber;
        if (routeNumber == null || routeNumber.isEmpty) continue;
        routesByStage.putIfAbsent(entry.key, () => <String>{}).add(routeNumber);
        routesByStage
            .putIfAbsent(edge.toStageId, () => <String>{})
            .add(routeNumber);
      }
    }
    final frozenRoutes = <String, List<String>>{
      for (final entry in routesByStage.entries)
        entry.key: List<String>.unmodifiable(entry.value.toList()..sort()),
    };

    stopwatch.stop();
    final graph = TransitGraph._(
      nodes: Map<String, TransitStageNode>.unmodifiable(nodes),
      nodeList: List<TransitStageNode>.unmodifiable(nodeList),
      neighbours: frozenNeighbours,
      routesByStage: frozenRoutes,
      headwayMinutesByRoute: Map<String, double>.unmodifiable(
        headwayMinutesByRoute,
      ),
      grid: grid,
      metersPerDegreeLongitude: metersPerDegreeLongitude,
      stageCountWithDuplicates: stagesJson.length,
      directionCount: directionCount,
      rideEdgeCount: rideEdgeCount,
      transferPairCount: transferPairCount,
      transferEdgeCount: transferEdgeCount,
      unresolvedStageIds: Set<String>.unmodifiable(unresolved),
      buildDuration: stopwatch.elapsed,
    );

    if (logBuild) {
      developer.log(
        'built ${graph.stageCount} stages, ${graph.directionCount} route '
        'directions, ${graph.rideEdgeCount} ride edges, '
        '${graph.transferPairCount} transfer pairs in '
        '${graph.buildDuration.inMilliseconds} ms',
        name: 'navi.transit_graph',
      );
      if (graph.buildDuration.inMilliseconds > kTransitGraphBuildBudgetMs) {
        developer.log(
          'build exceeded the $kTransitGraphBuildBudgetMs ms budget; '
          'precompute the edges as an asset',
          name: 'navi.transit_graph',
          level: 900,
        );
      }
    }

    return graph;
  }

  static int _latitudeCell(double latitude) =>
      (latitude * 111320.0 / kTransferGridCellMeters).floor();

  static int _longitudeCell(
    double longitude,
    double metersPerDegreeLongitude,
  ) =>
      (longitude * metersPerDegreeLongitude / kTransferGridCellMeters).floor();

  static String _pairKey(String a, String b) =>
      a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';

  /// Mean of the declared peak/off-peak headway band midpoints, or null when
  /// the route carries no usable headway data.
  static double? _routeHeadwayMinutes(Map rawRoute) {
    final midpoints = <double>[];
    for (final key in const [
      'peak_headway_min_range',
      'offpeak_headway_min_range',
    ]) {
      final midpoint = _rangeMidpoint(rawRoute[key]);
      if (midpoint != null) midpoints.add(midpoint);
    }
    if (midpoints.isEmpty) return null;
    var sum = 0.0;
    for (final value in midpoints) {
      sum += value;
    }
    return sum / midpoints.length;
  }

  static double? _rangeMidpoint(Object? range) {
    if (range is! List || range.length != 2) return null;
    final first = range[0];
    final second = range[1];
    if (first is! num || second is! num) return null;
    final low = math.min(first.toDouble(), second.toDouble());
    final high = math.max(first.toDouble(), second.toDouble());
    // A zero/negative minimum is not a usable headway (it would mean zero wait).
    if (low <= 0) return null;
    return (low + high) / 2;
  }
}
