import 'package:flutter/material.dart';

import '../../design/navi_colors.dart';
import '../../design/navi_typography.dart';
import '../../models/route_option.dart';
import '../../models/transport_models.dart';
import '../../models/travel_mode.dart';
import '../../services/stage_route_summary.dart';
import '../../widgets/route_badge.dart';
import 'route_preview_data.dart';
import 'route_preview_theme.dart';
import 'travel_mode_selector.dart';

/// Everything below the drag handle of the Route Preview sheet.
///
/// The sheet is dumb on purpose: it renders the values in [data] and the
/// supplied stage routes, and reports taps upwards. All map concerns (line,
/// markers, camera) stay in the screen / Home.
class RoutePreviewSheet extends StatelessWidget {
  final RoutePreviewMode mode;
  final RoutePreviewData? data;
  final List<RoutePreviewAlternative> alternatives;
  final String destinationLabel;
  final String? stageName;
  final List<StageRouteSummary> stageRoutes;
  final TravelMode selectedTravelMode;
  final Map<TravelMode, RouteOption> routeOptions;
  final ValueChanged<TravelMode>? onTravelModeChanged;
  final bool loading;
  final bool error;
  final ScrollController scrollController;
  final VoidCallback onStartJourney;

  /// False when Start Journey would be a no-op (no GPS origin yet, or no
  /// matatu path chosen). The button renders disabled and
  /// [startBlockedReason] explains why.
  final bool canStartJourney;
  final String? startBlockedReason;

  final VoidCallback onRetry;
  final ValueChanged<PathOption> onSelectAlternative;
  final VoidCallback? onSeeAllRoutes;

  const RoutePreviewSheet({
    super.key,
    required this.mode,
    required this.data,
    this.alternatives = const [],
    required this.destinationLabel,
    this.stageName,
    this.stageRoutes = const [],
    this.selectedTravelMode = TravelMode.matatu,
    this.routeOptions = const <TravelMode, RouteOption>{},
    this.onTravelModeChanged,
    required this.loading,
    required this.error,
    required this.scrollController,
    required this.onStartJourney,
    this.canStartJourney = true,
    this.startBlockedReason,
    required this.onRetry,
    required this.onSelectAlternative,
    this.onSeeAllRoutes,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final ready = !loading && !error && data != null;

    return Material(
      key: const Key('routePreviewSheet'),
      color: NaviColors.surface(isDark),
      elevation: 12,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Container(
            key: const Key('routePreviewDragHandle'),
            height: 20,
            alignment: Alignment.center,
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: NaviColors.dividerC(isDark),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                ready ? 16 : 24 + bottomInset,
              ),
              children: [
                if (loading)
                  _Skeleton(isDark: isDark)
                else if (error)
                  _ErrorState(isDark: isDark, onRetry: onRetry)
                else if (data != null)
                  _ready(context, isDark, data!),
              ],
            ),
          ),
          // Start Journey is pinned: it never scrolls away, and it always sits
          // above the system gesture inset.
          if (ready)
            _SheetFooter(
              isDark: isDark,
              bottomInset: bottomInset,
              onStartJourney: onStartJourney,
              enabled: canStartJourney,
              blockedReason: startBlockedReason,
            ),
        ],
      ),
    );
  }

  Widget _ready(BuildContext context, bool isDark, RoutePreviewData data) {
    final showModeSelector =
        mode == RoutePreviewMode.destination && onTravelModeChanged != null;
    final hasStageFrequency =
        stageRoutes.any((summary) => summary.headwayText.trim().isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetHeader(data: data, isDark: isDark),
        if (showModeSelector) ...[
          const SizedBox(height: 14),
          TravelModeSelector(
            selected: selectedTravelMode,
            options: routeOptions,
            onChanged: onTravelModeChanged!,
          ),
        ],
        const SizedBox(height: 16),
        _KeyMetricsRow(metrics: data.keyMetrics, isDark: isDark),
        if (data.approximateRoute) ...[
          const SizedBox(height: 10),
          _ApproximateRouteNote(isDark: isDark),
        ],
        if (data.steps.isNotEmpty) ...[
          const SizedBox(height: 22),
          _SectionHeading(title: 'Journey overview', isDark: isDark),
          const SizedBox(height: 10),
          _JourneyTimeline(
            key: const Key('journeyTimeline'),
            steps: data.steps,
            isDark: isDark,
          ),
        ],
        if (mode == RoutePreviewMode.destination &&
            alternatives.isNotEmpty) ...[
          const SizedBox(height: 24),
          _SectionHeading(
            title: 'Other Routes',
            isDark: isDark,
            trailing: onSeeAllRoutes == null
                ? null
                : InkWell(
                    onTap: onSeeAllRoutes,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Text(
                        'See all →',
                        style: TextStyle(
                          fontFamily: NaviType.uiFontFamily,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: RoutePreviewTheme.emerald,
                        ),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < alternatives.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _AlternativeCard(
              key: ValueKey('alternativeRoute_$i'),
              alternative: alternatives[i],
              isDark: isDark,
              onTap: onSelectAlternative,
            ),
          ],
        ],
        if (mode == RoutePreviewMode.stage) ...[
          const SizedBox(height: 24),
          _SectionHeading(
            title: 'Routes from this stage',
            isDark: isDark,
          ),
          const SizedBox(height: 10),
          if (stageRoutes.isEmpty)
            Text(
              'No routes recorded for this stage yet.',
              style: TextStyle(
                fontFamily: NaviType.uiFontFamily,
                fontSize: 13,
                color: NaviColors.textSecondary(isDark),
              ),
            )
          else ...[
            if (!hasStageFrequency) ...[
              Text(
                StageRouteSummaries.noFrequencyText,
                key: const Key('stageFrequencyMissing'),
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 12,
                  color: NaviColors.textSecondary(isDark),
                ),
              ),
              const SizedBox(height: 10),
            ],
            for (var i = 0; i < stageRoutes.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _StageRouteCard(summary: stageRoutes[i], isDark: isDark),
            ],
          ],
        ],
      ],
    );
  }
}

