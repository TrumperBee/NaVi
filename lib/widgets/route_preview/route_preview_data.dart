import '../../data/fare_matrix_seed.dart';
import '../../models/active_journey.dart';
import '../../models/route_segment.dart';
import '../../models/transport_models.dart';
import '../../services/walk_estimate_service.dart';
import '../../utils/distance_formatter.dart';
import '../pre_trip_card.dart' show PreTripExtras;

/// Which shape the Route Preview takes.
///
/// - [destination]: a full journey preview (walk → ride → walk) with the
///   "Other Routes" list.
/// - [stage]: the user asked to walk to a stage, so the sheet shows the walk
///   plus every route that serves that stage.
enum RoutePreviewMode { destination, stage }

/// Which icon a preview metric row uses.
///
/// Kept for the compact walk / ride chips; the four headline metrics use
/// [RoutePreviewKeyMetricKind] instead.
enum RoutePreviewMetricKind { walk, ride, drive }

/// One of the three metric columns: "8 min" with an optional "(650 m)" or
/// "(12 stops)" bracket underneath.
class RoutePreviewMetric {
  final RoutePreviewMetricKind kind;
  final String time;
  final String? detail;

  const RoutePreviewMetric({
    required this.kind,
    required this.time,
    this.detail,
  });
}

/// The four headline numbers at the top of the sheet.
enum RoutePreviewKeyMetricKind { time, fare, transfers, walk }

/// A single headline metric: a large value and a small label.
class RoutePreviewKeyMetric {
  final RoutePreviewKeyMetricKind kind;
  final String value;
  final String label;

  const RoutePreviewKeyMetric({
    required this.kind,
    required this.value,
    required this.label,
  });
}

/// One row in the vertical journey overview.
enum RoutePreviewStepKind { walk, board, stops, alight, drive }

/// A timeline step: walk to a stage, board a route, the intermediate stops,
/// get off, then walk to the destination.
///
/// [stops] is non-empty only when the GTFS route direction actually names the
/// stages in between, so the row is expandable only when there is something
/// real to reveal.
class RoutePreviewStep {
  final RoutePreviewStepKind kind;
  final String title;
  final String? detail;
  final String? trailing;
  final List<String> stops;
  final bool approximate;

  const RoutePreviewStep({
    required this.kind,
    required this.title,
    this.detail,
    this.trailing,
    this.stops = const [],
    this.approximate = false,
  });

  bool get canExpand => kind == RoutePreviewStepKind.stops && stops.isNotEmpty;
}

/// The single derivation object behind the Route Preview sheet.
///
/// Every string here is read from the confirmed [ActiveJourney], the selected
/// [PathOption] and the stage catalogue — nothing is sample content. Metric
/// values are derived once so the header, the timeline, the metrics and the
/// map can never disagree with each other.
class RoutePreviewData {
  /// "Makadara Stage → Utawala" (or "Walk to Utawala" for a walk-only route).
  final String title;

  /// "via Jogoo Road" — only when the selected route's corridor is known.
  final String? subtitle;

  /// "Route 34" / "Walking" / "Driving".
  final String? routeLabel;

  /// The real route numbers on the selected path, in order. Used by the
  /// yellow route badge in the header.
  final List<String> routeNumbers;

  final Duration totalDuration;
  final RoutePreviewMetric? firstWalk;
  final RoutePreviewMetric? ride;
  final RoutePreviewMetric? lastWalk;
  final int rideCount;

  /// Boarding stage's real name, when the route resolves it.
  final String? boardingStageName;

  /// Fare range, only when the calculator produced a ride fare (> 0).
  final String? fareLabel;

  /// Total walking distance on this journey (all walk legs).
  final double walkDistanceMeters;

  /// The four headline metrics: time, fare (Matatu only), transfers, walk.
  final List<RoutePreviewKeyMetric> keyMetrics;

  /// The ordered walk / board / stops / get off / walk steps.
  final List<RoutePreviewStep> steps;

  /// A short, honest status sentence under the title. Null when there is no
  /// real boarding stage or walk estimate to report.
  final String? statusLine;

  /// True when at least one leg was drawn as a straight-line fallback because
  /// Mapbox walking or driving directions were unavailable. The sheet shows a
  /// small "Approximate route" note, never a warning banner.
  final bool approximateRoute;

  /// True for a direct Car preview, so the sheet can show a car pill/icon
  /// without treating the leg as a Matatu ride.
  final bool hasCar;

