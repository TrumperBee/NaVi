import 'package:collection/collection.dart';
import 'package:latlong2/latlong.dart';

import '../models/route_segment.dart';
import '../utils/geo_utils.dart';
import 'fare_calculator_service.dart';
import 'route_builder_service.dart';
import 'route_shape_registry.dart';
import 'transit_graph.dart';

/// Planner constants. The numbers come from the transport-data spec and the
/// task brief; keep them in one place so tests and docs can cite them.
const int kPlannerOriginCandidateLimit = 8;
const int kPlannerDestinationCandidateLimit = 8;
const double kPlannerOriginRadiusMeters = 1000;
const double kPlannerDestinationRadiusMeters = 1200;

/// At most three rides (two transfers) per journey.
const int kPlannerMaxRides = 3;

/// Every transfer also costs five minutes of waiting/connection risk on top of
/// the walk between the two stages.
const double kPlannerTransferPenaltySeconds = 5 * 60;

/// Waiting when the bundle carries no headway for a route: six minutes, and the
/// journey is marked as having an estimated wait.
const double kPlannerFallbackWaitSeconds = 6 * 60;

/// A transit journey whose final walk exceeds this is rejected when any other
/// journey exists, and labelled "Long walk at the end" when nothing else does.
const double kPlannerMaxFinalWalkMeters = 1500;

/// Weights used by the alternative searches. The seconds weight must dominate
/// any plausible journey so "fewest transfers" / "least walking" never trade a
/// transfer or a metre for a shorter ride.
const double _kTransferWeight = 1e9;
const double _kWalkMetersWeight = 1e6;

enum GtfsJourneyObjective { walkOnly, fastest, fewestTransfers, leastWalking }

/// One journey produced by [GtfsPlanner].
///
/// [segments] is the same shape the corridor planner returns: walk, ride,
/// transfer walk, ride, final walk. [totalDuration] includes waiting and the
/// five-minute transfer penalties, which the segment durations do not.
class GtfsJourney {
  const GtfsJourney({
    required this.segments,
    required this.objective,
    required this.totalDuration,
    required this.walkDistanceMeters,
    required this.finalWalkMeters,
    required this.rides,
    required this.transfers,
    required this.estimatedWait,
    required this.routeNumbers,
    required this.stageNames,
    required this.signature,
    this.warning,
  });

  final List<RouteSegment> segments;
  final GtfsJourneyObjective objective;
  final Duration totalDuration;
  final double walkDistanceMeters;
  final double finalWalkMeters;
  final int rides;
  final int transfers;

  /// True when at least one boarding wait used the six-minute fallback because
  /// the route has no headway data in the bundle.
  final bool estimatedWait;

  final List<String> routeNumbers;

  /// Every stage boundary visited, boarding stage first, alighting stage last.
  final List<String> stageNames;

  /// Stable identity of the physical journey, used to remove duplicates.
  final String signature;

  /// Set to "Long walk at the end" when this is the only journey available and
  /// its final walk still exceeds [kPlannerMaxFinalWalkMeters].
  final String? warning;

  bool get walkOnly => objective == GtfsJourneyObjective.walkOnly;

  String get label => switch (objective) {
        GtfsJourneyObjective.walkOnly => 'Walk only',
        GtfsJourneyObjective.fastest => 'Fastest',
        GtfsJourneyObjective.fewestTransfers => 'Fewest transfers',
        GtfsJourneyObjective.leastWalking => 'Least walking',
      };

