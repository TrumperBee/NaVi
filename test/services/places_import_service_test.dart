import 'package:flutter_test/flutter_test.dart';
import 'package:navi_app/data/nairobi_places_seed.dart';
import 'package:navi_app/models/place_record.dart';
import 'package:navi_app/services/place_registry.dart';
import 'package:navi_app/services/places_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlacesImportService', () {
    var imported = 0;
    var elapsedMs = 0;

    setUpAll(() async {
      PlaceRegistry.setPlaces(nairobiPlaces);
      final stopwatch = Stopwatch()..start();
      imported = await PlacesImportService.loadBundledPlaces();
      stopwatch.stop();
      elapsedMs = stopwatch.elapsedMilliseconds;
    });

    tearDownAll(() => PlaceRegistry.setPlaces(nairobiPlaces));

    test('loads the OSM asset into PlaceRegistry fast enough for startup', () {
      // Startup budget from the import brief.
      expect(elapsedMs, lessThan(500), reason: 'OSM place load took $elapsedMs ms');
      expect(imported, greaterThan(1000));
      expect(PlacesImportService.isLoaded, isTrue);
      expect(PlacesImportService.importedCount, imported);
      expect(PlaceRegistry.all.length, nairobiPlaces.length + imported);
    });

    test('keeps the curated seed first and adds OSM places after it', () {
      final places = PlaceRegistry.all;
      for (var i = 0; i < nairobiPlaces.length; i++) {
        expect(places[i].placeId, nairobiPlaces[i].placeId);
        expect(places[i].source, PlaceSource.contributor);
        expect(places[i].confidence, PlaceConfidence.verified);
      }

      final osmPlaces = places.skip(nairobiPlaces.length);
      expect(osmPlaces, isNotEmpty);
      for (final place in osmPlaces) {
        expect(place.source, PlaceSource.osmImport);
        expect(place.confidence, PlaceConfidence.unverified);
        expect(place.name.trim(), isNotEmpty);
        expect(place.latitude, inInclusiveRange(-1.50, -1.00));
        expect(place.longitude, inInclusiveRange(36.60, 37.20));
      }
    });

    test('all place ids stay unique and keep the PL#### shape', () {
      final ids = PlaceRegistry.all.map((place) => place.placeId).toList();
      expect(ids.toSet().length, ids.length);
      for (final id in ids) {
        expect(RegExp(r'^PL\d{4}$').hasMatch(id), isTrue, reason: id);
      }
    });

    test('a duplicate of a seed place donates its aliases to the seed', () {
      // OSM carries "Kenyatta National Hospital" under older names.
      final hospital = PlaceRegistry.findById('PL0003');
      expect(hospital, isNotNull);
      expect(hospital!.name, 'Kenyatta National Hospital');
      expect(hospital.source, PlaceSource.contributor);
      expect(hospital.aliases, contains('King George VI Hospital'));
    });

    test('requested places resolve through the local registry', () {
      expect(PlaceRegistry.findByName('South B')?.source, PlaceSource.osmImport);
      expect(PlaceRegistry.findByName('South C')?.source, PlaceSource.osmImport);
      expect(PlaceRegistry.findByName('Landimawe')?.name, 'Landimawe');
      expect(PlaceRegistry.findByName('Daystar University')?.name,
          'Daystar University');
      expect(PlaceRegistry.findByName('Strathmore University')?.name,
          'Strathmore University');
      // These two were already in the seed before the import.
      expect(PlaceRegistry.findByName('Kenyatta University')?.placeId, 'PL0006');
      expect(PlaceRegistry.findByName('USIU Africa')?.placeId, 'PL0007');
    });

    test('repeat calls do not duplicate the universe', () async {
      final size = PlaceRegistry.all.length;
      final again = await PlacesImportService.loadBundledPlaces();

      expect(again, imported);
      expect(PlaceRegistry.all.length, size);
    });
  });
}
