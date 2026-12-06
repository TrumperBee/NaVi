import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:navi_app/models/search_result.dart';
import 'package:navi_app/services/geocoding_service.dart';
import 'package:navi_app/services/corridor_resolver.dart';
import 'package:navi_app/services/unified_search_index.dart';

class SearchViewModel extends ChangeNotifier {
  final GeocodingService _geocodingService;
  final int _debounceMs;
  final int _cacheSize;

  String _searchQuery = '';
  bool _isLoading = false;
  List<SearchResult> _results = [];
  String? _error;
  String? _searchSource;
  LatLng? _userLocation;

  final LinkedHashMap<String, List<SearchResult>> _cache =
      LinkedHashMap<String, List<SearchResult>>();
  Timer? _debounceTimer;

  SearchViewModel({
    GeocodingService? geocodingService,
    int debounceMs = 400,
    int cacheSize = 20,
  })  : _geocodingService = geocodingService ?? GeocodingService(),
        _debounceMs = debounceMs,
        _cacheSize = cacheSize;

  String get searchQuery => _searchQuery;
  bool get isLoading => _isLoading;
  List<SearchResult> get results => List.unmodifiable(_results);
  String? get error => _error;
  String? get searchSource => _searchSource;
  LatLng? get userLocation => _userLocation;

  /// Exposed so consumers (e.g. the saved-destination dialog) can reverse
  /// geocode with the same Mapbox client and token.
  GeocodingService get geocodingService => _geocodingService;

  void updateQuery(String query, {LatLng? userLocation}) {
    final trimmed = query.trim();
    if (userLocation != null) _userLocation = userLocation;
    if (trimmed == _searchQuery) return;

    _searchQuery = trimmed;
    _error = null;
    notifyListeners();

    if (trimmed.isEmpty) {
      _debounceTimer?.cancel();
      _clearResults();
      return;
    }

    final localCount = _runLocalSearch(trimmed);

    // Mapbox is a fallback, not a parallel search layer: only ask it when the
    // local place/stage index could not fill a useful result list.
    if (localCount < 3) {
      _scheduleGeocodeSearch(trimmed);
    } else {
      _debounceTimer?.cancel();
    }
  }

  /// Local matches come from the one unified index (places + stages, including
  /// aliases), ranked by [UnifiedSearchIndex]. A place and its stage are
  /// intentionally both kept: "Roysambu" yields the area place and the
  /// "Roysambu Stage" stop as distinct options (§3).
  int _runLocalSearch(String query) {
    final hits = UnifiedSearchIndex.search(
      query,
      userLocation: _userLocation,
      limit: 8,
    );

    final local = <SearchResult>[];
    for (final hit in hits) {
      final stage = hit.stage;
      if (stage != null) {
        local.add(SearchResult.exactStage(
          query: query,
          stageName: stage.name,
          lat: stage.lat,
          lng: stage.lng,
          routeNumbers: stage.routeNumbers,
        ));
        continue;
      }

      final place = hit.place;
      if (place != null) {
        // resolvePlace marks a place with no nearby matatu corridor with
        // [SearchResult.noMatatuRouteLabel] instead of dropping it.
        local.add(CorridorResolver.resolvePlace(place, query: query));
      }
    }

    // A place can resolve to the very stop its name matches ("Commercial"
    // -> "Commercial Terminus"); collapse the exact duplicate, keeping the
    // higher-priority place first.
    final seen = <String>{};
    final distinct = <SearchResult>[];
    for (final result in local) {
      final key = '${result.resolvedLabel}|'
          '${result.lat.toStringAsFixed(5)},'
          '${result.lng.toStringAsFixed(5)}';
      if (seen.add(key)) distinct.add(result);
    }

    _updateResults(distinct, _localSourceLabel(distinct));
    return distinct.length;
  }

  String _localSourceLabel(List<SearchResult> local) {
    if (local.isEmpty) return 'No local matches';
    final hasPlace =
        local.any((r) => r.source == SearchResultSource.localPlace);
    final hasStage =
        local.any((r) => r.source == SearchResultSource.exactStage);
    if (hasPlace && hasStage) return 'Local places + stage matches';
    if (hasPlace) return 'Local places';
    return 'Local stage matches';
  }

