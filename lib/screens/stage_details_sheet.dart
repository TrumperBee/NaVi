import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:latlong2/latlong.dart';

import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/services/prediction_service.dart';
import 'package:navi_app/services/database_service.dart';
import 'package:navi_app/services/walk_estimate_service.dart';
import 'package:navi_app/providers/app_state_provider.dart';
import 'package:navi_app/services/settings_service.dart';
import 'package:navi_app/data/seed_data.dart';
import 'package:navi_app/services/stage_route_summary.dart';
import 'package:navi_app/utils/distance_formatter.dart';
import 'package:navi_app/design/navi_colors.dart';
import 'package:navi_app/design/navi_typography.dart';
import 'package:navi_app/widgets/route_badge.dart';

/// The stage details sheet reached from the Home map.
///
/// White surface, rounded top, one header row, a compact walk estimate, the
/// routes that serve the stage, and the two actions pinned at the bottom. All
/// data comes from the stage itself, the GTFS bundle, the legacy route list or
/// the live walk estimate; nothing is invented.
class StageDetailsSheet extends StatefulWidget {
  final StageModel stage;
  final VoidCallback? onNavigate; // Callback for navigation

  /// The user's CURRENT live GPS position, passed down from the home screen's
  /// location stream. Both this sheet and the home screen compute distance
  /// from this same value so their numbers always agree.
  final LatLng? userLocation;

  const StageDetailsSheet({
    super.key,
    required this.stage,
    this.onNavigate,
    this.userLocation,
  });

  @override
  State<StageDetailsSheet> createState() => _StageDetailsSheetState();
}

class _StageDetailsSheetState extends State<StageDetailsSheet> {
  final DatabaseService _databaseService = DatabaseService();
  final PredictionService _predictionService = PredictionService();

  List<RouteModel> _routes = [];
  RouteModel? _selectedRoute;
  bool _isLoadingRoutes = true;
  Map<String, dynamic>? _predictionResult;

  // GTFS-derived rows (route badge + destination) and the stage-level
  // frequency sentence, loaded from the imported routes.json bundle.
  List<StageRouteSummary> _routeSummaries = [];
  bool _isLoadingSummaries = true;
  String _frequencyText = StageRouteSummaries.noFrequencyText;

  /// Route rows are capped until the user explicitly asks for the full list.
  static const int _initialRouteRowCount = 5;
  bool _showAllRoutes = false;

  /// The route number of the row the user last tapped. Kept separately from
  /// [_selectedRoute] because GTFS summaries and the Firestore/seed route list
  /// do not always contain the same numbers — without this, tapping a GTFS-only
  /// route could not be highlighted.
  String? _selectedSummaryNumber;

