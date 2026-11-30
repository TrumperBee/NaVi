import 'package:flutter/material.dart';

import '../../design/navi_colors.dart';
import '../../design/navi_typography.dart';
import '../../models/route_option.dart';
import '../../models/travel_mode.dart';
import '../../utils/distance_formatter.dart';
import 'route_preview_data.dart';
import 'route_preview_theme.dart';

/// The three post-destination-pick travel modes.
///
/// Each chip reads its own [RouteOption], so the time and distance shown here
/// are the exact values used by the preview sheet and the drawn journey. The
/// selector never decides a fare: only the Matatu option can carry one.
class TravelModeSelector extends StatelessWidget {
  final TravelMode selected;
  final Map<TravelMode, RouteOption> options;
  final ValueChanged<TravelMode> onChanged;

  const TravelModeSelector({
    super.key,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  static const double height = 64;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: 'Travel mode',
      child: Container(
        key: const Key('travelModeSelector'),
        height: height,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: NaviColors.surface(isDark),
          border: Border.all(color: NaviColors.dividerC(isDark)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            for (final mode in TravelMode.values)
              Expanded(
                child: _ModeChip(
                  mode: mode,
                  option: options[mode],
                  selected: mode == selected,
                  isDark: isDark,
                  onTap: () => onChanged(mode),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final TravelMode mode;
  final RouteOption? option;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _ModeChip({
    required this.mode,
    required this.option,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final summary = option == null
        ? '—'
        : '${RoutePreviewData.formatDuration(option!.duration)} · '
            '${DistanceFormatter.format(option!.distanceMeters)}';

    return Semantics(
      button: true,
      selected: selected,
      label: '${mode.label}, $summary',
      child: InkWell(
        key: Key('travelModeChip_${mode.storageName}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: selected
                ? RoutePreviewTheme.emeraldTint()
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    _icon,
                    size: 14,
                    color: selected
                        ? RoutePreviewTheme.emerald
                        : NaviColors.textSecondary(isDark),
                  ),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      mode.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: NaviType.uiFontFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? RoutePreviewTheme.emerald
                            : NaviColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: NaviType.uiFontFamily,
                  fontSize: 10,
                  color: NaviColors.textSecondary(isDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData get _icon => switch (mode) {
        TravelMode.matatu => Icons.directions_bus,
        TravelMode.walk => Icons.directions_walk,
        TravelMode.car => Icons.directions_car,
      };
}
