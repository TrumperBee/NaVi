import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/journey_record.dart';
import 'package:navi_app/models/proximity_threshold.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/models/search_result.dart';
import 'package:navi_app/models/travel_mode.dart';
import 'package:navi_app/services/distance_calculator.dart';
import 'package:navi_app/services/driving_directions_service.dart';
import 'package:navi_app/services/gps_jitter_filter.dart';
import 'package:navi_app/services/location_service.dart';
import 'package:navi_app/services/proximity_alert_service.dart';
import 'package:navi_app/services/journey_planner_service.dart';
import 'package:navi_app/services/polyline_renderer.dart';
import 'package:navi_app/services/tts_service.dart';
import 'package:navi_app/services/walking_directions_service.dart';
import 'package:navi_app/features/map/mapbox_map_manager.dart';

class ActiveJourneyViewModel extends ChangeNotifier {
  final MapboxMapManager _mapManager;
  final PolylineRendererService _polylineRenderer;
  final ProximityAlertService _proximityService;
  final WalkingDirectionsService _walkingDirectionsService;
  final DrivingDirectionsService _drivingDirectionsService;

  ActiveJourney? _activeJourney;
  String _currentInstruction = '';
  StreamSubscription<Position>? _positionSubscription;
  final GpsFilter _positionFilter = GpsFilter();
  bool _isJourneyActive = false;
  Timer? _instructionUpdateTimer;
  int _lastSegmentIndex = -1;
  DateTime? _lastRerouteAt;
  bool _rerouteInFlight = false;

  /// Throttle for route-ahead camera flights. The home screen's older 12 m
  /// recentre is deliberately ignored while navigation owns the camera.
  LatLng? _lastCameraTarget;
  bool? _lastCameraRiding;
  Timer? _cameraRetryTimer;

  String? _originLabel;
  String? _destinationLabel;
  bool _completionRecorded = false;

  /// Invoked exactly once when a live journey completes (the traveller
  /// reaches the destination) so the owner can persist a [JourneyRecord].
  /// Never fired for cancelled trips.
  ValueChanged<JourneyRecord>? onJourneyCompleted;

  ActiveJourneyViewModel(
    this._mapManager, {
    WalkingDirectionsService? walkingDirectionsService,
    DrivingDirectionsService? drivingDirectionsService,
  })  : _polylineRenderer = PolylineRendererService(_mapManager),
        _proximityService = ProximityAlertService(),
        _walkingDirectionsService =
            walkingDirectionsService ?? WalkingDirectionsService(),
        _drivingDirectionsService =
            drivingDirectionsService ?? DrivingDirectionsService();

  ActiveJourney? get activeJourney => _activeJourney;
  String get currentInstruction => _currentInstruction;
  bool get isJourneyActive => _isJourneyActive;
  RouteSegment? get currentSegment => _activeJourney?.currentSegment;
  List<RouteSegment> get segments => _activeJourney?.segments ?? [];
  int get currentSegmentIndex => _activeJourney?.currentSegmentIndex ?? 0;
  double get progressAlongCurrentSegment =>
      _activeJourney?.progressAlongCurrentSegment ?? 0.0;
  bool get isComplete => _activeJourney?.isComplete ?? false;
  Stream<ProximityAlertEvent> get proximityEvents => _proximityService.events;

  /// Keeps the live route line in the current theme's blue (and re-renders it
  /// when the theme actually changes, since annotations do not restyle
  /// themselves).
  void setDarkMode(bool isDark) {
    if (_polylineRenderer.isDark == isDark) return;
    _polylineRenderer.isDark = isDark;
    if (_isJourneyActive && _activeJourney != null) {
      _polylineRenderer.updateCurrentSegment(_activeJourney!,
          debugEvent: 'theme_change');
    }
  }

  /// Start a new journey from origin to destination
  Future<void> startJourney({
    required LatLng origin,
    required SearchResult destination,
    TravelMode mode = TravelMode.matatu,
    bool preferWalkingPaths = false,
    bool avoidBusyJunctions = false,
    String? originLabel,
    String? destinationLabel,
  }) async {
    // Build the journey in the mode the rider actually chose. Without this,
    // a Walk/Car preview that skipped its confirmed build would silently fall
    // back to the Matatu stage graph.
    final journey = await JourneyPlannerService.build(
      origin: origin,
      destination: destination,
      mode: mode,
      preferWalkingPaths: preferWalkingPaths,
      avoidBusyJunctions: avoidBusyJunctions,
    );

    await startJourneyWith(journey,
        originLabel: originLabel, destinationLabel: destinationLabel);
  }

