import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:navi_app/data/nairobi_places_seed.dart';
import 'package:navi_app/models/place_record.dart';
import 'package:navi_app/services/place_registry.dart';

/// Loads the bundled OpenStreetMap place dataset into [PlaceRegistry] at app
/// startup, next to the hand-curated [nairobiPlaces] seed.
///
/// `assets/data/places/places_osm.json` is generated (never hand-edited) by
/// `tools/places_import/import_osm_places.py`. It holds the bulk places that
/// are too many to curate by hand, plus extra aliases discovered for places
/// that already exist in the seed — the seed record stays the canonical one, it
/// just gains the new names. Data is © OpenStreetMap contributors, ODbL.
///
/// The load is one `rootBundle` read and one JSON decode (~0.6 MB) followed by
/// record construction; the parsed document is dropped immediately so only the
/// [PlaceRecord]s stay resident.
class PlacesImportService {
  PlacesImportService._();

  static const String assetPath = 'assets/data/places/places_osm.json';

  /// Required attribution line for the ODbL place data.
  static const String attribution =
      'Place data © OpenStreetMap contributors (ODbL)';

  /// Source tag persisted for imported places, per the spec §5.
  static const String _sourceTag = 'osmImport';

  static bool _loaded = false;
  static int _importedCount = 0;

  /// Number of OSM places currently registered, 0 before [loadBundledPlaces].
  static int get importedCount => _importedCount;

  /// True once [loadBundledPlaces] has populated [PlaceRegistry].
  static bool get isLoaded => _loaded;

  /// Reads the bundled OSM places and swaps them into [PlaceRegistry] after the
  /// seed, so exact-name ties keep resolving to the curated seed record.
  ///
  /// Returns the number of imported OSM places registered. Repeated calls are
  /// no-ops after the first success. Throws when the asset is missing or
  /// malformed; callers keep the seed-only registry in that case.
  static Future<int> loadBundledPlaces() async {
    if (_loaded) return _importedCount;

    // cache: false — the 0.6 MB string is only needed for this one decode.
    final raw = await rootBundle.loadString(assetPath, cache: false);
    final document = jsonDecode(raw) as Map<String, dynamic>;

    final seedAliases = <String, List<String>>{};
    final rawSeedAliases = document['seed_aliases'];
    if (rawSeedAliases is Map) {
      for (final entry in rawSeedAliases.entries) {
        final id = entry.key;
        final aliases = entry.value;
        if (id is String && aliases is List) {
          seedAliases[id] = aliases.whereType<String>().toList(growable: false);
        }
      }
    }

    final places = <PlaceRecord>[
      for (final seed in nairobiPlaces) _withExtraAliases(seed, seedAliases),
    ];
    final seedIds = {for (final place in places) place.placeId};

    var imported = 0;
    final rawPlaces = document['places'];
    if (rawPlaces is List) {
      for (final rawPlace in rawPlaces) {
        if (rawPlace is! Map) continue;
        final record = _toPlaceRecord(Map<String, dynamic>.from(rawPlace));
        if (record == null || seedIds.contains(record.placeId)) continue;
        places.add(record);
        imported += 1;
      }
    }

    if (imported == 0) {
      throw const FormatException('places_osm.json contains no usable places');
    }

    PlaceRegistry.setPlaces(places);
    _importedCount = imported;
    _loaded = true;
    return imported;
  }

  static PlaceRecord _withExtraAliases(
    PlaceRecord seed,
    Map<String, List<String>> seedAliases,
  ) {
    final extra = seedAliases[seed.placeId];
    if (extra == null || extra.isEmpty) return seed;

    final known = {for (final alias in seed.aliases) alias.toLowerCase()};
    final merged = [...seed.aliases];
    for (final alias in extra) {
      final name = alias.trim();
      if (name.isEmpty || !known.add(name.toLowerCase())) continue;
      merged.add(name);
    }
    if (merged.length == seed.aliases.length) return seed;

    return PlaceRecord(
      placeId: seed.placeId,
      name: seed.name,
      aliases: merged,
      type: seed.type,
      latitude: seed.latitude,
      longitude: seed.longitude,
      source: seed.source,
      confidence: seed.confidence,
    );
  }

  static PlaceRecord? _toPlaceRecord(Map<String, dynamic> raw) {
    final name = (raw['name'] as String?)?.trim();
    final placeId = (raw['place_id'] as String?)?.trim();
    if (name == null || name.isEmpty || placeId == null || placeId.isEmpty) {
      return null;
    }
    final lat = raw['lat'];
    final lng = raw['lng'];
    if (lat is! num || lng is! num) return null;

    return PlaceRecord.fromMap({
      ...raw,
      'name': name,
      'place_id': placeId,
      'source': _sourceTag,
      'confidence': PlaceConfidence.unverified.name,
    });
  }
}
