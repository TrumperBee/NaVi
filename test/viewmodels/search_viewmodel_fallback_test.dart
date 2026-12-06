import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:navi_app/data/nairobi_places_seed.dart';
import 'package:navi_app/data/nairobi_stages_seed.dart';
import 'package:navi_app/models/search_result.dart';
import 'package:navi_app/services/geocoding_service.dart';
import 'package:navi_app/services/place_registry.dart';
import 'package:navi_app/services/places_import_service.dart';
import 'package:navi_app/services/stage_registry.dart';
import 'package:navi_app/services/unified_search_index.dart';
import 'package:navi_app/viewmodels/search_viewmodel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    PlaceRegistry.setPlaces(nairobiPlaces);
    StageRegistry.setStages(nairobiStages);
    await PlacesImportService.loadBundledPlaces();
    UnifiedSearchIndex.rebuild();
  });

  SearchViewModel buildViewModel(http.Client client, {int debounceMs = 5}) {
    return SearchViewModel(
      geocodingService: GeocodingService(accessToken: 't', client: client),
      debounceMs: debounceMs,
    );
  }

  MockClient countingClient(void Function() onRequest) {
    return MockClient((_) async {
      onRequest();
      return http.Response(json.encode({'features': []}), 200);
    });
  }

  group('SearchViewModel unified local index + Mapbox fallback', () {
    test('enough local matches skip the Mapbox call entirely', () async {
      var requests = 0;
      final vm = buildViewModel(countingClient(() => requests++));

      vm.updateQuery('kenyatta');
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(vm.results.length, greaterThanOrEqualTo(3));
      expect(requests, 0);
      expect(vm.error, isNull);
      vm.dispose();
    });

    test('a no-matatu place stays selectable and marked, never an error',
        () async {
      var requests = 0;
      final vm = buildViewModel(countingClient(() => requests++));

      vm.updateQuery('Roysambu');
      await Future<void>.delayed(const Duration(milliseconds: 250));

      final place = vm.results
          .where((result) => result.resolvedLabel == 'Roysambu')
          .toList();
      expect(place, isNotEmpty);
      expect(place.first.nearestStageName, SearchResult.noMatatuRouteLabel);
      // Whether or not Mapbox is consulted, the local place is never turned
      // into an error or hidden.
      expect(vm.error, isNull);
      vm.dispose();
    });

    test('no local matches fall back to Mapbox', () async {
      var requests = 0;
      final vm = buildViewModel(countingClient(() => requests++));

      vm.updateQuery('zzzznotrealplace');
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(requests, 1);
      vm.dispose();
    });
  });
}
