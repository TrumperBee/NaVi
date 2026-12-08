import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;

import '../models/search_result.dart';
import '../models/travel_mode.dart';
import '../viewmodels/search_viewmodel.dart';
import '../core/constants.dart';
import '../design/navi_colors.dart';
import '../utils/distance_formatter.dart';
import '../services/distance_calculator.dart';

typedef SearchDestinationSelected = void Function(
  String label,
  LatLng point, {
  TravelMode? preferredMode,
});

class SearchOverlay extends StatefulWidget {
  final bool isTransportMode;
  final SearchDestinationSelected onSelectDestination;
  final VoidCallback onClose;

  /// Current user position, used to show "distance from you" per result.
  final LatLng? userPosition;

  /// Common Nairobi destinations offered while the field is still empty.
  /// Tapping one types it into the field, which runs the normal search.
  static const List<String> popularSuggestions = [
    'CBD',
    'Westlands',
    'Kibera',
    'Embakasi',
    'Gikomba',
    'Kasarani',
  ];

  const SearchOverlay({
    super.key,
    required this.isTransportMode,
    required this.onSelectDestination,
    required this.onClose,
    this.userPosition,
  });

  @override
  State<SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends State<SearchOverlay> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onTextChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    context.read<SearchViewModel>().updateQuery(
          _searchController.text,
          userLocation: widget.userPosition,
        );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SearchViewModel>(
      builder: (context, viewModel, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        // NOTE: no Positioned here — this widget must be a direct child of the
        // caller's Stack (or wrapped by it). Returning a ParentDataWidget from
        // inside another widget breaks Stack layout and takes the whole screen
        // down with a white screen. Sizing/positioning belongs to the caller.
        return Material(
          elevation: 6,
          color: NaviColors.surface(isDark),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  decoration: BoxDecoration(
                    border: Border(
                        bottom: BorderSide(color: NaviColors.dividerC(isDark))),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              autofocus: true,
                              decoration: InputDecoration(
                                hintText:
                                    'Search for a place, stage, or address...',
                                prefixIcon: const Icon(Icons.search),
                                border: InputBorder.none,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: widget.onClose,
                          ),
                        ],
                      ),
                      if (viewModel.searchSource != null &&
                          viewModel.searchSource!.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8, bottom: 4),
                            child: Row(
                              children: [
                                if (viewModel.isLoading)
                                  const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                else
                                  Icon(
                                    _getSourceIcon(viewModel.searchSource!),
                                    size: 12,
                                    color: NaviColors.textSecondary(isDark),
                                  ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    viewModel.searchSource!,
                                    style: TextStyle(
                                        fontSize: 11,
                                        color:
                                            NaviColors.textSecondary(isDark)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: viewModel.isLoading && viewModel.results.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : _searchController.text.isEmpty
                          ? _buildSuggestions(isDark)
                          : viewModel.results.isEmpty
                              ? _buildEmptyState(viewModel, isDark)
                              : ListView.builder(
                                  itemCount: viewModel.results.length,
                                  itemBuilder: (context, index) {
                                    final result = viewModel.results[index];
                                    final distanceToUser =
                                        widget.userPosition == null
                                            ? null
                                            : DistanceCalculator.distanceMeters(
                                                widget.userPosition!,
                                                LatLng(result.lat, result.lng),
                                              );
                                    return _SearchResultTile(
                                      result: result,
                                      distanceToUserMeters: distanceToUser,
                                      onSelect: (mode) =>
                                          widget.onSelectDestination(
                                        result.resolvedLabel,
                                        LatLng(result.lat, result.lng),
                                        preferredMode: mode,
                                      ),
                                    );
                                  },
                                ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSuggestions(bool isDark) {
    return SingleChildScrollView(
      key: const Key('searchSuggestions'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Popular destinations',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: NaviColors.textSecondary(isDark),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final suggestion in SearchOverlay.popularSuggestions)
                ActionChip(
                  key: ValueKey('searchSuggestion_$suggestion'),
                  label: Text(suggestion),
                  avatar: Icon(
                    Icons.place_outlined,
                    size: 16,
                    color: AppConstants.nairobiGreen,
                  ),
                  onPressed: () {
                    _searchController.text = suggestion;
                    _searchController.selection = TextSelection.collapsed(
                      offset: suggestion.length,
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(SearchViewModel viewModel, bool isDark) {
    final title = viewModel.error ?? 'No results found';
    final showFallbackNote = viewModel.error?.contains('local stage') == true ||
        viewModel.error?.contains('network') == true ||
        viewModel.searchSource?.contains('local stage') == true;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search_off,
              size: 48, color: NaviColors.textSecondary(isDark)),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: NaviColors.textPrimary(isDark),
                  fontWeight: FontWeight.w600),
            ),
          ),
          if (showFallbackNote) ...[
            const SizedBox(height: 8),
            Text(
              'Try local stage names or check your connection.',
              style: TextStyle(
                  fontSize: 12, color: NaviColors.textSecondary(isDark)),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }

  IconData _getSourceIcon(String source) {
    if (source.contains('exact') || source.contains('Local')) {
      return Icons.directions_bus;
    } else if (source.contains('Mapbox') || source.contains('corridor')) {
      return Icons.map;
    } else if (source.contains('Cached')) {
      return Icons.cached;
    }
    return Icons.search;
  }
}

class _SearchResultTile extends StatelessWidget {
  final SearchResult result;

  /// Straight-line distance from the user to this result's resolved point.
  final double? distanceToUserMeters;

  /// Null asks the caller to keep its remembered mode; an explicit Walk/Car
  /// pref is used by the no-matatu actions below.
  final void Function(TravelMode? mode) onSelect;

  const _SearchResultTile({
    required this.result,
    required this.distanceToUserMeters,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isExactMatch = result.source == SearchResultSource.exactStage;
    final isNoTransit =
        result.nearestStageName == SearchResult.noMatatuRouteLabel;
    final hasCorridor = result.matchedCorridorName != null;

    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isNoTransit
              ? Colors.orange.withValues(alpha: 0.12)
              : isExactMatch
                  ? AppConstants.nairobiGreen.withValues(alpha: 0.1)
                  : Colors.blue.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(
          isNoTransit
              ? Icons.place
              : isExactMatch
                  ? Icons.directions_bus
                  : Icons.place,
          color: isNoTransit
              ? Colors.orange
              : isExactMatch
                  ? AppConstants.nairobiGreen
                  : Colors.blue,
          size: 20,
        ),
      ),
      title: Text(
        result.resolvedLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _buildSecondaryLine(isExactMatch, hasCorridor, isNoTransit),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isNoTransit
                  ? Colors.orange.shade700
                  : NaviColors.textSecondary(isDark),
              fontSize: 12,
            ),
          ),
          if (result.routeNumbers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(
                spacing: 4,
                runSpacing: 2,
                children: result.routeNumbers
                    .map((r) => Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: (isExactMatch
                                    ? AppConstants.nairobiGreen
                                    : Colors.blue)
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            r,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isExactMatch
                                  ? AppConstants.nairobiGreen
                                  : Colors.blue,
                            ),
                          ),
                        ))
                    .toList(),
              ),
            ),
          if (isNoTransit)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(
                spacing: 4,
                children: [
                  _NoRouteAction(
                    key: const ValueKey('searchWalkAction'),
                    icon: Icons.directions_walk,
                    label: 'Walk',
                    onTap: () => onSelect(TravelMode.walk),
                  ),
                  _NoRouteAction(
                    key: const ValueKey('searchCarAction'),
                    icon: Icons.directions_car,
                    label: 'Car',
                    onTap: () => onSelect(TravelMode.car),
                  ),
                ],
              ),
            ),
        ],
      ),
      isThreeLine: result.routeNumbers.isNotEmpty || isNoTransit,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (distanceToUserMeters != null && distanceToUserMeters!.isFinite)
            Text(
              '${DistanceFormatter.format(distanceToUserMeters!)} away',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: NaviColors.textSecondary(isDark),
              ),
            ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isExactMatch
                  ? AppConstants.nairobiGreen.withValues(alpha: 0.1)
                  : isNoTransit
                      ? Colors.orange.withValues(alpha: 0.12)
                      : Colors.blue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              isExactMatch ? 'Stage' : 'Place',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: isExactMatch
                    ? AppConstants.nairobiGreen
                    : isNoTransit
                        ? Colors.orange.shade700
                        : Colors.blue,
              ),
            ),
          ),
        ],
      ),
      onTap: () => onSelect(isNoTransit ? TravelMode.walk : null),
    );
  }

  String _buildSecondaryLine(
    bool isExactMatch,
    bool hasCorridor,
    bool isNoTransit,
  ) {
    if (isNoTransit) return SearchResult.noMatatuRouteLabel;
    if (isExactMatch) {
      return result.routeNumbers.isNotEmpty
          ? 'Stage · ${result.routeNumbers.join(', ')} routes'
          : 'Nairobi stage';
    }
    if (result.secondaryLine != null && result.secondaryLine!.isNotEmpty) {
      return result.secondaryLine!;
    }
    if (hasCorridor) {
      return 'Near ${result.matchedCorridorName} corridor';
    }
    return 'Resolved place';
  }
}

class _NoRouteAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _NoRouteAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 14),
      label: Text(label),
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: Colors.orange.shade800,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}