/// The yellow route badge (or a quiet walk / car chip), the real
/// boarding-to-destination title, and a short status line when one exists.
class _SheetHeader extends StatelessWidget {
  final RoutePreviewData data;
  final bool isDark;

  const _SheetHeader({required this.data, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final routeNumber = data.primaryRouteNumber;
    final showRouteBadge = data.hasRide && routeNumber != null;
    final extraRoutes = data.routeNumbers.length - 1;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showRouteBadge)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RouteBadge(
                key: const Key('previewRouteBadge'),
                routeNumber: routeNumber,
              ),
              if (extraRoutes > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '+$extraRoutes',
                  style: TextStyle(
                    fontFamily: NaviType.uiFontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: NaviColors.textSecondary(isDark),
                  ),
                ),
              ],
            ],
          )
        else
          _ModeBadge(
            key: const Key('previewModeBadge'),
            icon: data.hasCar ? Icons.directions_car : Icons.directions_walk,
            label: data.hasCar ? 'Car' : 'Walk',
            isDark: isDark,
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                data.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 18,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: NaviColors.textPrimary(isDark),
                ),
              ),
              if (data.statusLine != null) ...[
                const SizedBox(height: 2),
                Text(
                  data.statusLine!,
                  key: const Key('previewStatusLine'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: NaviType.uiFontFamily,
                    fontSize: 13,
                    height: 1.35,
                    color: NaviColors.textSecondary(isDark),
                  ),
                ),
              ],
              if (data.subtitle != null) ...[
                const SizedBox(height: 1),
                Text(
                  data.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: NaviType.uiFontFamily,
                    fontSize: 12,
                    color: NaviColors.textSecondary(isDark),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A quiet outline chip for a walk or car preview (the Matatu header uses the
/// PSV-yellow [RouteBadge] instead).
class _ModeBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;

  const _ModeBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: RoutePreviewTheme.emeraldTint(),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: RoutePreviewTheme.emerald),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: RoutePreviewTheme.emerald,
            ),
          ),
        ],
      ),
    );
  }
}