  /// Stage mode only: real minutes to reach the stage, rounded exactly like the
  /// metric chip so the header and the description never disagree.
  final int? stageWalkMinutes;

  const RoutePreviewData({
    required this.title,
    required this.subtitle,
    required this.routeLabel,
    this.routeNumbers = const [],
    required this.totalDuration,
    required this.firstWalk,
    required this.ride,
    required this.lastWalk,
    required this.rideCount,
    required this.boardingStageName,
    required this.fareLabel,
    this.walkDistanceMeters = 0,
    this.keyMetrics = const [],
    this.steps = const [],
    this.statusLine,
    this.approximateRoute = false,
    this.hasCar = false,
    this.stageWalkMinutes,
  });

  bool get hasRide => rideCount > 0;
  bool get isWalkOnly => rideCount == 0;
  int get transferCount => rideCount > 1 ? rideCount - 1 : 0;

  /// The first real route number, or null for a walk / car preview.
  String? get primaryRouteNumber =>
      routeNumbers.isEmpty ? null : routeNumbers.first;

  /// Banner sentence: "Board at Makadara Stage". Null when the boarding stage
  /// cannot be named (the banner is then omitted rather than invented).
  String? get boardingText =>
      boardingStageName == null ? null : 'Board at $boardingStageName';

  /// Stage-mode description. Deliberately does NOT repeat the sheet title
  /// ("Walk to Makadara Stage") — it says how long the walk takes and points
  /// at the route list below instead.
  String? get stageBannerText {
    final minutes = stageWalkMinutes;
    if (minutes == null) return null;
    return 'About $minutes min to reach this stage.';
  }