  /// Adopt an already-built journey (e.g. the pre-trip confirmed route) so
  /// the route is computed exactly once and shared by preview + live nav.
  Future<void> startJourneyWith(
    ActiveJourney journey, {
    String? originLabel,
    String? destinationLabel,
  }) async {
    debugPrint('[ACTIVE_NAV] enter startJourneyWith');
    _activeJourney = journey;
    _isJourneyActive = true;
    _positionFilter.reset();
    _lastSegmentIndex = journey.currentSegmentIndex;
    _originLabel = originLabel;
    _destinationLabel = destinationLabel;
    _completionRecorded = false;
    _currentInstruction = _generateInstruction(journey.currentSegment);

    // Initialize proximity alerts for the first segment
    _updateProximityTarget();

    // Active Navigation now owns the map: suppress the home screen's green
    // stage markers and give the live renderer priority over home's writes.
    await _mapManager.setActiveNavigationMode(true);

    // Render the full journey on map
    await _polylineRenderer.renderJourney(journey,
        navigationLine: true, debugEvent: 'first_frame');
    await _updateNavigationCamera(force: true);

    // Start GPS tracking (reuse existing stream pattern)
    _startPositionTracking();

    // Start instruction update timer
    _startInstructionTimer();

    notifyListeners();
  }

  /// Re-render the current journey route on the map. Called when the map
  /// widget is (re)created during live navigation so the polyline survives an
  /// instance swap.
  Future<void> reRenderJourney() async {
    final journey = _activeJourney;
    if (journey == null) return;
    await _mapManager.setActiveNavigationMode(true);
    await _polylineRenderer.renderJourney(journey,
        navigationLine: true, debugEvent: 'map_recreated');
    await _updateNavigationCamera(force: true);
  }

  /// Start listening to GPS position updates. Accuracy follows the current
  /// "High accuracy mode" setting via [LocationService], so the toggle has a
  /// real effect on the live stream (not just one-shot position reads).
  void _startPositionTracking() {
    _positionSubscription?.cancel();
    _positionSubscription = LocationService()
        .startLiveTracking(
          distanceFilter: GpsFilter.defaultMinimumDistanceMeters,
        )
        .listen(_onPositionUpdate);
  }

  /// Restarts the live position stream (used when the high-accuracy setting
  /// changes mid-journey — the geolocator stream is fixed at creation time).
  void reconfigurePositionStream() {
    if (!_isJourneyActive) return;
    _startPositionTracking();
  }

  @visibleForTesting
  void handlePositionUpdateForTest(Position position) => _onPositionUpdate(position);

  void _onPositionUpdate(Position position) {
    if (!_isJourneyActive || _activeJourney == null) return;

    final latLng = LatLng(position.latitude, position.longitude);
    // Ignore fixes that only reflect GPS jitter. The native puck is the only
    // mark allowed to follow the live stream, and even it should not twitch on
    // sub-5m noise.
    if (!_positionFilter.shouldAccept(position)) return;
    _mapManager.updateUserLocation(position);
    _activeJourney!.updatePosition(latLng);

    // Update polyline rendering: the blue line is rebuilt from the user's new
    // position forward, while earlier geometry stays as the grey traveled leg.
    _polylineRenderer.updateCurrentSegment(_activeJourney!,
        debugEvent: 'gps_update');

    // Keep the next stretch of route framed and the camera north-up.
    _updateNavigationCamera();
    unawaited(_maybeReroute(latLng));

    // Check proximity alerts
    _proximityService.checkProximity(latLng);

    // Check if segment changed
    _checkSegmentTransition();

    _currentInstruction = _generateInstruction(_activeJourney!.currentSegment);

    // Progress bar, timeline and remaining-time metrics move with EVERY
    // position update, not just when the instruction text changes — always
    // notify or the HUD appears frozen.
    notifyListeners();

    // Check if journey complete
    if (_activeJourney!.isComplete) {
      _completeJourney();
    }
  }

  static const double _offRouteThresholdMeters = 40;
  static const Duration _rerouteCooldown = Duration(seconds: 15);

