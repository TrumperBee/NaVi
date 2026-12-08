import 'dart:async';

import 'package:flutter/material.dart';

import '../design/navi_marker_theme.dart';
import '../models/active_journey.dart';
import '../models/route_option.dart';
import '../models/route_segment.dart';
import '../models/transport_models.dart';
import '../models/travel_mode.dart';
import '../services/stage_route_summary.dart';
import '../services/walk_estimate_service.dart';
import '../widgets/pre_trip_card.dart' show PreTripExtras;
import '../widgets/route_preview/route_preview_chrome.dart';
import '../widgets/route_preview/route_preview_data.dart';
import '../widgets/route_preview/route_preview_sheet.dart';

/// The pre-trip Route Preview: the whole confirmed route on the map behind a
/// docked sheet that explains the journey and starts it.
///
/// The screen owns only presentation and the sheet controller. The map (and
/// its Mapbox annotations) stay with Home, which passes it in as [map]; this
/// keeps a single map instance alive across the preview → live-navigation
/// handoff. When [map] is null the screen renders chrome only (used when Home
/// stacks the preview above its existing full-screen map).
class RoutePreviewScreen extends StatefulWidget {
  final Widget? map;
  final RoutePreviewMode mode;
  final ActiveJourney? journey;
  final PathOption? selectedPath;
  final List<PathOption> pathOptions;
  final List<StageModel> stages;
  final PreTripExtras? extras;
  final StageModel? stage;
  final List<StageRouteSummary> stageRoutes;
  final String destinationLabel;
  final TravelMode selectedTravelMode;
  final Map<TravelMode, RouteOption> routeOptions;
  final ValueChanged<TravelMode>? onTravelModeChanged;
  final bool loading;
  final bool error;
  final VoidCallback onBack;
  final VoidCallback onStartJourney;

  /// False when the Start Journey action would be a no-op; the sheet then
  /// disables the button and shows [startBlockedReason].
  final bool canStartJourney;
  final String? startBlockedReason;

  final ValueChanged<PathOption> onSelectOption;
  final VoidCallback onRetry;
  final VoidCallback? onFitRoute;
  final ValueChanged<double>? onSheetExtentChanged;

  const RoutePreviewScreen({
    super.key,
    this.map,
    required this.mode,
    required this.journey,
    required this.selectedPath,
    this.pathOptions = const [],
    this.stages = const [],
    this.extras,
    this.stage,
    this.stageRoutes = const [],
    required this.destinationLabel,
    this.selectedTravelMode = TravelMode.matatu,
    this.routeOptions = const <TravelMode, RouteOption>{},
    this.onTravelModeChanged,
    this.loading = false,
    this.error = false,
    required this.onBack,
    required this.onStartJourney,
    this.canStartJourney = true,
    this.startBlockedReason,
    required this.onSelectOption,
    required this.onRetry,
    this.onFitRoute,
    this.onSheetExtentChanged,
  });

  /// The sheet's maximum height as a fraction of the screen.
  static const double maxExtent = 0.9;

  /// Absolute floor for the draggable height, in case a tiny viewport makes the
  /// compact target smaller than this fraction.
  static const double minExtent = 0.28;

  /// The compact resting height keeps the header, the four metrics and the
  /// pinned Start Journey button visible on 360×640 without scrolling.
  static const double compactExtentTargetPx = 340;

  /// The height the sheet opens at so the "Start Journey" button is fully
  /// visible on both 360×640 and 412×915 phones. Destination previews reserve
  /// another ~40dp for the Matatu/Walk/Car selector.
  static const double initialExtentTargetPx = 380;
  static const double modeSelectorExtentTargetPx = 400;

  /// The smallest draggable fraction that still shows the metrics row and the
  /// pinned footer. Expressed in dp so tall phones keep a useful map area.
  static double compactExtentFor(Size size) {
    if (size.height <= 0) return minExtent;
    return (compactExtentTargetPx / size.height)
        .clamp(minExtent, maxExtent)
        .toDouble();
  }

  static double initialExtentFor(
    Size size, {
    bool showTravelModeSelector = false,
  }) {
    if (size.height <= 0) return minExtent;
    final targetPx = showTravelModeSelector
        ? modeSelectorExtentTargetPx
        : initialExtentTargetPx;
    final compact = compactExtentFor(size);
    return (targetPx / size.height).clamp(compact, maxExtent).toDouble();
  }

  @override
  State<RoutePreviewScreen> createState() => _RoutePreviewScreenState();
}