  /// Human-readable description used by tests and `docs/planner_notes.md`.
  String describe() {
    final buffer = StringBuffer()
      ..writeln('$label — ${_minutes(totalDuration)} min total, '
          '${walkDistanceMeters.round()} m walking, $rides ride(s), '
          '$transfers transfer(s)${estimatedWait ? ', estimated wait' : ''}');
    for (final segment in segments) {
      switch (segment.mode) {
        case SegmentMode.walk:
          buffer.writeln('  walk ${segment.distanceMeters.round()} m '
              '(${_minutes(segment.estimatedDuration)} min) '
              '${segment.label}');
        case SegmentMode.matatu:
          buffer.writeln('  ride ${segment.routeNumber} '
              '${segment.fromStageId} -> ${segment.toStageId} '
              '${segment.distanceMeters.round()} m '
              '(${_minutes(segment.estimatedDuration)} min) '
              '${segment.label}');
        case SegmentMode.car:
          buffer.writeln('  car ${segment.distanceMeters.round()} m '
              '${segment.label}');
      }
    }
    if (warning != null) buffer.writeln('  warning: $warning');
    return buffer.toString().trimRight();
  }

  @override
  String toString() => 'GtfsJourney($label, ${totalDuration.inSeconds}s, '
      '${segments.length} segments)';
}

/// Result of one planner query.
class GtfsPlan {
  const GtfsPlan({
    required this.journeys,
    required this.walkOnly,
    required this.hasTransit,
    required this.boardingCandidates,
    required this.alightingCandidates,
    this.message,
  });

  /// Ordered alternatives, capped at three. Walk-only is first when it is
  /// faster than the best transit journey.
  final List<GtfsJourney> journeys;

  /// Always computed, even when it is not included in [journeys].
  final GtfsJourney walkOnly;

  /// False when no ride connection exists in the bundled data. [journeys] then
  /// contains only [walkOnly] and [message] explains why.
  final bool hasTransit;

  /// Candidate stages considered on each side, nearest first (max 8 each).
  final List<NearbyStage> boardingCandidates;
  final List<NearbyStage> alightingCandidates;

  /// Why no transit journey was returned, or null.
  final String? message;
}

/// RAPTOR-style round search over [TransitGraph] for origin/destination points.
///
/// Every ride comes from a graph ride edge, i.e. a consecutive pair in a route
/// direction's `ordered_stages`, so a route the bundle does not contain is
/// never invented. The graph is immutable; this class has no state.
class GtfsPlanner {
  GtfsPlanner._();

  static GtfsPlan plan({
    required LatLng origin,
    required LatLng destination,
    String destinationLabel = 'destination',
    TransitGraph? graph,
  }) {
    final transitGraph = graph ?? TransitGraph.instance;
    if (transitGraph == null) {
      throw StateError('TransitGraph has not been built or installed');
    }

    final boardingCandidates = transitGraph
        .stagesNear(
          origin.latitude,
          origin.longitude,
          kPlannerOriginRadiusMeters,
        )
        .take(kPlannerOriginCandidateLimit)
        .toList(growable: false);

    final alightingCandidates = transitGraph
        .stagesNear(
          destination.latitude,
          destination.longitude,
          kPlannerDestinationRadiusMeters,
        )
        .take(kPlannerDestinationCandidateLimit)
        .toList(growable: false);

    final walkOnly = _walkOnlyJourney(
      origin: origin,
      destination: destination,
      destinationLabel: destinationLabel,
    );

    final alightingIds = {
      for (final candidate in alightingCandidates) candidate.stage.stageId,
    };

    final outcomes = <_SearchOutcome>[];
    for (final objective in const [
      _Objective.fastest,
      _Objective.fewestTransfers,
      _Objective.leastWalking,
    ]) {
      final outcome = _search(
        graph: transitGraph,
        origin: origin,
        destination: destination,
        destinationLabel: destinationLabel,
        boardingCandidates: boardingCandidates,
        alightingIds: alightingIds,
        objective: objective,
      );
      if (outcome != null) outcomes.add(outcome);
    }

    if (outcomes.isEmpty) {
      return GtfsPlan(
        journeys: List<GtfsJourney>.unmodifiable([walkOnly]),
        walkOnly: walkOnly,
        hasTransit: false,
        boardingCandidates: List<NearbyStage>.unmodifiable(boardingCandidates),
        alightingCandidates:
            List<NearbyStage>.unmodifiable(alightingCandidates),
        message: 'No matatu connection found in the bundled data between these '
            'points. Walking is the only option.',
      );
    }

    final journeys = _selectAlternatives(
      outcomes: outcomes,
      walkOnly: walkOnly,
    );

    return GtfsPlan(
      journeys: List<GtfsJourney>.unmodifiable(journeys),
      walkOnly: walkOnly,
      hasTransit: journeys.any((journey) => !journey.walkOnly),
      boardingCandidates: List<NearbyStage>.unmodifiable(boardingCandidates),
      alightingCandidates: List<NearbyStage>.unmodifiable(alightingCandidates),
      message: journeys.any((journey) => !journey.walkOnly)
          ? null
          : 'No matatu connection found in the bundled data between these '
              'points. Walking is the only option.',
    );
  }