  void _scheduleGeocodeSearch(String query) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(Duration(milliseconds: _debounceMs), () {
      _executeGeocodeSearch(query);
    });
  }

  Future<void> _executeGeocodeSearch(String query) async {
    // A newer keystroke may have replaced this query while the debounce ran.
    if (query != _searchQuery) return;

    final cacheKey = query.toLowerCase();
    if (_cache.containsKey(cacheKey)) {
      if (query != _searchQuery) return;
      final cached = _cache[cacheKey]!;
      _updateResults(_mergeLocal(cached, query), 'Cached');
      return;
    }

    _setLoading(true);
    _searchSource = 'Searching Mapbox...';
    notifyListeners();

    try {
      final geocodeResults = await _geocodingService.geocodeMultiple(
        query,
        limit: 8,
        proximity: _userLocation,
      );
      if (query != _searchQuery) return;

      final resolved = geocodeResults
          .map((g) => CorridorResolver.resolve(query, g))
          .toList();

      if (resolved.isEmpty) {
        // Genuinely no matches: the ROLE demands an explanatory message rather
        // than a silent blank list. Only surface it when local layers are also
        // missing for this query.
        if (_results.isNotEmpty &&
            (_results.first.source == SearchResultSource.exactStage ||
                _results.first.source == SearchResultSource.localPlace)) {
          _searchSource = 'Local places + stage matches only';
        } else {
          _error = 'No results found for "$query"';
          _searchSource = 'No results found';
        }
      } else {
        final merged = _mergeLocal(resolved, query);
        _addToCache(cacheKey, merged);
        _updateResults(merged, 'Mapbox Geocoding');

        _searchSource = 'Resolved via Mapbox';
        final matched = merged.where((r) => r.matchedCorridorName != null);
        if (matched.isNotEmpty) {
          _searchSource = 'Mapbox + ${matched.first.matchedCorridorName} corridor';
        }
        _error = null;
      }
    } on GeocodingError catch (e) {
      if (query != _searchQuery) return;
      final offline = e.type == GeocodingErrorType.network ||
          e.type == GeocodingErrorType.timeout;
      // Keep the local results already on screen, and say why the list is
      // reduced rather than crashing or hanging.
      if (_results.isNotEmpty) {
        _error = offline
            ? 'Offline — showing local matches'
            : 'Geocoding limited — showing local matches';
        _searchSource = _error!;
      } else {
        _error = offline
            ? 'No network available'
            : 'Geocoding failed: ${e.message}';
        _searchSource = _error!;
      }
    } on Exception catch (e) {
      if (query != _searchQuery) return;
      _error = 'Geocoding failed: $e';
      _searchSource = 'Error: ${e.toString()}';
    } finally {
      if (query == _searchQuery) _setLoading(false);
    }
  }

  /// Local place/stage matches come first, followed by geocoded results that
  /// aren't already represented by the same coordinate.
  List<SearchResult> _mergeLocal(List<SearchResult> geocoded, String query) {
    final local = _results
        .where((r) => r.source == SearchResultSource.exactStage ||
            r.source == SearchResultSource.localPlace)
        .toList();
    final seen = <String>{for (final r in local) _resultKey(r)};
    final merged = <SearchResult>[...local];
    for (final r in geocoded) {
      final key = _resultKey(r);
      if (seen.add(key)) merged.add(r);
    }
    return merged;
  }

  String _resultKey(SearchResult r) {
    final coords = '${r.lat.toStringAsFixed(5)},${r.lng.toStringAsFixed(5)}';
    if (r.source == SearchResultSource.exactStage) return r.nearestStageName;
    return '${r.resolvedLabel}|$coords';
  }

  void _updateResults(List<SearchResult> newResults, String source) {
    _results = newResults;
    _searchSource = source;
    _error = null;
    notifyListeners();
  }

  void _addToCache(String key, List<SearchResult> results) {
    if (_cache.length >= _cacheSize) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey);
    }
    _cache[key] = results;
  }

  void _clearResults() {
    _results = [];
    _searchSource = '';
    _error = null;
    notifyListeners();
  }

  void _setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  void clear() {
    _searchQuery = '';
    _clearResults();
    _cache.clear();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _geocodingService.dispose();
    super.dispose();
  }
}