  Future<void> _maybeReroute(LatLng user) async {
    final journey = _activeJourney;
    if (!_isJourneyActive || journey == null || _rerouteInFlight) return;
    final segment = journey.currentSegment;
    if (segment == null) return;
    if (segment.mode != SegmentMode.walk && segment.mode != SegmentMode.car) return;

    final remaining = PolylineRendererService.remainingCoordinatesFromUser(journey);
    if (remaining.length < 2) return;
    final distance = _distanceToPolylineMeters(user, remaining);
    if (distance <= _offRouteThresholdMeters) return;

    final now = DateTime.now();
    final last = _lastRerouteAt;
    if (last != null && now.difference(last) < _rerouteCooldown) return;

    _rerouteInFlight = true;
    _lastRerouteAt = now;
    try {
      final rebuilt = await _rebuildCurrentSegmentFrom(user, segment);
      final current = _activeJourney;
      if (!_isJourneyActive || current == null) return;
      final idx = current.currentSegmentIndex;
      if (idx < 0 || idx >= current.segments.length) return;
      if (current.segments[idx].mode != segment.mode) return;

      final segments = List<RouteSegment>.of(current.segments);
      segments[idx] = rebuilt;
      current.segments = segments;
      current.updatePosition(user);
      await _polylineRenderer.updateCurrentSegment(current,
          debugEvent: 'reroute');
      _currentInstruction = _generateInstruction(current.currentSegment);
      notifyListeners();
    } finally {
      _rerouteInFlight = false;
    }
  }

  Future<RouteSegment> _rebuildCurrentSegmentFrom(
      LatLng user, RouteSegment segment) async {
    if (segment.mode == SegmentMode.car) {
      final route = await _drivingDirectionsService.route(user, segment.endPoint);
      return RouteSegment.car(
        label: segment.label,
        coordinates: route.points,
        startPoint: user,
        endPoint: segment.endPoint,
        distanceMeters: route.distanceMeters,
        estimatedDuration: Duration(seconds: route.durationSeconds.round()),
        approximate: route.approximate,
      );
    }
    final route = await _walkingDirectionsService.route(user, segment.endPoint);
    return RouteSegment.walk(
      label: segment.label,
      coordinates: route.points,
      startPoint: user,
      endPoint: segment.endPoint,
      distanceMeters: route.distanceMeters,
      estimatedDuration: Duration(seconds: route.durationSeconds.round()),
      approximate: route.approximate,
    );
  }

  static double _distanceToPolylineMeters(LatLng point, List<LatLng> coords) {
    var best = double.infinity;
    final scale = math.cos(point.latitude * math.pi / 180).abs().clamp(0.01, 1.0);
    final px = point.longitude * scale;
    final py = point.latitude;
    for (var i = 0; i < coords.length - 1; i++) {
      final a = coords[i];
      final b = coords[i + 1];
      final ax = a.longitude * scale;
      final ay = a.latitude;
      final bx = b.longitude * scale;
      final by = b.latitude;
      final dx = bx - ax;
      final dy = by - ay;
      final denom = dx * dx + dy * dy;
      final t = denom == 0
          ? 0.0
          : (((px - ax) * dx + (py - ay) * dy) / denom).clamp(0.0, 1.0);
      final projected = LatLng(ay + dy * t, (ax + dx * t) / scale);
      final dist = DistanceCalculator.distanceMeters(point, projected);
      if (dist < best) best = dist;
    }
    return best.isFinite ? best : 0;
  }

  void _checkSegmentTransition() {
    if (_activeJourney == null) return;
    final currentIndex = _activeJourney!.currentSegmentIndex;
    if (currentIndex != _lastSegmentIndex) {
      _lastSegmentIndex = currentIndex;
      _updateProximityTarget();
      // The polyline was already rebuilt for this GPS fix above; only the
      // spoken instruction needs to change on a segment boundary.
      // Voice guidance: read the new maneuver once we actually step onto it.
      // TtsService self-gates on the voice-guidance setting.
      TtsService().speak(_generateInstruction(_activeJourney!.currentSegment));
    }
  }