  /// Applies the long-final-walk rule, removes duplicate physical journeys and
  /// puts walk-only first when it beats the best transit journey.
  static List<GtfsJourney> _selectAlternatives({
    required List<_SearchOutcome> outcomes,
    required GtfsJourney walkOnly,
  }) {
    final acceptable = <GtfsJourney>[];
    final rejected = <GtfsJourney>[];

    for (final outcome in outcomes) {
      final journey = outcome.journey;
      if (journey.finalWalkMeters > kPlannerMaxFinalWalkMeters) {
        rejected.add(journey);
      } else {
        acceptable.add(journey);
      }
    }

    var transit = acceptable;
    if (transit.isEmpty) {
      // Nothing else exists: keep the best rejected journey but say so.
      rejected.sort(
        (a, b) => a.totalDuration.compareTo(b.totalDuration),
      );
      final best = rejected.first;
      transit = [
        GtfsJourney(
          segments: best.segments,
          objective: best.objective,
          totalDuration: best.totalDuration,
          walkDistanceMeters: best.walkDistanceMeters,
          finalWalkMeters: best.finalWalkMeters,
          rides: best.rides,
          transfers: best.transfers,
          estimatedWait: best.estimatedWait,
          routeNumbers: best.routeNumbers,
          stageNames: best.stageNames,
          signature: best.signature,
          warning: 'Long walk at the end',
        ),
      ];
    }

    // Remove duplicates first: three objectives often resolve to one physical
    // journey, and only one of it should be shown.
    final seen = <String>{};
    final unique = <GtfsJourney>[];
    for (final journey in transit) {
      if (seen.add(journey.signature)) unique.add(journey);
    }

    final bestTransit = unique.reduce(
      (a, b) => a.totalDuration <= b.totalDuration ? a : b,
    );

    final ordered = <GtfsJourney>[];
    if (walkOnly.totalDuration < bestTransit.totalDuration) {
      ordered.add(walkOnly);
    }
    ordered.addAll(unique);

    return ordered.take(3).toList(growable: false);
  }

