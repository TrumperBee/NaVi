import 'dart:math';

import 'package:latlong2/latlong.dart';
import 'package:navi_app/data/nairobi_stages_seed.dart';
import 'package:navi_app/models/place_record.dart';
import 'package:navi_app/services/place_registry.dart';
import 'package:navi_app/services/stage_registry.dart';
import 'package:navi_app/utils/string_match.dart';

/// One ranked hit from [UnifiedSearchIndex].
enum UnifiedSearchKind { place, stage }

/// A single fuzzy-search hit over the place and stage universes.
///
/// The hit keeps the original [PlaceRecord] or [StageData] so callers can build
/// their own presentation object without re-looking it up in a registry.
class UnifiedSearchHit {
  final String label;
  final double lat;
  final double lng;
  final UnifiedSearchKind kind;
  final PlaceRecord? place;
  final StageData? stage;

  /// The name/alias that actually matched, useful for showing why a result was
  /// returned (and for asserting alias matches in tests).
  final String matchedName;
  final bool matchedAlias;
  final int matchTier;
  final double score;
  final double distanceMeters;

  const UnifiedSearchHit({
    required this.label,
    required this.lat,
    required this.lng,
    required this.kind,
    this.place,
    this.stage,
    required this.matchedName,
    required this.matchedAlias,
    required this.matchTier,
    required this.score,
    required this.distanceMeters,
  });
}

/// One in-memory fuzzy index over [PlaceRegistry.all] + [StageRegistry.all].
///
/// Matching order (highest first), case-insensitive:
///   1. exact name or alias
///   2. name or alias starts with the query
///   3. every query word starts some word in the name/alias
///   4. contains the query
///   5. typo tolerance (1 edit for 4-6 letters, 2 edits for 7+)
///
/// Curated places stay ahead of individual stages through [PlaceType] boosts:
/// institutions, neighbourhoods (areas) and landmarks get the largest boost.
/// A user location is only ever a tie-breaker after score, never a rank source.
class UnifiedSearchIndex {
  UnifiedSearchIndex._();

  static List<_IndexEntry> _entries = const [];
  static bool _built = false;

  /// Number of indexed places + stages. Exposed for startup logging/tests.
  static int get entryCount => _entries.length;

  static bool get isBuilt => _built;

  /// Rebuilds the index from the current [PlaceRegistry] and [StageRegistry].
  /// Call once at startup after the GTFS and OSM imports have populated the
  /// registries. Repeated calls are safe.
  static void rebuild() {
    final entries = <_IndexEntry>[];

    for (final place in PlaceRegistry.all) {
      entries.add(_IndexEntry.place(place));
    }
    for (final stage in StageRegistry.all) {
      entries.add(_IndexEntry.stage(stage));
    }

    _entries = List.unmodifiable(entries);
    _built = true;
  }

  /// Lazily builds the index for unit tests and any code path that runs before
  /// the startup rebuild.
  static void ensureBuilt() {
    if (!_built) rebuild();
  }

  /// Ranks everything matching [query], best first.
  ///
  /// [userLocation] only breaks ties between hits with the same score; it can
  /// never promote a weaker text match over a stronger one.
  static List<UnifiedSearchHit> search(
    String query, {
    LatLng? userLocation,
    int limit = 8,
  }) {
    ensureBuilt();

    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];

    final queryWords = normalized
        .split(RegExp(r'[^a-z0-9]+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);

    final hits = <UnifiedSearchHit>[];
    for (final entry in _entries) {
      final match = entry.bestMatch(normalized, queryWords);
      if (match == null) continue;

      hits.add(UnifiedSearchHit(
        label: entry.label,
        lat: entry.lat,
        lng: entry.lng,
        kind: entry.kind,
        place: entry.place,
        stage: entry.stage,
        matchedName: match.name,
        matchedAlias: match.isAlias,
        matchTier: match.tier,
        score: match.tierScore + entry.typeBoost + match.quality,
        distanceMeters: userLocation == null
            ? double.infinity
            : _haversineMeters(
                userLocation.latitude,
                userLocation.longitude,
                entry.lat,
                entry.lng,
              ),
      ));
    }

    hits.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;

      // Distance is deliberately the first tie-breaker, never a primary rank.
      final byDistance = a.distanceMeters.compareTo(b.distanceMeters);
      if (byDistance != 0) return byDistance;

      final byLength = a.label.length.compareTo(b.label.length);
      if (byLength != 0) return byLength;
      return a.label.compareTo(b.label);
    });

    return List.unmodifiable(hits.take(limit));
  }

  static double _haversineMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const double earthRadius = 6371000;
    final dLat = (lat2 - lat1) * pi / 180;
    final dLng = (lng2 - lng1) * pi / 180;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180) *
            cos(lat2 * pi / 180) *
            sin(dLng / 2) *
            sin(dLng / 2);
    return 2 * atan2(sqrt(a), sqrt(1 - a)) * earthRadius;
  }
}

class _IndexEntry {
  final String label;
  final double lat;
  final double lng;
  final UnifiedSearchKind kind;
  final PlaceRecord? place;
  final StageData? stage;
  final double typeBoost;
  final List<_IndexedName> names;

  const _IndexEntry({
    required this.label,
    required this.lat,
    required this.lng,
    required this.kind,
    required this.place,
    required this.stage,
    required this.typeBoost,
    required this.names,
  });

