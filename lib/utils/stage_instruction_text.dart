import 'package:navi_app/models/app_settings.dart';
import 'package:navi_app/utils/distance_formatter.dart';

/// Display-only naming and instruction wording for stages.
///
/// This is the single place where bundled short names such as `S.K.A.` are
/// expanded for rider-facing copy. It never feeds routing, search, or stage
/// identity — those keep using the canonical `stage_name` from the data.
const Map<String, String> stageAbbreviationExpansionRules = {
  // Bundled GTFS shorthand.
  'ska': 'Landimawe Stage',
  's.k.a': 'Landimawe Stage',
  's.k.a.': 'Landimawe Stage',
  'otc': 'Overseas Trading Company Stage',
  'otc bus stop': 'Overseas Trading Company Stage',
  'otc stage': 'Overseas Trading Company Stage',
  'ku': 'Kenyatta University',
  'ku fly over': 'Kenyatta University Fly Over',
  'trm': 'Two Rivers Mall',
  'trm stage': 'Two Rivers Mall',
  'trm/roysambu': 'Two Rivers Mall/Roysambu',
  'safari park/usiu': 'Safari Park/USIU Africa',
  'toll gate jkia': 'Toll Gate Jomo Kenyatta International Airport',
  'gm': 'General Motors',
  'gm town': 'General Motors Town',
  'jkia': 'Jomo Kenyatta International Airport',
  'jkia airport stage': 'Jomo Kenyatta International Airport',
  'kws': 'Kenya Wildlife Service',
  'kws hq': 'Kenya Wildlife Service Headquarters',
  'kws headquarters stage': 'Kenya Wildlife Service Headquarters',
  'i&m': 'I&M Bank Tower',
  'i&m bank tower': 'I&M Bank Tower',
  'cbd': 'Nairobi CBD',
};

/// Human-readable corridor names for the ids used by stage data. Unknown ids
/// are prettified rather than leaking `snake_case` into an instruction.
const Map<String, String> stageCorridorDisplayNames = {
  'cbd': 'Nairobi CBD',
  'jogoo_road': 'Jogoo Road',
  'langata_road': "Lang'ata Road",
  'mombasa_road': 'Mombasa Road',
  'mt_kenya_region': 'Mt Kenya Region',
  'ngong_road': 'Ngong Road',
  'outering_road': 'Outering Road',
  'thika_road': 'Thika Road',
  'waiyaki_way': 'Waiyaki Way',
};

/// Resolves display names and builds the two canonical instruction forms:
/// `Walk <distance> to <stage> (<corridor>)` and
/// `Board Route <number> toward <destination>`.
class StageInstructionText {
  StageInstructionText._();

  /// Preferred display name for a stage. An explicit `fullName` always wins;
  /// otherwise the bundled abbreviation rules are applied, with the original
  /// short name as the final fallback.
  static String stageName(String shortName, {String? fullName}) {
    final explicit = fullName?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _expand(shortName.trim());
  }

  /// Turns a corridor id or already-readable corridor name into display copy.
  static String corridor(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    return stageCorridorDisplayNames[trimmed.toLowerCase()] ??
        trimmed
            .split(RegExp(r'[_\s]+'))
            .map((word) => word.isEmpty
                ? word
                : word[0].toUpperCase() + word.substring(1).toLowerCase())
            .join(' ');
  }

  /// `Walk 120 m to Landimawe Stage (Lusaka Road)`.
  static String walkToStage({
    required double distanceMeters,
    required String stageName,
    String? fullName,
    String? corridor,
    DistanceUnit? unit,
  }) {
    final name = StageInstructionText.stageName(stageName, fullName: fullName);
    final corridorLabel = StageInstructionText.corridor(corridor);
    final suffix = corridorLabel.isEmpty ? '' : ' ($corridorLabel)';
    final distance = DistanceFormatter.format(distanceMeters, unit: unit);
    return 'Walk $distance to $name$suffix';
  }

  /// `Board Route 69 toward Muthurwa`.
  static String boardRoute({
    required String routeNumber,
    required String destination,
  }) {
    final route = routeNumber.trim();
    final target = StageInstructionText.stageName(destination);
    return 'Board Route $route toward $target';
  }

  static String _expand(String value) {
    if (value.isEmpty) return value;

    final direct = stageAbbreviationExpansionRules[_normalize(value)];
    if (direct != null) return direct;

    // Composite stage names keep their separator but expand each part, e.g.
    // `Ladhies Road/OTC` -> `Ladhies Road/Overseas Trading Company Stage`.
    if (value.contains('/')) {
      return value
          .split('/')
          .map((part) => _expand(part.trim()))
          .join('/');
    }

    final match = RegExp(r'^([A-Za-z&]+(?:\.[A-Za-z]+)*\.?)([\s-]+)(.+)$')
        .firstMatch(value);
    if (match != null) {
      final head = _expand(match.group(1)!);
      final separator = match.group(2)!;
      final tail = match.group(3)!;
      if (head != match.group(1)) {
        final expandedTail = _expand(tail);
        return '$head$separator$expandedTail';
      }
    }

    return value;
  }

  static String _normalize(String value) {
    return value
        .toLowerCase()
        .replaceAll('.', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