  static _SearchOutcome? _search({
    required TransitGraph graph,
    required LatLng origin,
    required LatLng destination,
    required String destinationLabel,
    required List<NearbyStage> boardingCandidates,
    required Set<String> alightingIds,
    required _Objective objective,
  }) {
    final queue = PriorityQueue<_QueueEntry>();
    final dist = <_State, _Label>{};
    final prev = <_State, _Prev?>{};

    for (final candidate in boardingCandidates) {
      final meters = _walkMetersBetween(
        origin.latitude,
        origin.longitude,
        candidate.stage.latitude,
        candidate.stage.longitude,
      );
      final seconds = meters / kWalkSpeedMetersPerSecond;
      final state = _State(
        stageId: candidate.stage.stageId,
        rides: 0,
        routeKey: '',
      );
      final label = _Label(
        cost: objective.cost(dtSeconds: seconds, walkMeters: meters),
        timeSeconds: seconds,
        walkMeters: meters,
        rides: 0,
        transfers: 0,
        routeKey: '',
        usedFallbackWait: false,
      );
      final existing = dist[state];
      if (existing == null || label.cost < existing.cost) {
        dist[state] = label;
        prev[state] = null;
        queue.add(_QueueEntry(state: state, label: label));
      }
    }

    _Goal? bestAcceptable;
    _Goal? bestRejected;

    while (queue.isNotEmpty) {
      final entry = queue.removeFirst();
      final current = dist[entry.state];
      if (current == null || entry.label.cost > current.cost) continue;

      // Dijkstra pops in cost order. If the cheapest accepted goal is no worse
      // than this state's cost, no later state can beat it (the final walk only
      // adds cost).
      final accepted = bestAcceptable;
      if (accepted != null && entry.label.cost >= accepted.goalCost - 1e-9) {
        break;
      }

      final stage = graph.stage(entry.state.stageId);
      if (stage == null) continue;

      if (entry.state.rides >= 1 && alightingIds.contains(stage.stageId)) {
        final finalWalkMeters = _walkMetersBetween(
          stage.latitude,
          stage.longitude,
          destination.latitude,
          destination.longitude,
        );
        final finalWalkSeconds = finalWalkMeters / kWalkSpeedMetersPerSecond;
        final goalCost = entry.label.cost +
            finalWalkSeconds +
            objective.walkCost(finalWalkMeters);
        final goal = _Goal(
          state: entry.state,
          label: entry.label,
          finalWalkMeters: finalWalkMeters,
          finalWalkSeconds: finalWalkSeconds,
          goalCost: goalCost,
        );
        if (finalWalkMeters > kPlannerMaxFinalWalkMeters) {
          if (bestRejected == null || goal.goalCost < bestRejected.goalCost) {
            bestRejected = goal;
          }
        } else if (bestAcceptable == null ||
            goal.goalCost < bestAcceptable.goalCost) {
          bestAcceptable = goal;
        }
      }

      for (final edge in graph.neighbours(stage.stageId)) {
        if (edge.isTransfer) {
          // Before the first ride there is nothing to transfer from: the origin
          // candidates are the only boarding points the brief allows.
          if (entry.state.rides == 0) continue;
          final walkMeters = edge.distanceMeters * kWalkDetourFactor;
          final dt = edge.timeSeconds;
          final nextState = _State(
            stageId: edge.toStageId,
            rides: entry.state.rides,
            routeKey: '',
          );
          _relax(
            queue: queue,
            dist: dist,
            prev: prev,
            from: entry.state,
            edge: edge,
            nextState: nextState,
            label: _Label(
              cost: entry.label.cost +
                  objective.cost(dtSeconds: dt, walkMeters: walkMeters),
              timeSeconds: entry.label.timeSeconds + dt,
              walkMeters: entry.label.walkMeters + walkMeters,
              rides: entry.state.rides,
              transfers: entry.label.transfers,
              routeKey: '',
              usedFallbackWait: entry.label.usedFallbackWait,
            ),
          );
          continue;
        }

        final routeKey = '${edge.routeNumber}|${edge.directionId}';
        final continuingRide =
            entry.state.rides > 0 && entry.state.routeKey == routeKey;
        if (continuingRide) {
          final dt = edge.timeSeconds;
          final nextState = _State(
            stageId: edge.toStageId,
            rides: entry.state.rides,
            routeKey: routeKey,
          );
          _relax(
            queue: queue,
            dist: dist,
            prev: prev,
            from: entry.state,
            edge: edge,
            nextState: nextState,
            label: _Label(
              cost: entry.label.cost +
                  objective.cost(dtSeconds: dt, walkMeters: 0),
              timeSeconds: entry.label.timeSeconds + dt,
              walkMeters: entry.label.walkMeters,
              rides: entry.state.rides,
              transfers: entry.label.transfers,
              routeKey: routeKey,
              usedFallbackWait: entry.label.usedFallbackWait,
            ),
          );
          continue;
        }

        if (entry.state.rides >= kPlannerMaxRides) continue;

        final headway = graph.headwayMinutes(edge.routeNumber ?? '');
        final bool usedFallbackWait;
        final double waitSeconds;
        if (headway == null) {
          usedFallbackWait = true;
          waitSeconds = kPlannerFallbackWaitSeconds;
        } else {
          usedFallbackWait = false;
          waitSeconds = headway * 60 / 2;
        }
        final transferDelta = entry.state.rides >= 1 ? 1 : 0;
        final dt = edge.timeSeconds +
            waitSeconds +
            transferDelta * kPlannerTransferPenaltySeconds;
        final nextState = _State(
          stageId: edge.toStageId,
          rides: entry.state.rides + 1,
          routeKey: routeKey,
        );
        _relax(
          queue: queue,
          dist: dist,
          prev: prev,
          from: entry.state,
          edge: edge,
          nextState: nextState,
          label: _Label(
            cost: entry.label.cost +
                objective.cost(
                  dtSeconds: dt,
                  walkMeters: 0,
                  transferDelta: transferDelta,
                ),
            timeSeconds: entry.label.timeSeconds + dt,
            walkMeters: entry.label.walkMeters,
            rides: entry.state.rides + 1,
            transfers: entry.label.transfers + transferDelta,
            routeKey: routeKey,
            usedFallbackWait: entry.label.usedFallbackWait || usedFallbackWait,
          ),
        );
      }
    }

    final goal = bestAcceptable ?? bestRejected;
    if (goal == null) return null;

    return _SearchOutcome(
      journey: _buildJourney(
        graph: graph,
        origin: origin,
        destination: destination,
        destinationLabel: destinationLabel,
        goal: goal,
        objective: objective.objective,
        prev: prev,
      ),
    );
  }