  factory RoutePreviewData.fromJourney({
    required ActiveJourney journey,
    required List<StageModel> stages,
    required String destinationLabel,
    PathOption? selectedPath,
    PreTripExtras? extras,
    bool stageMode = false,
    Map<int, WalkEstimate>? walkEstimates,
  }) {
    StageModel? stageById(String? id) {
      if (id == null || id.isEmpty) return null;
      for (final stage in stages) {
        if (stage.id == id) return stage;
      }
      return null;
    }

    StageModel? asStage(Node node) =>
        node is StageModel ? node : stageById(node.id);

    final stageNodes =
        selectedPath?.path.where((node) => node.type == 'stage').toList() ??
            const <Node>[];

    final rideIndices = <int>[
      for (var i = 0; i < journey.segments.length; i++)
        if (journey.segments[i].mode == SegmentMode.matatu) i,
    ];
    final walkIndices = <int>[
      for (var i = 0; i < journey.segments.length; i++)
        if (journey.segments[i].mode == SegmentMode.walk) i,
    ];
    final carIndices = <int>[
      for (var i = 0; i < journey.segments.length; i++)
        if (journey.segments[i].mode == SegmentMode.car) i,
    ];

    StageModel? firstRideStage;
    StageModel? lastRideStage;
    if (rideIndices.isNotEmpty) {
      firstRideStage =
          stageById(journey.segments[rideIndices.first].fromStageId);
      lastRideStage = stageById(journey.segments[rideIndices.last].toStageId);
    }

    String? boardingStageName;
    String? alightStageName;
    if (rideIndices.isNotEmpty) {
      boardingStageName = firstRideStage?.displayName;
      if (boardingStageName == null && stageNodes.isNotEmpty) {
        boardingStageName = stageNodes.first.displayName;
      }
      alightStageName = lastRideStage?.displayName;
      if (alightStageName == null && stageNodes.isNotEmpty) {
        alightStageName = stageNodes.last.displayName;
      }
    }

    final title = stageMode
        ? 'Walk to $destinationLabel'
        : rideIndices.isNotEmpty
            ? '${_nonEmpty(boardingStageName) ?? 'Start'} → '
                '${_nonEmpty(alightStageName) ?? destinationLabel}'
            : carIndices.isNotEmpty
                ? 'Drive to $destinationLabel'
                : 'Walk to $destinationLabel';

    String? subtitle;
    if (!stageMode) {
      for (final node in stageNodes) {
        final corridor = asStage(node)?.displayCorridor ?? '';
        if (corridor.isNotEmpty) {
          subtitle = 'via $corridor';
          break;
        }
      }
    }

    RoutePreviewMetric walkMetric(int index) {
      final segment = journey.segments[index];
      final estimate = walkEstimates?[index];
      if (estimate != null) {
        return RoutePreviewMetric(
          kind: RoutePreviewMetricKind.walk,
          time: formatDuration(estimate.duration),
          detail:
              '(${estimate.prefix}${DistanceFormatter.format(estimate.distanceMeters)})',
        );
      }
      return RoutePreviewMetric(
        kind: RoutePreviewMetricKind.walk,
        time: formatDuration(segment.estimatedDuration),
        detail:
            '(${segment.approximate ? '~' : ''}${DistanceFormatter.format(segment.distanceMeters)})',
      );
    }

    RoutePreviewMetric? firstWalk;
    RoutePreviewMetric? lastWalk;
    if (stageMode) {
      if (journey.walkDistanceMeters > 0) {
        firstWalk = walkIndices.isEmpty ? null : walkMetric(walkIndices.first);
      }
    } else if (walkIndices.isNotEmpty) {
      firstWalk = walkMetric(walkIndices.first);
      // A single walk leg is shown once; duplicating it as both "first" and
      // "last" would invent a step the journey does not have.
      if (walkIndices.length > 1) {
        lastWalk = walkMetric(walkIndices.last);
      }
    }

    RoutePreviewMetric? ride;
    if (!stageMode && rideIndices.isNotEmpty) {
      final stops = extras?.stopCounts[rideIndices.first];
      ride = RoutePreviewMetric(
        kind: RoutePreviewMetricKind.ride,
        time: formatDuration(journey.matatuDuration),
        detail: stops != null && stops > 0 ? '($stops stops)' : null,
      );
    }

    // A direct Car leg is the only leg, so its own API-reported numbers are the
    // whole journey's numbers — no walking/ride columns are invented around it.
    if (!stageMode && rideIndices.isEmpty && carIndices.isNotEmpty) {
      ride = RoutePreviewMetric(
        kind: RoutePreviewMetricKind.drive,
        time: formatDuration(journey.totalEstimatedDuration),
        detail: '(${DistanceFormatter.format(journey.totalDistanceMeters)})',
      );
    }

    final routeNumbers = <String>[];
    for (final number in selectedPath?.routeNumbers ?? const <String>[]) {
      if (number.isEmpty || number.toLowerCase() == 'walk') continue;
      if (!routeNumbers.contains(number)) routeNumbers.add(number);
    }
    final routeLabel = stageMode || carIndices.isNotEmpty
        ? (carIndices.isNotEmpty && !stageMode ? 'Driving' : 'Walking')
        : rideIndices.isEmpty
            ? 'Walking'
            : routeNumbers.isEmpty
                ? 'Walking'
                : routeNumbers.length == 1
                    ? 'Route ${routeNumbers.first}'
                    : 'Route ${routeNumbers.first} +${routeNumbers.length - 1}';

    // HARD RULE: never surface a KSh 0 ride fare.
    final fareLabel =
        !stageMode && rideIndices.isNotEmpty && journey.fareTotalKsh > 0
            ? _fareRangeLabel(journey)
            : null;

    Duration durationFor(int index) =>
        walkEstimates?[index]?.duration ??
        journey.segments[index].estimatedDuration;

    final adjustedTotal = stageMode
        ? (walkIndices.isEmpty
            ? journey.walkDuration
            : durationFor(walkIndices.first))
        : Duration(
            seconds: journey.segments.asMap().entries.fold<int>(
                  0,
                  (sum, entry) => sum + durationFor(entry.key).inSeconds,
                ),
          );

    final walkSeconds = stageMode && walkIndices.isNotEmpty
        ? durationFor(walkIndices.first).inSeconds
        : journey.walkDuration.inSeconds;
    final stageWalkMinutes = stageMode && walkSeconds > 0
        ? (walkSeconds ~/ 60 + (walkSeconds % 60 >= 30 ? 1 : 0))
            .clamp(1, 999)
            .toInt()
        : null;

    var walkDistance = 0.0;
    for (final index in walkIndices) {
      walkDistance += walkEstimates?[index]?.distanceMeters ??
          journey.segments[index].distanceMeters;
    }

    final hasApproximateEstimate = walkEstimates?.values.any(
            (estimate) => estimate.isRoadResult && estimate.isApproximate) ??
        false;

    final statusLine = stageMode
        ? (stageWalkMinutes == null
            ? null
            : 'About $stageWalkMinutes min to reach this stage.')
        : boardingStageName == null
            ? null
            : 'Board at $boardingStageName';

    final keyMetrics = <RoutePreviewKeyMetric>[
      RoutePreviewKeyMetric(
        kind: RoutePreviewKeyMetricKind.time,
        value: formatDuration(adjustedTotal),
        label: 'Time',
      ),
      if (fareLabel != null)
        RoutePreviewKeyMetric(
          kind: RoutePreviewKeyMetricKind.fare,
          value: fareLabel,
          label: 'Fare',
        ),
      RoutePreviewKeyMetric(
        kind: RoutePreviewKeyMetricKind.transfers,
        value: '${rideIndices.length > 1 ? rideIndices.length - 1 : 0}',
        label: 'Transfers',
      ),
      RoutePreviewKeyMetric(
        kind: RoutePreviewKeyMetricKind.walk,
        value: DistanceFormatter.format(walkDistance),
        label: 'Walk',
      ),
    ];

    final steps = <RoutePreviewStep>[];
    for (var i = 0; i < journey.segments.length; i++) {
      final segment = journey.segments[i];
      final isLast = i == journey.segments.length - 1;
      final distance =
          walkEstimates?[i]?.distanceMeters ?? segment.distanceMeters;
      final duration = walkEstimates?[i]?.duration ?? segment.estimatedDuration;
      final approximate =
          walkEstimates?[i]?.isApproximate ?? segment.approximate;

      switch (segment.mode) {
        case SegmentMode.walk:
          final target = _walkTarget(
            segment,
            destinationLabel: destinationLabel,
            isLast: isLast,
          );
          steps.add(RoutePreviewStep(
            kind: RoutePreviewStepKind.walk,
            title: 'Walk to $target',
            detail: DistanceFormatter.format(distance),
            trailing: formatDuration(duration),
            approximate: approximate,
          ));
        case SegmentMode.car:
          final target = isLast
              ? destinationLabel
              : (_alightTarget(segment) ?? destinationLabel);
          steps.add(RoutePreviewStep(
            kind: RoutePreviewStepKind.drive,
            title: 'Drive to $target',
            detail: DistanceFormatter.format(distance),
            trailing: formatDuration(duration),
            approximate: approximate,
          ));
        case SegmentMode.matatu:
          final routeNumber = segment.routeNumber ?? '';
          final boarding = stageById(segment.fromStageId);
          final alight = stageById(segment.toStageId);
          final headsign = extras?.headsigns[i]?.trim() ?? '';
          final showHeadsign = headsign.isNotEmpty &&
              !headsign.toLowerCase().contains('not recorded');
          steps.add(RoutePreviewStep(
            kind: RoutePreviewStepKind.board,
            title: routeNumber.isEmpty
                ? 'Board matatu'
                : 'Board Route $routeNumber',
            detail: showHeadsign
                ? 'towards $headsign'
                : boarding == null
                    ? null
                    : 'at ${boarding.displayName}',
            trailing: formatDuration(duration),
          ));

          final stopCount = extras?.stopCounts[i];
          if (stopCount != null && stopCount > 0) {
            steps.add(RoutePreviewStep(
              kind: RoutePreviewStepKind.stops,
              title: stopCount == 1 ? '1 stop' : '$stopCount stops',
              detail: (extras?.stopNames[i] ?? const []).isEmpty
                  ? 'Stop names not recorded'
                  : 'Tap to see the stops',
              stops: extras?.stopNames[i] ?? const [],
            ));
          }

          final alightName = alight?.displayName ?? _alightTarget(segment);
          steps.add(RoutePreviewStep(
            kind: RoutePreviewStepKind.alight,
            title:
                alightName == null ? 'Get off here' : 'Get off at $alightName',
            trailing: stopCount == null || stopCount <= 0
                ? null
                : (stopCount == 1 ? '1 stop' : '$stopCount stops'),
          ));
      }
    }

    return RoutePreviewData(
      title: title,
      subtitle: subtitle,
      routeLabel: routeLabel,
      routeNumbers: routeNumbers,
      totalDuration: adjustedTotal,
      firstWalk: firstWalk,
      ride: ride,
      lastWalk: lastWalk,
      rideCount: stageMode ? 0 : rideIndices.length,
      boardingStageName: stageMode ? null : boardingStageName,
      fareLabel: fareLabel,
      walkDistanceMeters: walkDistance,
      keyMetrics: keyMetrics,
      steps: steps,
      statusLine: statusLine,
      approximateRoute: journey.hasApproximateSegment || hasApproximateEstimate,
      hasCar: carIndices.isNotEmpty,
      stageWalkMinutes: stageWalkMinutes,
    );
  }