/// Four headline numbers: time, fare (Matatu only), transfers, walk.
class _KeyMetricsRow extends StatelessWidget {
  final List<RoutePreviewKeyMetric> metrics;
  final bool isDark;

  const _KeyMetricsRow({required this.metrics, required this.isDark});

  @override
  Widget build(BuildContext context) {
    if (metrics.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: NaviColors.dividerC(isDark)),
          bottom: BorderSide(color: NaviColors.dividerC(isDark)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (var i = 0; i < metrics.length; i++) ...[
            if (i > 0)
              Container(
                width: 1,
                height: 34,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                color: NaviColors.dividerC(isDark),
              ),
            Expanded(
              child: _KeyMetricColumn(metric: metrics[i], isDark: isDark),
            ),
          ],
        ],
      ),
    );
  }
}

class _KeyMetricColumn extends StatelessWidget {
  final RoutePreviewKeyMetric metric;
  final bool isDark;

  const _KeyMetricColumn({required this.metric, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            metric.value,
            key: Key('keyMetric_${metric.kind.name}'),
            maxLines: 1,
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 24,
              height: 1.1,
              fontWeight: FontWeight.w800,
              color: NaviColors.textPrimary(isDark),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          metric.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: NaviType.uiFontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: NaviColors.textSecondary(isDark),
          ),
        ),
      ],
    );
  }
}

/// A small inline note, deliberately quieter than a warning banner.
class _ApproximateRouteNote extends StatelessWidget {
  final bool isDark;

  const _ApproximateRouteNote({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const Key('approximateRouteNote'),
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 14,
          color: NaviColors.textSecondary(isDark),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Approximate route',
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 12,
              color: NaviColors.textSecondary(isDark),
            ),
          ),
        ),
      ],
    );
  }
}

/// The vertical journey overview: walk, board, N stops (expandable), get off,
/// walk.
class _JourneyTimeline extends StatefulWidget {
  final List<RoutePreviewStep> steps;
  final bool isDark;

  const _JourneyTimeline({
    super.key,
    required this.steps,
    required this.isDark,
  });

  @override
  State<_JourneyTimeline> createState() => _JourneyTimelineState();
}