  static void _relax({
    required PriorityQueue<_QueueEntry> queue,
    required Map<_State, _Label> dist,
    required Map<_State, _Prev?> prev,
    required _State from,
    required TransitEdge edge,
    required _State nextState,
    required _Label label,
  }) {
    final existing = dist[nextState];
    if (existing != null && existing.cost <= label.cost) return;
    dist[nextState] = label;
    prev[nextState] = _Prev(previous: from, edge: edge);
    queue.add(_QueueEntry(state: nextState, label: label));
  }

  static GtfsJourney _buildJourney({
    required TransitGraph graph,
    required LatLng origin,
    required LatLng destination,
    required String destinationLabel,
    required _Goal goal,
    required GtfsJourneyObjective objective,
    required Map<_State, _Prev?> prev,
  }) {
    final edges = <TransitEdge>[];
    var cursor = goal.state;
    while (true) {
      final previous = prev[cursor];
      if (previous == null) break;
      edges.add(previous.edge);
      cursor = previous.previous;
    }
    final orderedEdges = edges.reversed.toList(growable: false);

    final boardingStage = graph.stage(cursor.stageId);
    if (boardingStage == null) {
      throw StateError(
          'Planner path starts at an unknown stage ${cursor.stageId}');
    }

    final segments = <RouteSegment>[];
    final stageNames = <String>[boardingStage.name];

    final initialMeters = _walkMetersBetween(
      origin.latitude,
      origin.longitude,
      boardingStage.latitude,
      boardingStage.longitude,
    );
    if (initialMeters >= 1.0) {
      segments.add(_walkSegment(
        label: 'Walk to ${boardingStage.name}',
        from: origin,
        to: LatLng(boardingStage.latitude, boardingStage.longitude),
        meters: initialMeters,
        seconds: initialMeters / kWalkSpeedMetersPerSecond,
      ));
    }

    String? rideRoute;
    String? rideKey;
    String? rideDirectionId;
    String? rideStartStageId;
    String? rideEndStageId;
    var rideSeconds = 0.0;
    var rideDistanceMeters = 0.0;

    void flushRide() {
      final route = rideRoute;
      final fromId = rideStartStageId;
      final toId = rideEndStageId;
      if (route == null || fromId == null || toId == null) return;
      final fromNode = graph.stage(fromId);
      final toNode = graph.stage(toId);
      if (fromNode == null || toNode == null) return;

      final from = LatLng(fromNode.latitude, fromNode.longitude);
      final to = LatLng(toNode.latitude, toNode.longitude);
      var segment = RouteSegment.matatu(
        label: 'Ride $route to ${toNode.name}',
        coordinates: _rideGeometry(
          routeNumber: route,
          directionId: rideDirectionId ?? '',
          from: from,
          to: to,
        ),
        routeNumber: route,
        startPoint: from,
        endPoint: to,
        fromStageId: fromId,
        toStageId: toId,
      );
      // Geometry is the only thing shapes change. The shown distance stays the
      // graph's straight-line ride distance, so the fare estimate is unchanged,
      // and the duration stays the 18 km/h + 30 s/stop planning model instead
      // of `RouteSegment.matatu`'s 20 km/h default.
      segment = segment.copyWith(
        distanceMeters: rideDistanceMeters,
        estimatedDuration: Duration(seconds: rideSeconds.round()),
      );
      segments.add(segment.copyWith(
        fareEstimate: FareCalculatorService.calculateFare(segment),
      ));
    }

    for (final edge in orderedEdges) {
      final toNode = graph.stage(edge.toStageId);
      if (toNode == null) continue;

      if (edge.isTransfer) {
        flushRide();
        rideRoute = null;
        rideKey = null;
        rideDirectionId = null;
        rideStartStageId = null;
        rideEndStageId = null;
        rideSeconds = 0;
        rideDistanceMeters = 0;

        final fromNode = graph.stage(edge.fromStageId);
        if (fromNode == null) continue;
        final meters = edge.distanceMeters * kWalkDetourFactor;
        segments.add(_walkSegment(
          label: 'Walk to ${toNode.name}',
          from: LatLng(fromNode.latitude, fromNode.longitude),
          to: LatLng(toNode.latitude, toNode.longitude),
          meters: meters,
          seconds: edge.timeSeconds,
        ));
        stageNames.add(toNode.name);
        continue;
      }

      final key = '${edge.routeNumber}|${edge.directionId}';
      if (rideRoute == null || rideKey != key) {
        flushRide();
        rideRoute = edge.routeNumber;
        rideKey = key;
        rideDirectionId = edge.directionId;
        rideStartStageId = edge.fromStageId;
        rideEndStageId = edge.toStageId;
        rideSeconds = edge.timeSeconds;
        rideDistanceMeters = edge.distanceMeters;
      } else {
        rideEndStageId = edge.toStageId;
        rideSeconds += edge.timeSeconds;
        rideDistanceMeters += edge.distanceMeters;
      }
      stageNames.add(toNode.name);
    }
    flushRide();

    final alightingStage = graph.stage(goal.state.stageId);
    if (alightingStage == null) {
      throw StateError(
        'Planner path ends at an unknown stage ${goal.state.stageId}',
      );
    }
    if (goal.finalWalkMeters >= 1.0) {
      segments.add(_walkSegment(
        label: 'Walk to $destinationLabel',
        from: LatLng(alightingStage.latitude, alightingStage.longitude),
        to: destination,
        meters: goal.finalWalkMeters,
        seconds: goal.finalWalkSeconds,
      ));
    }

    final routeNumbers = <String>[];
    for (final edge in orderedEdges) {
      if (!edge.isRide) continue;
      final route = edge.routeNumber;
      if (route == null || route.isEmpty) continue;
      if (!routeNumbers.contains(route)) routeNumbers.add(route);
    }

    final signature = _signatureFor(orderedEdges);
    final mergedSegments = _mergeAdjacentWalks(segments);

    return GtfsJourney(
      segments: List<RouteSegment>.unmodifiable(mergedSegments),
      objective: objective,
      totalDuration: Duration(
        seconds: (goal.label.timeSeconds + goal.finalWalkSeconds).round(),
      ),
      walkDistanceMeters: goal.label.walkMeters + goal.finalWalkMeters,
      finalWalkMeters: goal.finalWalkMeters,
      rides: goal.label.rides,
      transfers: goal.label.transfers,
      estimatedWait: goal.label.usedFallbackWait,
      routeNumbers: List<String>.unmodifiable(routeNumbers),
      stageNames: List<String>.unmodifiable(stageNames),
      signature: signature,
    );
  }

