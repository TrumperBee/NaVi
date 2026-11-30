import 'package:test/test.dart';
import 'package:navi_app/models/app_settings.dart';
import 'package:navi_app/models/stage_record.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/utils/stage_instruction_text.dart';

void main() {
  group('StageInstructionText', () {
    test('prefers an explicit full name over the short name', () {
      expect(
        StageInstructionText.stageName(
          'CBD - Kencom',
          fullName: 'Nairobi CBD - Kencom',
        ),
        'Nairobi CBD - Kencom',
      );
    });

    test('expands known bundled abbreviations in one place', () {
      expect(StageInstructionText.stageName('S.K.A.'), 'Landimawe Stage');
      expect(StageInstructionText.stageName('ska'), 'Landimawe Stage');
      expect(
        StageInstructionText.stageName('OTC Bus Stop'),
        'Overseas Trading Company Stage',
      );
      expect(StageInstructionText.stageName('TRM'), 'Two Rivers Mall');
      expect(
        StageInstructionText.stageName('JKIA Airport Stage'),
        'Jomo Kenyatta International Airport',
      );
    });

    test('falls back to the short name when no rule matches', () {
      expect(
        StageInstructionText.stageName('Kariobangi Stage'),
        'Kariobangi Stage',
      );
    });

    test('turns corridor ids and plain road names into display copy', () {
      expect(StageInstructionText.corridor('thika_road'), 'Thika Road');
      expect(StageInstructionText.corridor('Lusaka Road'), 'Lusaka Road');
      expect(StageInstructionText.corridor(''), '');
    });

    test('builds the canonical walk instruction with distance and corridor', () {
      expect(
        StageInstructionText.walkToStage(
          distanceMeters: 120,
          stageName: 'S.K.A.',
          corridor: 'Lusaka Road',
          unit: DistanceUnit.km,
        ),
        'Walk 120 m to Landimawe Stage (Lusaka Road)',
      );
    });

    test('builds the canonical board instruction toward a destination', () {
      expect(
        StageInstructionText.boardRoute(
          routeNumber: '69',
          destination: 'OTC',
        ),
        'Board Route 69 toward Overseas Trading Company Stage',
      );
    });
  });

  group('full_name model support', () {
    test('StageModel round-trips full_name and exposes a display name', () {
      final stage = StageModel(
        id: 'ska',
        name: 'S.K.A.',
        lat: -1.295899,
        lng: 36.839693,
        corridor: 'Lusaka Road',
        routes: const ['69'],
        fullName: 'Landimawe Stage',
      );

      expect(stage.toMap()['full_name'], 'Landimawe Stage');
      final decoded = StageModel.fromMap(stage.toMap(), stage.id);
      expect(decoded.fullName, 'Landimawe Stage');
      expect(decoded.displayName, 'Landimawe Stage');

      final abbreviatedOnly = StageModel.fromMap(
        {'name': 'S.K.A.', 'corridor': 'Lusaka Road'},
        'ska',
      );
      expect(abbreviatedOnly.fullName, isNull);
      expect(abbreviatedOnly.displayName, 'Landimawe Stage');
    });

    test('StageRecord round-trips full_name from bundled rows', () {
      final record = StageRecord(
        stageId: 'ska',
        stageName: 'S.K.A.',
        latitude: -1.295899,
        longitude: 36.839693,
        roadName: 'Lusaka Road',
        area: 'Landimawe',
        county: 'Nairobi',
        routesServed: const ['69'],
        fullName: 'Landimawe Stage',
      );

      expect(record.toMap()['full_name'], 'Landimawe Stage');
      expect(StageRecord.fromMap(record.toMap(), record.stageId).fullName,
          'Landimawe Stage');
    });
  });
}
