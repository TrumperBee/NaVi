import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/services/distance_calculator.dart';
import 'package:navi_app/services/walk_estimate_service.dart';
import 'package:navi_app/services/walking_directions_service.dart';
import 'package:navi_app/utils/distance_formatter.dart';
import 'package:navi_app/widgets/active_nav/active_nav_data.dart';
import 'package:navi_app/widgets/route_preview/route_preview_data.dart';

const _from = LatLng(-1.2864, 36.8237);
const _to = LatLng(-1.2900, 36.8400);

/// Directions stub so tests never touch the network.
class _FakeWalkingDirections extends WalkingDirectionsService {
  _FakeWalkingDirections({
    required this.distanceMeters,
    required this.durationSeconds,
    this.approximate = false,
  }) : super(accessToken: 'pk.test');

  final double distanceMeters;
  final double durationSeconds;
  final bool approximate;
  int calls = 0;

  @override
  Future<WalkingRoute> route(LatLng from, LatLng to) async {
    calls++;
    return WalkingRoute(
      points: [from, to],
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
      approximate: approximate,
    );
  }
}

ActiveJourney _walkJourney() {
  final segment = RouteSegment.walk(
    label: 'Walk to the stage',
    coordinates: const [_from, _to],
    startPoint: _from,
    endPoint: _to,
  );
  return ActiveJourney(segments: [segment]);
}

void main() {
  group('preview', () {
    test('is the straight-line distance x1.3 at the shared walking pace', () {
      final service = WalkEstimateService(
        directions: _FakeWalkingDirections(
          distanceMeters: 1400,
          durationSeconds: 1020,
        ),
      );

      final estimate = service.preview(_from, _to);
      final direct = DistanceCalculator.distanceMeters(_from, _to);

      expect(estimate.distanceMeters, closeTo(direct * 1.3, 0.01));
      expect(
        estimate.duration.inSeconds,
        (direct * 1.3 / DistanceCalculator.kWalkingSpeedMps).round(),
      );
      expect(estimate.isApproximate, isTrue);
      expect(estimate.isRoadResult, isFalse);
      expect(estimate.prefix, '~');
    });
  });

  group('road result', () {
    test('replaces the preview and uses the Mapbox distance and duration',
        () async {
      final directions = _FakeWalkingDirections(
        distanceMeters: 1400,
        durationSeconds: 1020,
      );
      final service = WalkEstimateService(directions: directions);

      final emissions = await service.estimate(_from, _to).toList();

      expect(emissions, hasLength(2));
      expect(emissions.first.isApproximate, isTrue);
      expect(emissions.first.isRoadResult, isFalse);
      expect(emissions.last.distanceMeters, 1400);
      expect(emissions.last.duration, const Duration(minutes: 17));
      expect(emissions.last.isApproximate, isFalse);
      expect(emissions.last.isRoadResult, isTrue);
      expect(emissions.last.prefix, '');
    });

    test('is cached and shared between screens', () async {
      final directions = _FakeWalkingDirections(
        distanceMeters: 1400,
        durationSeconds: 1020,
      );
      final service = WalkEstimateService(directions: directions);

      final first = await service.resolve(_from, _to);
      final second = await service.resolve(_from, _to);

      expect(second, first);
      expect(directions.calls, 1);
    });

    test('a straight-line fallback stays approximate with a "~"', () async {
      final service = WalkEstimateService(
        directions: _FakeWalkingDirections(
          distanceMeters: 733,
          durationSeconds: 524,
          approximate: true,
        ),
      );

      final estimate = await service.resolve(_from, _to);

      expect(estimate.isApproximate, isTrue);
      expect(estimate.isRoadResult, isTrue);
      expect(estimate.prefix, '~');
    });
  });

  group('one value on every screen path', () {
    test('stage sheet, Route Preview and Active Navigation agree', () async {
      final service = WalkEstimateService(
        directions: _FakeWalkingDirections(
          distanceMeters: 1400,
          durationSeconds: 1020,
        ),
      );

      // The stage sheet asks the service for the resolved road value.
      final stageSheet = await service.resolve(_from, _to);
      final distanceLabel = DistanceFormatter.format(stageSheet.distanceMeters);
      final timeLabel = RoutePreviewData.formatDuration(stageSheet.duration);
      expect(distanceLabel, '1.4 km');
      expect(timeLabel, '17 min');

      final journey = _walkJourney();
      final estimates = {0: stageSheet};

      // Route Preview reads the same estimate through its derivation object.
      final preview = RoutePreviewData.fromJourney(
        journey: journey,
        stages: const [],
        destinationLabel: 'The stage',
        walkEstimates: estimates,
      );
      expect(preview.firstWalk?.detail, '($distanceLabel)');
      expect(preview.firstWalk?.time, timeLabel);

      // Active Navigation reads the same estimate for the banner and panel.
      final nav = ActiveNavData(journey: journey, walkEstimates: estimates);
      expect(nav.banner.trailing, distanceLabel);
      expect(
        nav.remainingDistanceMeters,
        closeTo(stageSheet.distanceMeters, 0.01),
      );
      expect(nav.remainingDuration, stageSheet.duration);
      expect(nav.remainingTimeLabel, '17 min');
    });
  });
}