  static GtfsJourney _walkOnlyJourney({
    required LatLng origin,
    required LatLng destination,
    required String destinationLabel,
  }) {
    final meters = _walkMetersBetween(
      origin.latitude,
      origin.longitude,
      destination.latitude,
      destination.longitude,
    );
    final seconds = meters / kWalkSpeedMetersPerSecond;
    final segment = RouteSegment.walk(
      label: 'Walk to $destinationLabel',
      coordinates: [origin, destination],
      startPoint: origin,
      endPoint: destination,
      distanceMeters: meters,
      estimatedDuration: Duration(seconds: seconds.round()),
      approximate: true,
    );
    return GtfsJourney(
      segments: List<RouteSegment>.unmodifiable([segment]),
      objective: GtfsJourneyObjective.walkOnly,
      totalDuration: Duration(seconds: seconds.round()),
      walkDistanceMeters: meters,
      finalWalkMeters: meters,
      rides: 0,
      transfers: 0,
      estimatedWait: false,
      routeNumbers: const [],
      stageNames: const [],
      signature: 'walk-only',
    );
  }

  /// A transfer walk followed by the final walk is one continuous walk. Merge
  /// them so the rider sees a single leg instead of two back-to-back ones.
  static List<RouteSegment> _mergeAdjacentWalks(List<RouteSegment> segments) {
    final merged = <RouteSegment>[];
    for (final segment in segments) {
      if (merged.isEmpty ||
          segment.mode != SegmentMode.walk ||
          merged.last.mode != SegmentMode.walk) {
        merged.add(segment);
        continue;
      }
      final previous = merged.removeLast();
      final coordinates = <LatLng>[...previous.coordinates];
      for (final point in segment.coordinates.skip(1)) {
        coordinates.add(point);
      }
      merged.add(RouteSegment.walk(
        label: segment.label,
        coordinates: coordinates,
        startPoint: previous.startPoint,
        endPoint: segment.endPoint,
        distanceMeters: previous.distanceMeters + segment.distanceMeters,
        estimatedDuration:
            previous.estimatedDuration + segment.estimatedDuration,
        approximate: true,
      ));
    }
    return merged;
  }