  /// Same fare-bracket sum as the rest of the app: the lowest and highest
  /// fare in each ride's verified/computed band, added across ride legs.
  static String _fareRangeLabel(ActiveJourney journey) {
    var min = 0;
    var max = 0;
    var withEstimate = 0;
    for (final segment in journey.segments) {
      final estimate = segment.fareEstimate;
      if (segment.mode != SegmentMode.matatu || estimate == null) continue;
      final range = FareMatrix.getFareRange(estimate.tier, estimate.timeOfDay);
      min += range.first;
      max += range.last;
      withEstimate++;
    }
    if (withEstimate == 0) return 'KSh ${journey.fareTotalKsh}';
    if (min == max) return 'KSh $min';
    return 'KSh $min-$max';
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// The stage / place a walk leg leads to. Prefers the real segment label and
  /// falls back to the destination for the final approach.
  static String _walkTarget(
    RouteSegment segment, {
    required String destinationLabel,
    required bool isLast,
  }) {
    const prefix = 'Walk to ';
    final label = segment.label.trim();
    if (label.startsWith(prefix)) {
      final target = label.substring(prefix.length).trim();
      if (target.isNotEmpty) return target;
    }
    return isLast ? destinationLabel : (label.isEmpty ? 'the stage' : label);
  }

  /// The stage a ride leg ends at, from the segment id when the catalogue has
  /// it or from the segment's own "… to <stage>" label otherwise.
  static String? _alightTarget(RouteSegment segment) {
    const marker = ' to ';
    final label = segment.label;
    final index = label.lastIndexOf(marker);
    if (index >= 0) {
      final target = label.substring(index + marker.length).trim();
      if (target.isNotEmpty) return target;
    }
    return null;
  }

  /// "8 min", "1 hr 5 min" — rounded to the nearest minute, matching the rest
  /// of the app's duration copy.
  static String formatDuration(Duration d) {
    final roundedMinutes = d.inMinutes + (d.inSeconds % 60 >= 30 ? 1 : 0);
    if (roundedMinutes < 60) return '$roundedMinutes min';
    final h = roundedMinutes ~/ 60;
    final m = roundedMinutes % 60;
    return m == 0 ? '$h hr' : '$h hr $m min';
  }
}

/// One row in the "Other Routes" list (destination mode).
class RoutePreviewAlternative {
  final PathOption option;
  final String routeLabel;