  factory _IndexEntry.place(PlaceRecord place) {
    final names = <_IndexedName>[
      _IndexedName(place.name, isAlias: false),
      for (final alias in place.aliases)
        if (alias.trim().isNotEmpty) _IndexedName(alias, isAlias: true),
    ];
    return _IndexEntry(
      label: place.name,
      lat: place.latitude,
      lng: place.longitude,
      kind: UnifiedSearchKind.place,
      place: place,
      stage: null,
      typeBoost: _placeTypeBoost(place.type),
      names: _dedupeNames(names),
    );
  }

  factory _IndexEntry.stage(StageData stage) {
    // StageData has no alias list; its full/expanded display name and area are
    // the closest rider-facing alternatives, so index them the same way.
    final names = <_IndexedName>[
      _IndexedName(stage.name, isAlias: false),
      if ((stage.fullName ?? '').trim().isNotEmpty)
        _IndexedName(stage.fullName!, isAlias: true),
      if (stage.displayName.trim().isNotEmpty &&
          stage.displayName.trim().toLowerCase() != stage.name.toLowerCase())
        _IndexedName(stage.displayName, isAlias: true),
      if ((stage.area ?? '').trim().isNotEmpty)
        _IndexedName(stage.area!, isAlias: true),
      if (stage.displayCorridor.trim().isNotEmpty)
        _IndexedName(stage.displayCorridor, isAlias: true),
    ];
    return _IndexEntry(
      label: stage.name,
      lat: stage.lat,
      lng: stage.lng,
      kind: UnifiedSearchKind.stage,
      place: null,
      stage: stage,
      typeBoost: 0,
      names: _dedupeNames(names),
    );
  }

  _NameMatch? bestMatch(String query, List<String> queryWords) {
    _NameMatch? best;
    for (final name in names) {
      final match = name.match(query, queryWords);
      if (match == null) continue;
      if (best == null || match.rank > best.rank) {
        best = match;
      }
    }
    return best;
  }
}

class _IndexedName {
  final String display;
  final String normalized;
  final List<String> words;
  final bool isAlias;

  _IndexedName(String name, {required this.isAlias})
      : display = name.trim(),
        normalized = name.trim().toLowerCase(),
        words = name
            .trim()
            .toLowerCase()
            .split(RegExp(r'[^a-z0-9]+'))
            .where((word) => word.isNotEmpty)
            .toList(growable: false);

  _NameMatch? match(String query, List<String> queryWords) {
    if (normalized.isEmpty || query.isEmpty) return null;

    if (normalized == query) {
      return _NameMatch(
        name: display,
        isAlias: isAlias,
        tier: 5,
        rank: 5,
        quality: 60,
      );
    }

    if (normalized.startsWith(query)) {
      return _NameMatch(
        name: display,
        isAlias: isAlias,
        tier: 4,
        rank: 4,
        quality: 50 + 10 * (query.length / normalized.length),
      );
    }

    if (_allQueryWordsStartNameWords(queryWords)) {
      final coverage = words.isEmpty ? 0.0 : queryWords.length / words.length;
      return _NameMatch(
        name: display,
        isAlias: isAlias,
        tier: 3,
        rank: 3,
        quality: 50 + 10 * coverage.clamp(0.0, 1.0),
      );
    }

    if (normalized.contains(query)) {
      return _NameMatch(
        name: display,
        isAlias: isAlias,
        tier: 2,
        rank: 2,
        quality: 50 + 10 * (query.length / normalized.length),
      );
    }

    final typoDistance = _typoDistance(query, queryWords);
    if (typoDistance != null) {
      return _NameMatch(
        name: display,
        isAlias: isAlias,
        tier: 1,
        rank: 1,
        quality: 50 - typoDistance * 10,
      );
    }

    return null;
  }

  bool _allQueryWordsStartNameWords(List<String> queryWords) {
    if (queryWords.isEmpty) return false;
    for (final queryWord in queryWords) {
      if (!words.any((nameWord) => nameWord.startsWith(queryWord))) {
        return false;
      }
    }
    return true;
  }

  /// Returns the edit distance when [query] is within the allowed typo budget,
  /// otherwise null. The budget scales with query length per the brief: one
  /// edit for 4-6 letters, two edits for 7+.
  int? _typoDistance(String query, List<String> queryWords) {
    if (query.length < 4) return null;
    final tolerance = query.length >= 7 ? 2 : 1;

    int best;
    if (queryWords.length == 1) {
      best = query.length;
      for (final word in words) {
        final distance = levenshteinDistance(query, word);
        if (distance < best) best = distance;
      }
    } else {
      best = levenshteinDistance(query, normalized);
    }

    return best <= tolerance ? best : null;
  }
}

class _NameMatch {
  final String name;
  final bool isAlias;
  final int tier;
  final int rank;
  final double quality;

  const _NameMatch({
    required this.name,
    required this.isAlias,
    required this.tier,
    required this.rank,
    required this.quality,
  });

  double get tierScore => switch (tier) {
        5 => 5000,
        4 => 4000,
        3 => 3000,
        2 => 2000,
        _ => 1000,
      };
}

List<_IndexedName> _dedupeNames(List<_IndexedName> names) {
  final seen = <String>{};
  final result = <_IndexedName>[];
  for (final name in names) {
    final key = name.normalized;
    if (key.isEmpty || !seen.add(key)) continue;
    result.add(name);
  }
  return result;
}

double _placeTypeBoost(PlaceType type) {
  return switch (type) {
    // Institutions, neighbourhoods (areas) and landmarks are the places a
    // rider usually means; they outrank individual stages and generic
    // buildings at the same text-match tier.
    PlaceType.institution => 300,
    PlaceType.area => 300,
    PlaceType.landmark => 300,
    PlaceType.building => 50,
  };
}
