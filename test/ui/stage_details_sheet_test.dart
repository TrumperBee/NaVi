import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:navi_app/data/seed_data.dart';
import 'package:navi_app/design/navi_colors.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/providers/app_state_provider.dart';
import 'package:navi_app/screens/stage_details_sheet.dart';
import 'package:navi_app/services/settings_service.dart';
import 'package:navi_app/services/stage_route_summary.dart';

import 'fake_firebase.dart';

StageModel _stage(String id) =>
    SeedData.getStages().firstWhere((stage) => stage.id == id);

/// A deterministic stand-in for `routes.json`: seven routes serve Kencom, five
/// of them visible before the sheet expands. Route 58 also exists in the legacy
/// route list, so it can resolve a route record; 7C and 046P are GTFS-only.
List<Map<String, dynamic>> _seedKencomRoutes() => [
      for (final number in ['58', '34J', '34B', '33UTW', '46Y', '7C', '046P'])
        {
          'route_number': number,
          'peak_headway_min_range': [5, 15],
          'offpeak_headway_min_range': [5, 15],
          'directions': [
            {
              'headsign': 'Ambassadeur / Buruburu',
              'ordered_stages': ['kencom'],
            },
          ],
        },
    ];

/// Pumps the sheet the same way the Home screen shows it: inside a modal
/// bottom sheet on a phone-sized surface. Assets are loaded through the real
/// async loop so the GTFS route summary can resolve.
Future<SettingsService> _pumpSheet(
  WidgetTester tester, {
  required StageModel stage,
  required Size size,
  String waitForRow = '',
  bool dark = false,
  LatLng? userLocation,
  VoidCallback? onNavigate,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final settings = SettingsService();
  late BuildContext hostContext;

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<AppStateProvider>(
          create: (_) => AppStateProvider(),
        ),
      ],
      child: MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        onGenerateRoute: (routeSettings) => MaterialPageRoute<void>(
          settings: routeSettings,
          builder: (_) => const Scaffold(body: SizedBox.shrink()),
        ),
        home: Builder(
          builder: (context) {
            hostContext = context;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ),
  );

  showModalBottomSheet<void>(
    context: hostContext,
    isScrollControlled: true,
    builder: (_) => StageDetailsSheet(
      stage: stage,
      userLocation: userLocation,
      onNavigate: onNavigate,
    ),
  );

  await tester.pump();
  // GTFS routes.json is a real asset read; let the real event loop run until
  // the requested row is built (or give up after a couple of seconds).
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (waitForRow.isNotEmpty &&
        find.byKey(ValueKey(waitForRow)).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return settings;
}

void main() {
  setUpAll(installFakeFirebase);

  setUp(() {
    StageRouteSummaries.overrideRoutesForTesting(_seedKencomRoutes());
  });

  tearDown(() {
    StageRouteSummaries.overrideRoutesForTesting(null);
  });

  testWidgets('360x640 light: header, walk chips, routes and actions fit',
      (tester) async {
    final stage = _stage('kencom');
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(360, 640),
      waitForRow: 'routeRow_34J',
      userLocation: LatLng(stage.lat + 0.002, stage.lng + 0.002),
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('stageDetailsSheet')), findsOneWidget);
    expect(find.byKey(const Key('stageDetailsDragHandle')), findsOneWidget);
    expect(find.text(stage.name), findsOneWidget);
    expect(find.text('Nairobi CBD'), findsOneWidget);
    expect(find.byKey(const Key('saveStageButton')), findsOneWidget);

    // Two quiet walk chips, both marked approximate with the shared "~".
    final distanceText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('walkDistanceChip')),
        matching: find.byType(Text),
      ),
    );
    final timeText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('walkTimeChip')),
        matching: find.byType(Text),
      ),
    );
    expect(distanceText.data, startsWith('~'));
    expect(timeText.data, startsWith('~'));

    // Five rows first, with the expand control for the rest.
    expect(find.text('Available routes'), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_58')), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_34J')), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_34B')), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_33UTW')), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_46Y')), findsOneWidget);
    expect(find.byKey(const ValueKey('routeRow_7C')), findsNothing);
    expect(find.text('Show all 7 routes'), findsOneWidget);

    // Footer actions are both inside the surface and stacked with a gap.
    final navigateRect =
        tester.getRect(find.byKey(const Key('stageNavigateButton')));
    final reportRect =
        tester.getRect(find.byKey(const Key('stageReportWaitButton')));
    expect(navigateRect.height, 48);
    expect(reportRect.height, 48);
    expect(navigateRect.bottom, lessThanOrEqualTo(reportRect.top));
    expect(reportRect.bottom, lessThanOrEqualTo(640));
    expect(navigateRect.left, 16);
    expect(navigateRect.width, 328);
  });

  testWidgets('412x915 dark: sheet and secondary text use dark tokens',
      (tester) async {
    final stage = _stage('kencom');
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(412, 915),
      waitForRow: 'routeRow_34J',
      dark: true,
      userLocation: LatLng(stage.lat + 0.002, stage.lng + 0.002),
    );

    expect(tester.takeException(), isNull);

    final sheet = tester.widget<Container>(
      find.byKey(const Key('stageDetailsSheet')),
    );
    final decoration = sheet.decoration! as BoxDecoration;
    expect(decoration.color, NaviColors.surfaceDark);
    expect(
      decoration.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(20)),
    );

    final roadText = tester.widget<Text>(find.text('Nairobi CBD'));
    expect(roadText.style!.color, NaviColors.textSecondaryDark);

    expect(find.byKey(const Key('stageNavigateButton')), findsOneWidget);
    expect(find.byKey(const Key('stageReportWaitButton')), findsOneWidget);
  });

  testWidgets('show all expands, selection highlights and hides details',
      (tester) async {
    final stage = _stage('kencom');
    // A tall surface so the whole scrollable body is built; the layout at the
    // required breakpoints is covered by the two tests above.
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(412, 1600),
      waitForRow: 'routeRow_34J',
    );

    await tester.tap(find.byKey(const Key('showAllRoutesButton')));
    await tester.pump();
    expect(find.text('Show fewer routes'), findsOneWidget);

    // Real headway wording, never a fabricated fallback.
    final frequency =
        tester.widget<Text>(find.byKey(const Key('frequencyLine')));
    expect(frequency.data, 'Usually every 5-15 min (estimate)');

    // A GTFS-only route (7C is not in the legacy route list) highlights and
    // hides the detail block because there is no route record to describe.
    await tester.tap(find.byKey(const ValueKey('routeRow_7C')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('routeRow_7C')),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('selectedRouteDetails')), findsNothing);

    // Selecting the legacy-backed 58 brings the detail block back. The route
    // records load asynchronously; once they land the sheet rebinds the picked
    // GTFS row, so wait for that instead of assuming a single pump is enough.
    await tester.tap(find.byKey(const ValueKey('routeRow_58')));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      if (find.byKey(const Key('selectedRouteDetails')).evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('routeRow_58')),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('selectedRouteDetails')), findsOneWidget);
    expect(find.textContaining('East Shuttle'), findsOneWidget);

    // The expanded tail row exists and sits inside the sheet range.
    final lastRow = tester.getRect(find.byKey(const ValueKey('routeRow_046P')));
    expect(lastRow.top, greaterThanOrEqualTo(0));
    expect(lastRow.bottom, lessThanOrEqualTo(1600));
    expect(tester.takeException(), isNull);
  });

  testWidgets('bookmark saves and removes the stage', (tester) async {
    final stage = _stage('kencom');
    final settings = await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(360, 640),
      waitForRow: 'routeRow_34J',
    );

    expect(settings.isStageSaved(stage.id), isFalse);
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);

    await tester.tap(find.byKey(const Key('saveStageButton')));
    await tester.pump();
    expect(settings.isStageSaved(stage.id), isTrue);
    expect(settings.savedStages.single.id, stage.id);
    expect(find.byIcon(Icons.bookmark), findsOneWidget);

    await tester.tap(find.byKey(const Key('saveStageButton')));
    await tester.pump();
    expect(settings.isStageSaved(stage.id), isFalse);
    expect(settings.savedStages, isEmpty);
  });

  testWidgets('legacy fallback: no frequency line, nothing invented',
      (tester) async {
    // Green Park has no GTFS rows and no headway data, only five seed routes.
    StageRouteSummaries.overrideRoutesForTesting(const []);
    final stage = _stage('green_park');
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(360, 640),
      waitForRow: 'routeRow_44',
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Available routes'), findsOneWidget);
    expect(find.byKey(const Key('frequencyLine')), findsNothing);
    expect(find.byKey(const Key('showAllRoutesButton')), findsNothing);

    // No location, so no walk estimate at all.
    expect(find.byKey(const Key('walkDistanceChip')), findsNothing);
    expect(find.byKey(const Key('walkTimeChip')), findsNothing);
  });

  testWidgets('Navigate and Report Wait keep their wiring', (tester) async {
    final stage = _stage('kencom');
    var navigated = false;
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(360, 640),
      waitForRow: 'routeRow_34J',
      onNavigate: () => navigated = true,
    );

    await tester.tap(find.byKey(const Key('stageNavigateButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(navigated, isTrue);
    expect(find.byKey(const Key('stageDetailsSheet')), findsNothing);

    // Re-open for the Report Wait path.
    navigated = false;
    await _pumpSheet(
      tester,
      stage: stage,
      size: const Size(360, 640),
      waitForRow: 'routeRow_34J',
      onNavigate: () => navigated = true,
    );
    await tester.tap(find.byKey(const Key('stageReportWaitButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(navigated, isFalse);
    expect(find.byKey(const Key('stageDetailsSheet')), findsNothing);
  });
}