  /// The first real route number, or an empty string for a walking option.
  final String routeNumber;
  final String title;
  final String timeLabel;

  /// Transfers reported by the pathfinder for this alternative.
  final int transfers;

  /// The walking part of this alternative, when its walk edges name one.
  final String? walkingDistanceLabel;
  final String? fareLabel;

  const RoutePreviewAlternative({
    required this.option,
    required this.routeLabel,
    this.routeNumber = '',
    required this.title,
    required this.timeLabel,
    this.transfers = 0,
    this.walkingDistanceLabel,
    this.fareLabel,
  });

  factory RoutePreviewAlternative.from(
    PathOption option, {
    required String destinationLabel,
  }) {
    final routeNumbers = <String>[
      for (final number in option.routeNumbers)
        if (number.isNotEmpty && number.toLowerCase() != 'walk') number,
    ];
    final routeLabel =
        routeNumbers.isEmpty ? 'Walking' : 'Route ${routeNumbers.first}';

    Node? boardingNode;
    for (final node in option.path) {
      if (node.type == 'stage' && node.name.trim().isNotEmpty) {
        boardingNode = node;
        break;
      }
    }
    final title = boardingNode == null
        ? 'Walk to $destinationLabel'
        : '${boardingNode.displayName} → $destinationLabel';

    var walkMeters = 0.0;
    for (final edge in option.edges) {
      if (edge.routeNumbers.any((number) => number.toLowerCase() == 'walk')) {
        walkMeters += edge.distance;
      }
    }

    return RoutePreviewAlternative(
      option: option,
      routeLabel: routeLabel,
      routeNumber: routeNumbers.isEmpty ? '' : routeNumbers.first,
      title: title,
      timeLabel:
          '≈ ${RoutePreviewData.formatDuration(Duration(seconds: option.totalTime))}',
      transfers: option.transferCount,
      walkingDistanceLabel:
          walkMeters > 0 ? DistanceFormatter.format(walkMeters) : null,
      // Only a positive calculator estimate is shown — never "KSh 0".
      fareLabel:
          option.totalFare > 0 ? 'KSh ${option.totalFare.round()}' : null,
    );
  }
}