  /// Walking estimate from the user's location to this stage.
  WalkEstimate? _walkEstimate;
  StreamSubscription<WalkEstimate>? _walkEstimateSubscription;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
    _loadSummaries();
    _loadWalkEstimate();
  }

  @override
  void dispose() {
    _walkEstimateSubscription?.cancel();
    super.dispose();
  }

  void _loadWalkEstimate() {
    final user = widget.userLocation;
    if (user == null) return;
    final stageLoc = LatLng(widget.stage.lat, widget.stage.lng);
    _walkEstimateSubscription =
        WalkEstimateService.shared.estimate(user, stageLoc).listen((estimate) {
      if (!mounted) return;
      setState(() => _walkEstimate = estimate);
    });
  }

  Future<void> _loadSummaries() async {
    final summaries = await StageRouteSummaries.loadForStage(widget.stage);
    final frequency =
        await StageRouteSummaries.loadStageFrequency(widget.stage);
    if (!mounted) return;
    setState(() {
      _routeSummaries = summaries;
      _frequencyText = frequency;
      _isLoadingSummaries = false;
    });
    _autoSelectRoute();
  }

  Future<void> _loadRoutes() async {
    setState(() {
      _isLoadingRoutes = true;
    });

    late List<RouteModel> routes;
    try {
      routes = await _databaseService.getRoutesByStage(widget.stage.id);
    } catch (e) {
      debugPrint('Failed to load routes from Firestore: $e, using SeedData');
      routes = SeedData.getRoutesForStage(widget.stage.id);
    }

    if (!mounted) return;
    setState(() {
      _routes = routes;
      _isLoadingRoutes = false;
    });

    // Route details and the GTFS rows load independently. If a row was already
    // picked while the route records were still loading, bind it now; otherwise
    // auto-select whatever the sheet can describe.
    final picked = _selectedSummaryNumber;
    if (picked != null) {
      _selectRouteByNumber(picked);
    } else {
      _autoSelectRoute();
    }
  }

  /// True when the current selection was chosen automatically from the legacy
  /// route list because the GTFS rows had not loaded yet.
  bool _autoSelectedLegacy = false;

  /// Picks the first route the sheet can actually show as a row.
  ///
  /// Prefers a GTFS row (the rows are the sheet's primary list), and only
  /// falls back to the legacy route list when the bundle has nothing for this
  /// stage. Called after either source finishes loading, so the order the two
  /// async loads complete in does not matter.
  void _autoSelectRoute() {
    if (_selectedSummaryNumber != null) {
      if (_autoSelectedLegacy && _routeSummaries.isNotEmpty) {
        _autoSelectedLegacy = false;
        _selectRouteByNumber(_routeSummaries.first.routeNumber);
      }
      return;
    }
    if (_routeSummaries.isNotEmpty) {
      _selectRouteByNumber(_routeSummaries.first.routeNumber);
    } else if (_routes.isNotEmpty) {
      _autoSelectedLegacy = true;
      _selectLegacyRoute(_routes.first);
    }
  }

  Future<void> _loadPrediction(RouteModel route) async {
    try {
      final prediction = await _predictionService.getPredictedWait(
        stageId: widget.stage.id,
        routeId: route.id,
      );

      if (!mounted) return;
      setState(() {
        _predictionResult = prediction;
      });
    } catch (_) {
      // Prediction is optional: the sheet shows the GTFS frequency instead.
    }
  }

  void _navigateToSubmit() {
    // Capture the navigator before popping so the push uses the same (root)
    // instance after the sheet route is removed.
    final navigator = Navigator.of(context);
    navigator.pop(); // Close bottom sheet
    navigator.pushNamed(
      '/submit',
      arguments: widget.stage,
    );
  }

  void _selectRoute(RouteModel route) {
    setState(() {
      _selectedRoute = route;
    });
    _loadPrediction(route);

    // Update selected route in provider
    Provider.of<AppStateProvider>(context, listen: false).selectRoute(route);
  }

  /// Legacy rows carry the route object, so highlight the tapped row before
  /// handing selection to the existing provider path.
  void _selectLegacyRoute(RouteModel route) {
    setState(() => _selectedSummaryNumber = route.number);
    _selectRoute(route);
  }

  void _handleNavigate() {
    Navigator.pop(context); // Close bottom sheet
    if (widget.onNavigate != null) {
      widget.onNavigate!();
    } else {
      debugPrint('Navigate pressed but no onNavigate callback provided');
    }
  }

  Future<void> _toggleSaved() async {
    await context.read<SettingsService>().toggleSavedStage(widget.stage);
  }

  // ==================== HEADER ====================

  Widget _buildDragHandle(bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      child: Center(
        child: Container(
          key: const Key('stageDetailsDragHandle'),
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: NaviColors.textSecondary(isDark).withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark, bool saved) {
    final road = widget.stage.displayCorridor.trim().isNotEmpty
        ? widget.stage.displayCorridor.trim()
        : (widget.stage.area?.trim() ?? '');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: NaviColors.transitGreen,
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(
            Icons.directions_bus,
            color: Colors.white,
            size: 24,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.stage.name,
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: NaviColors.textPrimary(isDark),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (road.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  road,
                  style: TextStyle(
                    fontFamily: NaviType.uiFontFamily,
                    fontSize: 13,
                    height: 1.25,
                    color: NaviColors.textSecondary(isDark),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: const Key('saveStageButton'),
          tooltip: saved ? 'Remove from Saved' : 'Save stage',
          onPressed: _toggleSaved,
          icon: Icon(
            saved ? Icons.bookmark : Icons.bookmark_border,
            color: saved
                ? NaviColors.transitGreen
                : NaviColors.textSecondary(isDark),
          ),
        ),
      ],
    );
  }

  Widget _buildWalkInfo(bool isDark) {
    final walk = _walkEstimate;
    if (walk == null) return const SizedBox.shrink();
    final minutes = max(1, (walk.duration.inSeconds / 60).round());
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _QuietChip(
          key: const Key('walkDistanceChip'),
          icon: Icons.directions_walk,
          text:
              '${walk.prefix}${DistanceFormatter.format(walk.distanceMeters)}',
          isDark: isDark,
        ),
        _QuietChip(
          key: const Key('walkTimeChip'),
          icon: Icons.schedule,
          text: '${walk.prefix}$minutes min',
          isDark: isDark,
        ),
      ],
    );
  }

  // ==================== AVAILABLE ROUTES ====================

  Widget _buildRouteList() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_routeSummaries.isEmpty && _routes.isEmpty) {
      if (_isLoadingSummaries || _isLoadingRoutes) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'No routes available for this stage',
          style: NaviType.body.copyWith(
            color: NaviColors.textSecondary(isDark),
          ),
        ),
      );
    }

    if (_routeSummaries.isNotEmpty) {
      final visible = _showAllRoutes
          ? _routeSummaries
          : _routeSummaries.take(_initialRouteRowCount).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('Available routes', isDark),
          const SizedBox(height: 10),
          for (final summary in visible) _buildRouteRow(summary, isDark),
          if (_routeSummaries.length > _initialRouteRowCount)
            _buildShowAllButton(_routeSummaries.length),
        ],
      );
    }

    // GTFS has no rows for this stage: keep the legacy Firestore/seed routes
    // in the same row shape so the sheet still explains what stops here.
    final visibleLegacy =
        _showAllRoutes ? _routes : _routes.take(_initialRouteRowCount).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Available routes', isDark),
        const SizedBox(height: 10),
        for (final route in visibleLegacy) _buildLegacyRouteRow(route, isDark),
        if (_routes.length > _initialRouteRowCount)
          _buildShowAllButton(_routes.length),
      ],
    );
  }

  Widget _buildShowAllButton(int total) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: TextButton(
        key: const Key('showAllRoutesButton'),
        onPressed: () => setState(() => _showAllRoutes = !_showAllRoutes),
        style: TextButton.styleFrom(
          foregroundColor: NaviColors.transitGreen,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          _showAllRoutes ? 'Show fewer routes' : 'Show all $total routes',
          style: const TextStyle(
            fontFamily: NaviType.uiFontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontFamily: NaviType.uiFontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: NaviColors.textPrimary(isDark),
      ),
    );
  }

  Widget _buildRouteRow(StageRouteSummary summary, bool isDark) {
    final isSelected = _selectedSummaryNumber == summary.routeNumber ||
        _selectedRoute?.number == summary.routeNumber;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isSelected
            ? NaviColors.transitGreen.withValues(alpha: isDark ? 0.18 : 0.08)
            : NaviColors.surface(isDark),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('routeRow_${summary.routeNumber}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _selectRouteByNumber(summary.routeNumber),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? NaviColors.transitGreen
                    : NaviColors.dividerC(isDark),
              ),
            ),
            child: Row(
              children: [
                RouteBadge(routeNumber: summary.routeNumber),
                const SizedBox(width: 10),
                Icon(
                  Icons.arrow_forward,
                  size: 16,
                  color: NaviColors.textSecondary(isDark),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    summary.headsign,
                    style: TextStyle(
                      fontFamily: NaviType.uiFontFamily,
                      fontSize: 14,
                      color: NaviColors.textPrimary(isDark),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                if (isSelected)
                  const Icon(
                    Icons.check_circle,
                    size: 20,
                    color: NaviColors.transitGreen,
                  )
                else
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: NaviColors.textSecondary(isDark),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLegacyRouteRow(RouteModel route, bool isDark) {
    final isSelected = _selectedRoute?.id == route.id ||
        _selectedSummaryNumber == route.number;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isSelected
            ? NaviColors.transitGreen.withValues(alpha: isDark ? 0.18 : 0.08)
            : NaviColors.surface(isDark),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('routeRow_${route.number}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _selectLegacyRoute(route),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? NaviColors.transitGreen
                    : NaviColors.dividerC(isDark),
              ),
            ),
            child: Row(
              children: [
                RouteBadge(routeNumber: route.number),
                const SizedBox(width: 10),
                Icon(
                  Icons.arrow_forward,
                  size: 16,
                  color: NaviColors.textSecondary(isDark),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    route.name,
                    style: TextStyle(
                      fontFamily: NaviType.uiFontFamily,
                      fontSize: 14,
                      color: NaviColors.textPrimary(isDark),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                if (isSelected)
                  const Icon(
                    Icons.check_circle,
                    size: 20,
                    color: NaviColors.transitGreen,
                  )
                else
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: NaviColors.textSecondary(isDark),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _selectRouteByNumber(String number) {
    for (final route in _routes) {
      if (route.number == number) {
        setState(() => _selectedSummaryNumber = number);
        _selectRoute(route);
        return;
      }
    }

    // The GTFS bundle knows this route but the legacy Firestore/seed list does
    // not. Still acknowledge the tap: highlight the row and clear the detail
    // block so the sheet never looks unresponsive.
    setState(() {
      _selectedSummaryNumber = number;
      _selectedRoute = null;
      _predictionResult = null;
    });
  }

  // ==================== FREQUENCY + SELECTED ROUTE ====================

  /// The frequency line, or nothing at all. Only real GTFS headway data (or a
  /// real rider-report range) is shown; the old "Frequency not recorded"
  /// placeholder is no longer rendered.
  Widget _buildFrequencyLine(bool isDark) {
    final text = _frequencyLineText();
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(
            Icons.schedule,
            size: 16,
            color: NaviColors.textSecondary(isDark),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              key: const Key('frequencyLine'),
              style: TextStyle(
                fontFamily: NaviType.uiFontFamily,
                fontSize: 12,
                color: NaviColors.textSecondary(isDark),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String? _frequencyLineText() {
    if (_frequencyText.isNotEmpty &&
        _frequencyText != StageRouteSummaries.noFrequencyText) {
      return _frequencyText;
    }

    final prediction = _predictionResult;
    final hasRealReports =
        prediction != null && ((prediction['reportCount'] as int?) ?? 0) > 0;
    final rawData = prediction?['data'];
    final lower =
        rawData is Map ? (rawData['lower'] as num?)?.toDouble() : null;
    final upper =
        rawData is Map ? (rawData['upper'] as num?)?.toDouble() : null;
    if (!hasRealReports || lower == null || upper == null) return null;

    final low = lower.round();
    final high = upper.round();
    return low == high
        ? 'Usually every $low min (estimate)'
        : 'Usually every $low-$high min (estimate)';
  }

  /// Compact block for the selected legacy route: name, operator and its
  /// major stops. Hidden until a route is selected and whenever the selected
  /// GTFS row has no matching route record.
  Widget _buildSelectedRouteDetails(bool isDark) {
    final route = _selectedRoute;
    if (route == null) return const SizedBox.shrink();

    return Container(
      key: const Key('selectedRouteDetails'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: NaviColors.canvas(isDark),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: NaviColors.dividerC(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            route.name,
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: NaviColors.textPrimary(isDark),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (route.sacco.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Operator · ${route.sacco}',
              style: TextStyle(
                fontFamily: NaviType.uiFontFamily,
                fontSize: 12,
                color: NaviColors.textSecondary(isDark),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (route.majorStops.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Major stops',
              style: TextStyle(
                fontFamily: NaviType.uiFontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: NaviColors.textSecondary(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final stop in route.majorStops)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: NaviColors.surface(isDark),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: NaviColors.dividerC(isDark)),
                    ),
                    child: Text(
                      stop,
                      style: TextStyle(
                        fontFamily: NaviType.uiFontFamily,
                        fontSize: 11,
                        color: NaviColors.textPrimary(isDark),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ==================== ACTIONS ====================

  Widget _buildActionButtons(bool isDark) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: NaviColors.surface(isDark),
        border: Border(top: BorderSide(color: NaviColors.dividerC(isDark))),
      ),
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              key: const Key('stageNavigateButton'),
              onPressed: _handleNavigate,
              icon: const Icon(Icons.directions, size: 20),
              label: const Text(
                'Navigate',
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: NaviColors.transitGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              key: const Key('stageReportWaitButton'),
              onPressed: _navigateToSubmit,
              icon: const Icon(Icons.timer, size: 20),
              label: const Text(
                'Report Wait',
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: NaviColors.textPrimary(isDark),
                side: BorderSide(color: NaviColors.dividerC(isDark)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final saved =
        context.watch<SettingsService>().isStageSaved(widget.stage.id);

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          key: const Key('stageDetailsSheet'),
          decoration: BoxDecoration(
            color: NaviColors.surface(isDark),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              _buildDragHandle(isDark),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  children: [
                    _buildHeader(isDark, saved),
                    const SizedBox(height: 12),
                    _buildWalkInfo(isDark),
                    const SizedBox(height: 18),
                    _buildRouteList(),
                    _buildFrequencyLine(isDark),
                    _buildSelectedRouteDetails(isDark),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
              _buildActionButtons(isDark),
            ],
          ),
        );
      },
    );
  }
}

/// A quiet, rounded info chip for the walk estimate.
class _QuietChip extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool isDark;

  const _QuietChip({
    super.key,
    required this.icon,
    required this.text,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: NaviColors.canvas(isDark),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: NaviColors.textSecondary(isDark)),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: NaviColors.textSecondary(isDark),
            ),
          ),
        ],
      ),
    );
  }
}