  static RouteSegment _walkSegment({
    required String label,
    required LatLng from,
    required LatLng to,
    required double meters,
    required double seconds,
  }) {
    return RouteSegment.walk(
      label: label,
      coordinates: [from, to],
      startPoint: from,
      endPoint: to,
      distanceMeters: meters,
      estimatedDuration: Duration(seconds: seconds.round()),
      approximate: true,
    );
  }

  /// Ride geometry in fallback order:
  ///   1. the Digital Matatus shape between the two stages (when the shape
  ///      runs in the ride's direction);
  ///   2. the corridor slice the corridor planner uses;
  ///   3. the straight stage-to-stage line.
  static List<LatLng> _rideGeometry({
    required String routeNumber,
    required String directionId,
    required LatLng from,
    required LatLng to,
  }) {
    final shape = RouteShapeRegistry.instance?.slice(
      routeNumber,
      directionId,
      from,
      to,
    );
    if (shape != null && shape.length >= 2) return shape;

    final corridor = RouteBuilderService.corridorGeometryForRide(
      routeNumber,
      from,
      to,
    );
    if (corridor != null && corridor.length >= 2) return corridor;

    return List<LatLng>.unmodifiable([from, to]);
  }

  /// Straight-line distance × the shared 1.3 detour factor, matching the
  /// transfer-walk model in [TransitGraph] and the walking-estimate service.
  static double _walkMetersBetween(
    double fromLat,
    double fromLng,
    double toLat,
    double toLng,
  ) {
    return haversineDistance(fromLat, fromLng, toLat, toLng) *
        kWalkDetourFactor;
  }

