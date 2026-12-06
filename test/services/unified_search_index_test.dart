import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navi_app/data/nairobi_places_seed.dart';
import 'package:navi_app/data/nairobi_stages_seed.dart';
import 'package:navi_app/services/place_registry.dart';
import 'package:navi_app/services/places_import_service.dart';
import 'package:navi_app/services/stage_registry.dart';
import 'package:navi_app/services/unified_search_index.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    PlaceRegistry.setPlaces(nairobiPlaces);
    StageRegistry.setStages(nairobiStages);
    await PlacesImportService.loadBundledPlaces();
    UnifiedSearchIndex.rebuild();
  });

  tearDownAll(() {
    PlaceRegistry.setPlaces(nairobiPlaces);
    StageRegistry.setStages(nairobiStages);
    UnifiedSearchIndex.rebuild();
  });

  List<String> labelsFor(String query) =>
      UnifiedSearchIndex.search(query, limit: 8)
          .map((hit) => hit.label)
          .toList();

  group('UnifiedSearchIndex', () {
    test('indexes both places and stages', () {
      expect(UnifiedSearchIndex.entryCount,
          greaterThan(nairobiPlaces.length + nairobiStages.length));
    });

    test('"kenyatta" puts Kenyatta University in the top 3', () {
      final labels = labelsFor('kenyatta');
      expect(labels.take(3), contains('Kenyatta University'));
    });

    test('"kenyatta u" returns Kenyatta University first', () {
      final hits = UnifiedSearchIndex.search('kenyatta u');
      expect(hits, isNotEmpty);
      expect(hits.first.label, 'Kenyatta University');
    });

    test('imported neighbourhoods and institutions are searchable', () {
      expect(labelsFor('south b'), contains('South B'));
      expect(labelsFor('south c'), contains('South C'));
      expect(labelsFor('landimawe'), contains('Landimawe'));
      expect(
        labelsFor('daystar').any((label) => label.contains('Daystar')),
        isTrue,
      );
    });

    test('"kenyata" typo still finds Kenyatta places', () {
      final labels = labelsFor('kenyata');
      expect(labels.any((label) => label.contains('Kenyatta')), isTrue);
    });

    test('"ku" matches Kenyatta University by alias', () {
      final matches = UnifiedSearchIndex.search('ku')
          .where((hit) => hit.label == 'Kenyatta University')
          .toList();
      expect(matches, isNotEmpty);
      expect(matches.first.matchedAlias, isTrue);
    });

    test('"uon" matches University of Nairobi by alias', () {
      final matches = UnifiedSearchIndex.search('uon')
          .where((hit) => hit.label == 'University of Nairobi Main Campus')
          .toList();
      expect(matches, isNotEmpty);
      expect(matches.first.matchedAlias, isTrue);
    });

    test('distance only breaks ties between equal text matches', () {
      final near = UnifiedSearchIndex.search(
        'south b',
        userLocation: const LatLng(-1.31, 36.83),
      );
      final far = UnifiedSearchIndex.search(
        'south b',
        userLocation: const LatLng(-1.18, 36.93),
      );

      expect(near.first.label, 'South B');
      expect(far.first.label, 'South B');
    });
  });
}