  /// Frames the next ~300 m of the live route instead of merely centring on
  /// the puck. The map manager pins bearing to north and widens the zoom when
  /// the traveller is on a matatu leg.
  Future<void> _updateNavigationCamera({bool force = false}) async {
    final journey = _activeJourney;
    if (journey == null || !_isJourneyActive) return;

    final user = journey.currentPosition ??
        (journey.segments.isEmpty ? null : journey.segments.first.startPoint);
    if (user == null) return;
    final segmentMode = journey.currentSegment?.mode;
    final riding = segmentMode == SegmentMode.matatu ||
        segmentMode == SegmentMode.car;

    final last = _lastCameraTarget;
    if (!force &&
        last != null &&
        _lastCameraRiding == riding &&
        DistanceCalculator.distanceMeters(last, user) < 12) {
      return;
    }

    if (!_mapManager.isReady) {
      _scheduleNavigationCameraRetry();
      return;
    }

    final ok = await _mapManager.followJourney(
      user,
      ahead: PolylineRendererService.pointsAhead(journey, meters: 300),
      riding: riding,
    );
    if (ok) {
      _cameraRetryTimer?.cancel();
      _cameraRetryTimer = null;
      _lastCameraTarget = user;
      _lastCameraRiding = riding;
    } else {
      _scheduleNavigationCameraRetry();
    }
  }

  void _scheduleNavigationCameraRetry() {
    if (_cameraRetryTimer != null || !_isJourneyActive) return;
    _cameraRetryTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!_isJourneyActive || _activeJourney == null) {
        _cameraRetryTimer?.cancel();
        _cameraRetryTimer = null;
        return;
      }
      if (!_mapManager.isReady) return;
      _cameraRetryTimer?.cancel();
      _cameraRetryTimer = null;
      unawaited(_updateNavigationCamera(force: true));
    });
  }

  void _updateProximityTarget() {
    if (_activeJourney == null) return;
    final segment = _activeJourney!.currentSegment;
    if (segment == null) return;

    final isFinal = _activeJourney!.currentSegmentIndex ==
            _activeJourney!.segments.length - 1 &&
        (segment.mode == SegmentMode.walk || segment.mode == SegmentMode.car);

    final target = ProximityTarget.fromStage(
      segment.label,
      segment.endPoint.latitude,
      segment.endPoint.longitude,
      isFinal: isFinal,
    );
    _proximityService.resetForNewTarget(target);
  }

  String _generateInstruction(RouteSegment? segment) {
    if (segment == null) return 'Journey complete!';
    return segment.label;
  }

  void _startInstructionTimer() {
    _instructionUpdateTimer?.cancel();
    _instructionUpdateTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_activeJourney != null && _activeJourney!.currentSegment != null) {
        _currentInstruction =
            _generateInstruction(_activeJourney!.currentSegment);
        notifyListeners();
      }
    });
  }

  void _completeJourney() {
    _isJourneyActive = false;
    _currentInstruction = 'Journey complete! Arrived at destination.';
    _positionSubscription?.cancel();
    _instructionUpdateTimer?.cancel();
    _polylineRenderer.clearJourney();
    _recordCompletionIfNeeded();
    notifyListeners();
  }

  /// Emits the completed-trip record exactly once, so profile stats and
  /// journey history are driven by real completions — not cancelled trips.
  void _recordCompletionIfNeeded() {
    if (_completionRecorded) return;
    final journey = _activeJourney;
    if (journey == null) return;
    _completionRecorded = true;
    onJourneyCompleted?.call(JourneyRecord.fromJourney(
      journey,
      originLabel: _originLabel ?? '',
      destinationLabel: _destinationLabel ?? '',
    ));
  }

  /// Cancel the current journey
  void cancelJourney() {
    debugPrint('[ACTIVE_NAV] leave cancelJourney');
    _isJourneyActive = false;
    _positionSubscription?.cancel();
    _instructionUpdateTimer?.cancel();
    _cameraRetryTimer?.cancel();
    _cameraRetryTimer = null;
    _mapManager.setActiveNavigationMode(false);
    _polylineRenderer.clearJourney();
    _activeJourney = null;
    _currentInstruction = '';
    _lastCameraTarget = null;
    _lastCameraRiding = null;
    notifyListeners();
  }

  /// Pause/resume journey
  void pauseJourney() {
    _positionSubscription?.pause();
  }

  void resumeJourney() {
    _positionSubscription?.resume();
  }

  @override
  void dispose() {
    debugPrint('[ACTIVE_NAV] leave dispose');
    _positionSubscription?.cancel();
    _instructionUpdateTimer?.cancel();
    _cameraRetryTimer?.cancel();
    _cameraRetryTimer = null;
    _mapManager.setActiveNavigationMode(false);
    _polylineRenderer.clearJourney();
    _proximityService.dispose();
    super.dispose();
  }
}
