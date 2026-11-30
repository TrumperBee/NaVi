import 'package:test/test.dart';
import 'package:navi_app/models/app_settings.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/services/navigation_service.dart';

void main() {
  group('NavigationService instruction wording', () {
    test('walk and board instructions use display names and canonical formats',
        () async {
      final origin = Node(
        id: 'origin',
        name: 'Origin',
        lat: -1.28,
        lng: 36.81,
        type: 'temporary',
      );
      final boarding = StageModel(
        id: 'ska',
        name: 'S.K.A.',
        fullName: 'Landimawe Stage',
        lat: -1.295899,
        lng: 36.839693,
        corridor: 'Lusaka Road',
        routes: const ['69'],
      );
      final destination = StageModel(
        id: 'muthurwa',
        name: 'Muthurwa',
        lat: -1.2901,
        lng: 36.8350,
        corridor: 'cbd',
        routes: const ['69'],
      );

      Edge edge(String id, Node from, Node to, List<String> routes,
              double distance) =>
          Edge(
            id: id,
            from: from,
            to: to,
            distance: distance,
            routeNumbers: routes,
            averageTime: 600,
            baseFare: 0,
            trafficLevel: 'low',
            lastUpdated: DateTime(2026),
          );

      final service = NavigationService()..setDistanceUnit(DistanceUnit.km);
      final instructions = await service.getTransportInstructions(
        [origin, boarding, destination],
        [
          edge('walk', origin, boarding, const ['walk'], 120),
          edge('ride', boarding, destination, const ['69'], 5200),
        ],
      );

      expect(instructions.map((step) => step.instruction), [
        'Walk 120 m to Landimawe Stage (Lusaka Road)',
        'Board Route 69 toward Muthurwa',
      ]);
    });
  });
}