  static String _signatureFor(List<TransitEdge> edges) {
    final parts = <String>[];
    for (final edge in edges) {
      if (edge.isRide) {
        parts.add('ride:${edge.routeNumber}|${edge.directionId}|'
            '${edge.fromStageId}>${edge.toStageId}');
      } else {
        parts.add('walk:${edge.fromStageId}>${edge.toStageId}');
      }
    }
    return parts.join(';');
  }
}

String _minutes(Duration duration) =>
    (duration.inSeconds / 60).toStringAsFixed(1);

enum _Objective {
  fastest,
  fewestTransfers,
  leastWalking;

  GtfsJourneyObjective get objective => switch (this) {
        _Objective.fastest => GtfsJourneyObjective.fastest,
        _Objective.fewestTransfers => GtfsJourneyObjective.fewestTransfers,
        _Objective.leastWalking => GtfsJourneyObjective.leastWalking,
      };

  double cost({
    required double dtSeconds,
    required double walkMeters,
    int transferDelta = 0,
  }) {
    return switch (this) {
      _Objective.fastest => dtSeconds,
      _Objective.fewestTransfers =>
        dtSeconds + transferDelta * _kTransferWeight,
      _Objective.leastWalking => dtSeconds + walkMeters * _kWalkMetersWeight,
    };
  }

  /// The final walk is not an edge, so the search adds its cost explicitly.
  double walkCost(double walkMeters) => switch (this) {
        _Objective.leastWalking => walkMeters * _kWalkMetersWeight,
        _ => 0,
      };
}

class _State {
  const _State({
    required this.stageId,
    required this.rides,
    required this.routeKey,
  });

  final String stageId;
  final int rides;

  /// `routeNumber|directionId` of the ride currently being used, or '' when
  /// standing at a stage (after a transfer walk). `/` and `|` are safe here
  /// because this value is only used for equality, never parsed.
  final String routeKey;

  @override
  bool operator ==(Object other) =>
      other is _State &&
      other.stageId == stageId &&
      other.rides == rides &&
      other.routeKey == routeKey;

  @override
  int get hashCode => Object.hash(stageId, rides, routeKey);

  @override
  String toString() => '$_State($stageId, rides: $rides, key: $routeKey)';
}

class _Label {
  const _Label({
    required this.cost,
    required this.timeSeconds,
    required this.walkMeters,
    required this.rides,
    required this.transfers,
    required this.routeKey,
    required this.usedFallbackWait,
  });

  final double cost;
  final double timeSeconds;
  final double walkMeters;
  final int rides;
  final int transfers;
  final String routeKey;
  final bool usedFallbackWait;
}

class _Prev {
  const _Prev({required this.previous, required this.edge});

  final _State previous;
  final TransitEdge edge;
}

class _Goal {
  const _Goal({
    required this.state,
    required this.label,
    required this.finalWalkMeters,
    required this.finalWalkSeconds,
    required this.goalCost,
  });

  final _State state;
  final _Label label;
  final double finalWalkMeters;
  final double finalWalkSeconds;
  final double goalCost;
}

class _SearchOutcome {
  const _SearchOutcome({required this.journey});

  final GtfsJourney journey;
}

class _QueueEntry implements Comparable<_QueueEntry> {
  const _QueueEntry({required this.state, required this.label});

  final _State state;
  final _Label label;

  @override
  int compareTo(_QueueEntry other) {
    final byCost = label.cost.compareTo(other.label.cost);
    if (byCost != 0) return byCost;
    final byTime = label.timeSeconds.compareTo(other.label.timeSeconds);
    if (byTime != 0) return byTime;
    return state.toString().compareTo(other.state.toString());
  }
}