class _RoutePreviewScreenState extends State<RoutePreviewScreen> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  double? _extent;

  /// Walking estimates keyed by segment index, from the shared
  /// [WalkEstimateService]. The preview value arrives first, the road value
  /// replaces it, so the same walk shows the same numbers here as on the stage
  /// sheet and in Active Navigation.
  final Map<int, WalkEstimate> _walkEstimates = {};
  final List<StreamSubscription<WalkEstimate>> _walkSubscriptions = [];

  @override
  void initState() {
    super.initState();
    _subscribeWalkEstimates();
  }

  @override
  void didUpdateWidget(covariant RoutePreviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.journey, widget.journey)) {
      _cancelWalkSubscriptions();
      _walkEstimates.clear();
      _subscribeWalkEstimates();
    }
  }

  @override
  void dispose() {
    _cancelWalkSubscriptions();
    _sheetController.dispose();
    super.dispose();
  }

  void _subscribeWalkEstimates() {
    final journey = widget.journey;
    if (journey == null) return;
    for (var i = 0; i < journey.segments.length; i++) {
      final segment = journey.segments[i];
      if (segment.mode != SegmentMode.walk) continue;
      final sub = WalkEstimateService.shared
          .estimate(segment.startPoint, segment.endPoint)
          .listen((estimate) {
        if (!mounted) return;
        // The journey already carries resolved road values for this leg (it
        // was built with the same walking-directions cache). Keep them until
        // the service's road answer arrives instead of briefly downgrading
        // the banner/panel to the straight-line preview.
        if (!estimate.isRoadResult) return;
        setState(() => _walkEstimates[i] = estimate);
      });
      _walkSubscriptions.add(sub);
    }
  }

  void _cancelWalkSubscriptions() {
    for (final sub in _walkSubscriptions) {
      sub.cancel();
    }
    _walkSubscriptions.clear();
  }

  double _currentExtent(Size size, {required bool showModeSelector}) =>
      _extent ??
      RoutePreviewScreen.initialExtentFor(
        size,
        showTravelModeSelector: showModeSelector,
      );

  void _onExtentChanged(double extent) {
    final showModeSelector = widget.mode == RoutePreviewMode.destination &&
        widget.onTravelModeChanged != null;
    if ((_currentExtent(
                  MediaQuery.sizeOf(context),
                  showModeSelector: showModeSelector,
                ) -
                extent)
            .abs() <
        0.005) {
      return;
    }
    setState(() => _extent = extent);
    widget.onSheetExtentChanged?.call(extent);
  }

  void _expandSheet() {
    if (!_sheetController.isAttached) return;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    _sheetController.animateTo(
      RoutePreviewScreen.maxExtent,
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Preview pins are baked into Mapbox style images by the map manager (the
    // map itself lives in Home). Publish the sheet's brightness so those
    // images use the matching white / dark-grey label chip.
    NaviMarkerTheme.isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final stageMode = widget.mode == RoutePreviewMode.stage;
    final showModeSelector = !stageMode && widget.onTravelModeChanged != null;
    final initialExtent = RoutePreviewScreen.initialExtentFor(
      size,
      showTravelModeSelector: showModeSelector,
    );
    final compactExtent = RoutePreviewScreen.compactExtentFor(size);
    final extent = _currentExtent(size, showModeSelector: showModeSelector);
    final label = stageMode
        ? (widget.stage?.name ?? widget.destinationLabel)
        : widget.destinationLabel;

    final data = widget.journey == null
        ? null
        : RoutePreviewData.fromJourney(
            journey: widget.journey!,
            stages: widget.stages,
            destinationLabel: label,
            selectedPath: widget.selectedPath,
            extras: widget.extras,
            stageMode: stageMode,
            walkEstimates:
                _walkEstimates.isEmpty ? null : Map.of(_walkEstimates),
          );

    final alternatives = <RoutePreviewAlternative>[
      if (widget.mode == RoutePreviewMode.destination &&
          widget.selectedTravelMode == TravelMode.matatu &&
          widget.pathOptions.length > 1)
        for (final option in widget.pathOptions)
          if (!identical(option, widget.selectedPath))
            RoutePreviewAlternative.from(
              option,
              destinationLabel: widget.destinationLabel,
            ),
    ];

    final showSkeleton =
        widget.loading || (widget.journey == null && !widget.error);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.map != null) Positioned.fill(child: widget.map!),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: RoutePreviewTopBar(onBack: widget.onBack),
        ),
        if (widget.onFitRoute != null &&
            widget.journey != null &&
            !widget.error)
          Positioned(
            right: 16,
            bottom: size.height * extent + 24,
            child: RoutePreviewFitButton(onPressed: widget.onFitRoute!),
          ),
        NotificationListener<DraggableScrollableNotification>(
          onNotification: (notification) {
            _onExtentChanged(notification.extent);
            return false;
          },
          child: DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: initialExtent,
            minChildSize: compactExtent,
            maxChildSize: RoutePreviewScreen.maxExtent,
            snap: false,
            builder: (context, scrollController) => RoutePreviewSheet(
              mode: widget.mode,
              data: data,
              alternatives: alternatives,
              destinationLabel: label,
              stageName: widget.stage?.name,
              stageRoutes: widget.stageRoutes,
              selectedTravelMode: widget.selectedTravelMode,
              routeOptions: widget.routeOptions,
              onTravelModeChanged: widget.mode == RoutePreviewMode.destination
                  ? widget.onTravelModeChanged
                  : null,
              loading: showSkeleton,
              error: widget.error,
              scrollController: scrollController,
              onStartJourney: widget.onStartJourney,
              canStartJourney: widget.canStartJourney,
              startBlockedReason: widget.startBlockedReason,
              onRetry: widget.onRetry,
              onSelectAlternative: widget.onSelectOption,
              onSeeAllRoutes: widget.mode == RoutePreviewMode.destination &&
                      alternatives.isNotEmpty
                  ? _expandSheet
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}