class _JourneyTimelineState extends State<_JourneyTimeline> {
  final Set<int> _expanded = <int>{};

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < widget.steps.length; i++)
          _stepRow(i, widget.steps[i], isLast: i == widget.steps.length - 1),
      ],
    );
  }

  Widget _stepRow(int index, RoutePreviewStep step, {required bool isLast}) {
    final color = switch (step.kind) {
      RoutePreviewStepKind.walk => NaviColors.routeBlue,
      RoutePreviewStepKind.board => RoutePreviewTheme.emerald,
      RoutePreviewStepKind.stops => NaviColors.textSecondary(widget.isDark),
      RoutePreviewStepKind.alight => NaviColors.destinationPin,
      RoutePreviewStepKind.drive => RoutePreviewTheme.emerald,
    };
    final icon = switch (step.kind) {
      RoutePreviewStepKind.walk => Icons.directions_walk,
      RoutePreviewStepKind.board => Icons.directions_bus,
      RoutePreviewStepKind.stops => Icons.more_horiz,
      RoutePreviewStepKind.alight => Icons.flag,
      RoutePreviewStepKind.drive => Icons.directions_car,
    };
    final expanded = _expanded.contains(index);

    return IntrinsicHeight(
      key: ValueKey('journeyStep_$index'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.12),
                ),
                child: Icon(icon, size: 16, color: color),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    color: NaviColors.dividerC(widget.isDark),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          step.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: NaviType.uiFontFamily,
                            fontSize: 14,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                            color: NaviColors.textPrimary(widget.isDark),
                          ),
                        ),
                      ),
                      if (step.trailing != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          step.trailing!,
                          style: TextStyle(
                            fontFamily: NaviType.uiFontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: NaviColors.textSecondary(widget.isDark),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (step.detail != null && !step.canExpand) ...[
                    const SizedBox(height: 2),
                    Text(
                      step.detail!,
                      style: TextStyle(
                        fontFamily: NaviType.uiFontFamily,
                        fontSize: 12,
                        color: NaviColors.textSecondary(widget.isDark),
                      ),
                    ),
                  ],
                  if (step.canExpand) ...[
                    const SizedBox(height: 4),
                    InkWell(
                      key: ValueKey('journeyStopsToggle_$index'),
                      onTap: () {
                        setState(() {
                          if (expanded) {
                            _expanded.remove(index);
                          } else {
                            _expanded.add(index);
                          }
                        });
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              expanded ? 'Hide stops' : 'Show stops',
                              style: const TextStyle(
                                fontFamily: NaviType.uiFontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: RoutePreviewTheme.emerald,
                              ),
                            ),
                            Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: RoutePreviewTheme.emerald,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (expanded)
                      Container(
                        key: ValueKey('journeyStopsList_$index'),
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: NaviColors.canvas(widget.isDark),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final stop in step.stops)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  stop,
                                  style: TextStyle(
                                    fontFamily: NaviType.uiFontFamily,
                                    fontSize: 12,
                                    color: NaviColors.textSecondary(
                                      widget.isDark,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String title;
  final bool isDark;
  final Widget? trailing;

  const _SectionHeading({
    required this.title,
    required this.isDark,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: NaviColors.textPrimary(isDark),
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// A compact "Other Routes" row: route badge, total time, transfers and the
/// walking part of that alternative.
class _AlternativeCard extends StatelessWidget {
  final RoutePreviewAlternative alternative;
  final bool isDark;
  final ValueChanged<PathOption> onTap;

  const _AlternativeCard({
    super.key,
    required this.alternative,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final transfers = alternative.transfers == 1
        ? '1 transfer'
        : '${alternative.transfers} transfers';
    final walk = alternative.walkingDistanceLabel;
    final subtitle = walk == null ? transfers : '$transfers · $walk walk';

    return Material(
      color: NaviColors.surface(isDark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: NaviColors.dividerC(isDark)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => onTap(alternative.option),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              if (alternative.routeNumber.isNotEmpty)
                RouteBadge(
                  key: ValueKey(
                    'alternativeBadge_${alternative.routeNumber}',
                  ),
                  routeNumber: alternative.routeNumber,
                )
              else
                _ModeBadge(
                  icon: Icons.directions_walk,
                  label: 'Walk',
                  isDark: isDark,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      alternative.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: NaviType.uiFontFamily,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: NaviColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          alternative.timeLabel,
                          style: TextStyle(
                            fontFamily: NaviType.uiFontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: NaviColors.textPrimary(isDark),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: NaviType.uiFontFamily,
                              fontSize: 12,
                              color: NaviColors.textSecondary(isDark),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (alternative.fareLabel != null) ...[
                const SizedBox(width: 8),
                Text(
                  alternative.fareLabel!,
                  style: TextStyle(
                    fontFamily: NaviType.uiFontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: NaviColors.textSecondary(isDark),
                  ),
                ),
              ],
              Icon(
                Icons.chevron_right,
                size: 20,
                color: NaviColors.textSecondary(isDark),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StageRouteCard extends StatelessWidget {
  final StageRouteSummary summary;
  final bool isDark;

  const _StageRouteCard({required this.summary, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final headsign = summary.headsign.trim();
    final showHeadsign =
        headsign.isNotEmpty && !headsign.toLowerCase().contains('not recorded');
    final headway = summary.headwayText.trim();
    final showHeadway = headway.isNotEmpty;
    return Container(
      key: ValueKey('stageRouteCard_${summary.routeNumber}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: NaviColors.surface(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: NaviColors.dividerC(isDark)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          RouteBadge(routeNumber: summary.routeNumber),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showHeadsign)
                  Text(
                    '→ $headsign',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: NaviType.uiFontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: NaviColors.textPrimary(isDark),
                    ),
                  ),
                if (showHeadsign) const SizedBox(height: 2),
                if (showHeadway)
                  Text(
                    headway,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: NaviType.uiFontFamily,
                      fontSize: 12,
                      color: NaviColors.textSecondary(isDark),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The pinned bottom action: a full-width 52 dp emerald Start Journey button
/// plus an optional reason when it is disabled.
class _SheetFooter extends StatelessWidget {
  final bool isDark;
  final double bottomInset;
  final VoidCallback onStartJourney;
  final bool enabled;
  final String? blockedReason;

  const _SheetFooter({
    required this.isDark,
    required this.bottomInset,
    required this.onStartJourney,
    required this.enabled,
    required this.blockedReason,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('routePreviewFooter'),
      decoration: BoxDecoration(
        color: NaviColors.surface(isDark),
        border: Border(top: BorderSide(color: NaviColors.dividerC(isDark))),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 12 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StartButton(onPressed: onStartJourney, enabled: enabled),
          if (!enabled && blockedReason != null) ...[
            const SizedBox(height: 8),
            Text(
              blockedReason!,
              key: const Key('startBlockedReason'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: NaviType.uiFontFamily,
                fontSize: 12,
                color: NaviColors.textSecondary(isDark),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StartButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool enabled;

  const _StartButton({required this.onPressed, this.enabled = true});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      width: double.infinity,
      child: FilledButton.icon(
        key: const Key('startJourneyButton'),
        onPressed: enabled ? onPressed : null,
        icon: const Icon(Icons.play_arrow, color: Colors.white, size: 22),
        label: const Text(
          'Start Journey',
          style: TextStyle(
            fontFamily: NaviType.uiFontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: RoutePreviewTheme.emerald,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final bool isDark;
  final VoidCallback onRetry;

  const _ErrorState({required this.isDark, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.route_outlined,
              size: 32, color: NaviColors.textSecondary(isDark)),
          const SizedBox(height: 12),
          Text(
            "We couldn't build this route.",
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: NaviColors.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Check your connection and try again.',
            style: TextStyle(
              fontFamily: NaviType.uiFontFamily,
              fontSize: 14,
              color: NaviColors.textSecondary(isDark),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: RoutePreviewTheme.emerald,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'Retry',
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Skeleton extends StatefulWidget {
  final bool isDark;

  const _Skeleton({required this.isDark});

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Reduced motion: a static skeleton, never a sweep.
    if (!MediaQuery.of(context).disableAnimations) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        if (MediaQuery.of(context).disableAnimations) return child!;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            final t = _controller.value;
            return LinearGradient(
              begin: Alignment(t * 2 - 1.5, 0),
              end: Alignment(t * 2 - 0.5, 0),
              colors: widget.isDark
                  ? const [
                      Color(0xFF2A2D31),
                      Color(0xFF3A3E43),
                      Color(0xFF2A2D31),
                    ]
                  : const [
                      Color(0xFFEDEAE3),
                      Color(0xFFF7F5F0),
                      Color(0xFFEDEAE3),
                    ],
              stops: const [0.0, 0.5, 1.0],
            ).createShader(bounds);
          },
          child: child,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              _SkeletonBlock(width: 96, height: 32, radius: 16),
              Spacer(),
              _SkeletonBlock(width: 84, height: 32, radius: 16),
            ],
          ),
          const SizedBox(height: 16),
          const _SkeletonBlock(width: 230, height: 22),
          const SizedBox(height: 8),
          const _SkeletonBlock(width: 120, height: 12),
          const SizedBox(height: 20),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SkeletonBlock(width: 64, height: 18),
                      SizedBox(height: 6),
                      _SkeletonBlock(width: 46, height: 10),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 22),
          const _SkeletonBlock(width: double.infinity, height: 48),
          const SizedBox(height: 18),
          const _SkeletonBlock(width: double.infinity, height: 52),
        ],
      ),
    );
  }
}

class _SkeletonBlock extends StatelessWidget {
  final double width;
  final double height;
  final double radius;

  const _SkeletonBlock({
    required this.width,
    required this.height,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2A2D31) : const Color(0xFFEDEAE3),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
