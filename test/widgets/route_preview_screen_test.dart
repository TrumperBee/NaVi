import 'package:flutter/material.dart' hide TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;
import 'package:navi_app/design/navi_marker_theme.dart';
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/fare_estimate.dart';
import 'package:navi_app/models/route_option.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/models/travel_mode.dart';
import 'package:navi_app/screens/route_preview_screen.dart';
import 'package:navi_app/services/stage_route_summary.dart';
import 'package:navi_app/widgets/pre_trip_card.dart' show PreTripExtras;
import 'package:navi_app/widgets/route_preview/route_preview_data.dart';
import 'package:navi_app/widgets/route_preview/route_preview_theme.dart';

const _origin = LatLng(-1.2800, 36.8100);
const _boarding = LatLng(-1.2833, 36.8167);
const _alight = LatLng(-1.2900, 36.8300);
const _destination = LatLng(-1.2950, 36.8400);

StageModel _stage(String id, String name) => StageModel(
      id: id,
      name: name,
      lat: -1.2850,
      lng: 36.8200,
      corridor: 'Jogoo Road',
      routes: const ['34', '58'],
    );

RouteSegment _walk(String label, LatLng from, LatLng to) => RouteSegment.walk(
      label: label,
      coordinates: [from, to],
      startPoint: from,
      endPoint: to,
    );

ActiveJourney _rideJourney() {
  final ride = RouteSegment.matatu(
    label: 'Matatu 34 to Utawala',
    coordinates: const [_boarding, _alight],
    routeNumber: '34',
    startPoint: _boarding,
    endPoint: _alight,
    fromStageId: 'makadara',
    toStageId: 'utawala',
  ).copyWith(
    fareEstimate: FareEstimate.matatu(
      amountKsh: 50,
      tier: FareTier.medium,
      timeOfDay: TimeOfDay.offPeak,
    ),
  );

  return ActiveJourney(segments: [
    _walk('Walk to Makadara Stage', _origin, _boarding),
    ride,
    _walk('Walk to Utawala', _alight, _destination),
  ]);
}

ActiveJourney _walkJourney() => ActiveJourney(segments: [
      _walk('Walk to Makadara Stage', _origin, _boarding),
    ]);

ActiveJourney _carJourney() => ActiveJourney(segments: [
      RouteSegment.car(
        label: 'Drive to Utawala',
        coordinates: const [_origin, _destination],
        startPoint: _origin,
        endPoint: _destination,
        distanceMeters: 4200,
        estimatedDuration: const Duration(minutes: 12),
      ),
    ]);

Map<TravelMode, RouteOption> _routeOptions(
    {TravelMode selected = TravelMode.matatu}) {
  return {
    for (final mode in TravelMode.values)
      mode: RouteOption(
        mode: mode,
        journey: mode == TravelMode.car ? _carJourney() : _rideJourney(),
      ),
  };
}

PathOption _option({
  required List<String> routeNumbers,
  required int totalTime,
  required double totalFare,
  required String description,
  int transferCount = 0,
  List<Edge> edges = const [],
  double totalDistance = 3200,
}) {
  final makadara = _stage('makadara', 'Makadara Stage');
  final utawala = _stage('utawala', 'Utawala');
  return PathOption(
    path: [
      Node(
        id: 'user',
        name: 'Current location',
        lat: _origin.latitude,
        lng: _origin.longitude,
        type: 'place',
      ),
      makadara,
      utawala,
    ],
    edges: edges,
    totalDistance: totalDistance,
    totalTime: totalTime,
    totalFare: totalFare,
    transferCount: transferCount,
    routeNumbers: routeNumbers,
    description: description,
  );
}

const _extras = PreTripExtras(
  headwayText: 'Matatus usually come every 5-15 min (estimate)',
  headsigns: {1: 'Utawala'},
  stopCounts: {1: 12},
);

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(body: child),
    );

RoutePreviewScreen _screen({
  required RoutePreviewMode mode,
  required ActiveJourney journey,
  required PathOption selectedPath,
  List<PathOption> pathOptions = const [],
  StageModel? stage,
  List<StageRouteSummary> stageRoutes = const [],
  PreTripExtras? extras = _extras,
  TravelMode selectedTravelMode = TravelMode.matatu,
  Map<TravelMode, RouteOption> routeOptions = const {},
  ValueChanged<TravelMode>? onTravelModeChanged,
  VoidCallback? onStartJourney,
  ValueChanged<PathOption>? onSelectOption,
}) {
  return RoutePreviewScreen(
    map: const ColoredBox(color: Color(0xFFEFEFEF)),
    mode: mode,
    journey: journey,
    selectedPath: selectedPath,
    pathOptions: pathOptions,
    stages: [
      _stage('makadara', 'Makadara Stage'),
      _stage('utawala', 'Utawala')
    ],
    extras: extras,
    stage: stage,
    stageRoutes: stageRoutes,
    destinationLabel: stage?.name ?? 'Utawala',
    selectedTravelMode: selectedTravelMode,
    routeOptions: routeOptions,
    onTravelModeChanged: onTravelModeChanged,
    onBack: () {},
    onStartJourney: onStartJourney ?? () {},
    onSelectOption: onSelectOption ?? (_) {},
    onRetry: () {},
    onFitRoute: () {},
  );
}

void main() {
  testWidgets('destination mode: real route data, no Other Routes, CTA visible',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var started = false;
    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: option,
      pathOptions: [option],
      onStartJourney: () => started = true,
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);

    // Chrome + sheet copy.
    expect(find.text('Route Details'), findsOneWidget);
    expect(find.byKey(const Key('previewRouteBadge')), findsOneWidget);
    expect(find.text('34'), findsOneWidget);
    expect(find.text('Makadara Stage → Utawala'), findsOneWidget);
    expect(find.text('via Jogoo Road'), findsOneWidget);
    expect(find.text('12 stops'), findsWidgets);
    expect(find.text('Board at Makadara Stage'), findsOneWidget);
    expect(find.text('1 transfer'), findsNothing);
    expect(find.textContaining('Makadara'), findsWidgets);

    // Only one route: the alternatives section never appears.
    expect(find.text('Other Routes'), findsNothing);
    expect(find.text('See all →'), findsNothing);
    expect(find.text('Routes from this stage'), findsNothing);

    // The CTA is fully on screen on a 360×640 phone.
    final cta = find.text('Start Journey');
    expect(cta, findsOneWidget);
    expect(tester.getBottomLeft(cta).dy, lessThanOrEqualTo(640));

    await tester.tap(cta);
    await tester.pump();
    expect(started, isTrue);
  });

  testWidgets(
      'destination mode: mode selector keeps the CTA visible at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );
    TravelMode? picked;

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: option,
      pathOptions: [
        option,
        _option(
          routeNumbers: const ['58'],
          totalTime: 2160,
          totalFare: 70,
          description: 'Makadara Stage → Utawala via 58',
        )
      ],
      routeOptions: _routeOptions(),
      onTravelModeChanged: (mode) => picked = mode,
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('travelModeSelector')), findsOneWidget);
    for (final mode in TravelMode.values) {
      expect(find.byKey(Key('travelModeChip_${mode.storageName}')),
          findsOneWidget);
    }

    // A clean 48 dp segmented control: the selected Matatu segment is emerald
    // with white text and carries its own time · distance summary.
    expect(
      tester.getSize(find.byKey(const Key('travelModeSelector'))).height,
      48,
    );
    final matatuChip = find.byKey(const Key('travelModeChip_matatu'));
    final selectedSegment = tester.widget<AnimatedContainer>(
      find.descendant(
        of: matatuChip,
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (selectedSegment.decoration! as BoxDecoration).color,
      RoutePreviewTheme.emerald,
    );
    final matatuLabel = tester.widget<Text>(
      find.descendant(of: matatuChip, matching: find.text('Matatu')),
    );
    expect(matatuLabel.style!.color, Colors.white);
    expect(
      find.descendant(
        of: matatuChip,
        matching: find.textContaining(' · '),
      ),
      findsOneWidget,
    );

    // The selector adds a row, but the primary action must still be on screen.
    final cta = find.byKey(const Key('startJourneyButton'));
    expect(cta, findsOneWidget);
    expect(tester.getBottomLeft(cta).dy, lessThanOrEqualTo(640));

    await tester.tap(find.byKey(const Key('travelModeChip_car')));
    await tester.pump();
    expect(picked, TravelMode.car);
  });

  testWidgets('destination mode: an approximate walk shows the small note',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage  Utawala',
    );
    final journey = ActiveJourney(segments: [
      RouteSegment.walk(
        label: 'Walk to Makadara Stage',
        coordinates: const [_origin, _boarding],
        startPoint: _origin,
        endPoint: _boarding,
        approximate: true,
      ),
      RouteSegment.matatu(
        label: 'Ride Route 34 to Utawala',
        coordinates: const [_boarding, _alight],
        routeNumber: '34',
        startPoint: _boarding,
        endPoint: _alight,
        fromStageId: 'makadara',
        toStageId: 'utawala',
      ),
    ]);

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: journey,
      selectedPath: option,
      pathOptions: [option],
    )));
    await tester.pump();

    expect(find.text('Approximate route'), findsOneWidget);
    expect(find.byKey(const Key('approximateRouteNote')), findsOneWidget);
  });

  testWidgets('destination mode: alternative routes switch the preview',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    PathOption? selected;
    final primary = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );
    final alternative = _option(
      routeNumbers: const ['58'],
      totalTime: 2160,
      totalFare: 70,
      description: 'Makadara Stage → Utawala via 58',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: primary,
      pathOptions: [primary, alternative],
      onSelectOption: (option) => selected = option,
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);

    // The CTA is fully on screen on a 412×915 phone too.
    final cta = find.text('Start Journey');
    expect(cta, findsOneWidget);
    expect(tester.getBottomLeft(cta).dy, lessThanOrEqualTo(915));

    // Expand the sheet to its 90% maximum; on a 412×915 screen the whole
    // alternatives section then fits without further scrolling.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Other Routes'), findsOneWidget);
    expect(find.text('See all →'), findsOneWidget);
    expect(find.byKey(const ValueKey('alternativeBadge_58')), findsOneWidget);
    expect(find.text('≈ 36 min'), findsOneWidget);
    expect(find.text('KSh 70'), findsOneWidget);

    await tester.tap(find.text('≈ 36 min'));
    await tester.pump();
    expect(identical(selected, alternative), isTrue);
  });

  testWidgets('destination mode: Car hides matatu alternatives and fare',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final primary = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );
    final alternative = _option(
      routeNumbers: const ['58'],
      totalTime: 2160,
      totalFare: 70,
      description: 'Makadara Stage → Utawala via 58',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _carJourney(),
      selectedPath: primary,
      pathOptions: [primary, alternative],
      selectedTravelMode: TravelMode.car,
      routeOptions: _routeOptions(selected: TravelMode.car),
      onTravelModeChanged: (_) {},
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Car'), findsWidgets);
    expect(find.text('Drive to Utawala'), findsWidgets);
    expect(find.byKey(const Key('previewStatusLine')), findsNothing);
    expect(find.text('Other Routes'), findsNothing);
    expect(find.textContaining('KSh'), findsNothing);
  });

  testWidgets('stage mode: walk to the stage and list its routes',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final stage = _stage('makadara', 'Makadara Stage');
    final journey = _walkJourney();
    final walkMinutes = (journey.walkDuration.inSeconds / 60).round();
    final banner = 'About $walkMinutes min to reach this stage.';
    final option = _option(
      routeNumbers: const ['walk'],
      totalTime: 780,
      totalFare: 0,
      description: 'Walk to Makadara Stage',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.stage,
      journey: journey,
      selectedPath: option,
      stage: stage,
      stageRoutes: const [
        StageRouteSummary(
          routeNumber: '58',
          headsign: 'Buruburu',
          headwayText: 'Usually every 5-15 min (estimate)',
        ),
        StageRouteSummary(
          routeNumber: '34',
          headsign: 'Utawala',
          headwayText: '',
        ),
      ],
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);

    expect(find.text('Walk'), findsWidgets);
    expect(find.text('Walk to Makadara Stage'), findsWidgets);
    expect(find.text(banner), findsOneWidget);
    // The full two-line banner must not overflow on a 360dp screen.
    expect(tester.takeException(), isNull);
    expect(find.text('Start Journey'), findsOneWidget);

    // No ride metric and no destination-mode alternatives.
    expect(find.text('Other Routes'), findsNothing);
    expect(find.textContaining('Board at'), findsNothing);
    expect(find.textContaining('stops'), findsNothing);

    // The upward drag expands the draggable sheet; jump the list itself to the
    // end so the assertion checks the scroll padding, not the sheet gesture.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    final scrollState =
        tester.state<ScrollableState>(find.byType(Scrollable).first);
    scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Routes from this stage'), findsOneWidget);
    expect(find.byKey(const ValueKey('stageRouteCard_58')), findsOneWidget);
    expect(find.text('→ Buruburu'), findsOneWidget);
    expect(find.text('Usually every 5-15 min (estimate)'), findsOneWidget);
    // One route lacks headway data, but the stage itself has data, so the
    // missing-output note must not appear.
    expect(find.text(StageRouteSummaries.noFrequencyText), findsNothing);

    // The last card still has the full system inset + 24dp scroll padding
    // below it, so neither the rounded sheet edge nor the gesture bar clips it.
    final lastCard = find.byKey(const Key('stageRouteCard_34'));
    expect(lastCard, findsOneWidget);
    expect(
      tester.getBottomRight(lastCard).dy,
      lessThanOrEqualTo(640 - 24 + 1),
    );
  });

  testWidgets(
      'stage mode: a stage without frequency shows one note, not per card',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['walk'],
      totalTime: 780,
      totalFare: 0,
      description: 'Walk to Makadara Stage',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.stage,
      journey: _walkJourney(),
      selectedPath: option,
      stage: _stage('makadara', 'Makadara Stage'),
      stageRoutes: const [
        StageRouteSummary(
          routeNumber: '58',
          headsign: 'Buruburu',
          headwayText: '',
        ),
        StageRouteSummary(
          routeNumber: '34',
          headsign: 'Utawala',
          headwayText: '',
        ),
      ],
    )));
    await tester.pump();

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    final scrollState =
        tester.state<ScrollableState>(find.byType(Scrollable).first);
    scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('stageFrequencyMissing')), findsOneWidget);
    expect(find.text(StageRouteSummaries.noFrequencyText), findsOneWidget);
    expect(find.textContaining('Usually every'), findsNothing);
    expect(find.textContaining('right now'), findsNothing);
  });

  testWidgets('route preview publishes ambient brightness to marker chips',
      (tester) async {
    addTearDown(() => NaviMarkerTheme.isDark = false);
    final option = _option(
      routeNumbers: const ['walk'],
      totalTime: 780,
      totalFare: 0,
      description: 'Walk to Makadara Stage',
    );

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: Scaffold(
        body: _screen(
          mode: RoutePreviewMode.stage,
          journey: _walkJourney(),
          selectedPath: option,
          stage: _stage('makadara', 'Makadara Stage'),
        ),
      ),
    ));
    await tester.pump();

    expect(NaviMarkerTheme.isDark, isTrue);
    expect(NaviMarkerTheme.chipBackground, const Color(0xFF2B3037));
  });

  testWidgets(
      '360x640 light: header, four metrics and pinned CTA need no scrolling',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: option,
      pathOptions: [option],
      routeOptions: _routeOptions(),
      onTravelModeChanged: (_) {},
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);

    // Header: yellow route badge, boarding → destination, one real status line.
    expect(find.byKey(const Key('previewRouteBadge')), findsOneWidget);
    expect(find.text('Board at Makadara Stage'), findsOneWidget);
    expect(find.text('Makadara Stage → Utawala'), findsOneWidget);

    // Four headline metrics: time, fare (Matatu only), transfers, walk.
    for (final kind in [
      'time',
      'fare',
      'transfers',
      'walk',
    ]) {
      expect(find.byKey(Key('keyMetric_$kind')), findsOneWidget);
    }
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('Fare'), findsOneWidget);
    expect(find.text('Transfers'), findsOneWidget);
    final timeValue =
        tester.widget<Text>(find.byKey(const Key('keyMetric_time')));
    expect(timeValue.style!.fontSize, 24);
    expect(timeValue.data, contains('min'));
    final transferValue =
        tester.widget<Text>(find.byKey(const Key('keyMetric_transfers')));
    expect(transferValue.data, '0');
    final walkValue =
        tester.widget<Text>(find.byKey(const Key('keyMetric_walk')));
    expect(walkValue.data, contains('m'));

    // Metrics and the primary action are both inside the 640 dp viewport.
    final timeRect = tester.getRect(find.byKey(const Key('keyMetric_time')));
    expect(timeRect.top, greaterThanOrEqualTo(0));
    expect(timeRect.bottom, lessThanOrEqualTo(640));
    final walkRect = tester.getRect(find.byKey(const Key('keyMetric_walk')));
    expect(walkRect.top, greaterThanOrEqualTo(0));
    expect(walkRect.bottom, lessThanOrEqualTo(640));

    final cta = find.byKey(const Key('startJourneyButton'));
    final ctaRect = tester.getRect(cta);
    expect(ctaRect.top, greaterThan(0));
    expect(ctaRect.bottom, lessThanOrEqualTo(640));
    expect(ctaRect.width, closeTo(320, 1));
    // It is pinned in the footer, outside the scrolling list.
    expect(find.byKey(const Key('routePreviewFooter')), findsOneWidget);
    expect(
      find.ancestor(of: cta, matching: find.byType(ListView)),
      findsNothing,
    );

    // Scrolling the body never moves the Start Journey button.
    final before = tester.getRect(cta);
    await tester.drag(find.byType(ListView).last, const Offset(0, -240));
    await tester.pump();
    expect(tester.getRect(cta), before);
  });

  testWidgets('sheet compacts to a height that still shows metrics and CTA',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: option,
      pathOptions: [option],
      routeOptions: _routeOptions(),
      onTravelModeChanged: (_) {},
    )));
    await tester.pump();

    // Drag the sheet down to its compact resting height.
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, 220),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const Key('routePreviewSheet'))).height,
      lessThanOrEqualTo(360),
    );
    final metric = find.byKey(const Key('keyMetric_time'));
    expect(metric, findsOneWidget);
    expect(tester.getRect(metric).bottom, lessThanOrEqualTo(640));
    final cta = find.byKey(const Key('startJourneyButton'));
    expect(cta, findsOneWidget);
    expect(tester.getRect(cta).bottom, lessThanOrEqualTo(640));

    // The sheet still expands again to reveal the rest of the journey.
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('routePreviewSheet'))).height,
      greaterThan(360),
    );
  });

  testWidgets('journey overview expands the real intermediate stops',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );

    await tester.pumpWidget(_wrap(_screen(
      mode: RoutePreviewMode.destination,
      journey: _rideJourney(),
      selectedPath: option,
      pathOptions: [option],
      extras: const PreTripExtras(
        headsigns: {1: 'Utawala'},
        stopCounts: {1: 2},
        stopNames: {
          1: ['Jogoo Road', 'Donholm']
        },
      ),
    )));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('journeyTimeline')), findsOneWidget);
    expect(find.text('Walk to Makadara Stage'), findsWidgets);
    expect(find.text('Board Route 34'), findsOneWidget);
    expect(find.text('2 stops'), findsWidgets);

    final toggle = find.byKey(const ValueKey('journeyStopsToggle_2'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();

    expect(find.text('Show stops'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('Hide stops'), findsOneWidget);
    expect(find.text('Jogoo Road'), findsOneWidget);
    expect(find.text('Donholm'), findsOneWidget);
  });

  test('sheet extents keep a map strip above the sheet and room for the CTA',
      () {
    const phone = Size(360, 640);
    final compact = RoutePreviewScreen.compactExtentFor(phone);
    final initial = RoutePreviewScreen.initialExtentFor(
      phone,
      showTravelModeSelector: true,
    );
    final expanded = RoutePreviewScreen.initialExtentFor(phone);

    expect(compact * phone.height, greaterThanOrEqualTo(340));
    expect(initial, greaterThanOrEqualTo(compact));
    expect(expanded, lessThanOrEqualTo(RoutePreviewScreen.maxExtent));
    // The open sheet never covers the whole map: at least ~100 dp stays above.
    expect(initial * phone.height, lessThanOrEqualTo(phone.height - 120));
  });

  test('journey overview is ordered walk → board → stops → get off → walk', () {
    final option = _option(
      routeNumbers: const ['34'],
      totalTime: 1740,
      totalFare: 60,
      description: 'Makadara Stage → Utawala',
    );

    final data = RoutePreviewData.fromJourney(
      journey: _rideJourney(),
      stages: [
        _stage('makadara', 'Makadara Stage'),
        _stage('utawala', 'Utawala'),
      ],
      destinationLabel: 'Utawala',
      selectedPath: option,
      extras: const PreTripExtras(
        headsigns: {1: 'Utawala'},
        stopCounts: {1: 12},
        stopNames: {
          1: ['Jogoo Road', 'Donholm']
        },
      ),
    );

    expect(
      data.steps.map((step) => step.kind),
      [
        RoutePreviewStepKind.walk,
        RoutePreviewStepKind.board,
        RoutePreviewStepKind.stops,
        RoutePreviewStepKind.alight,
        RoutePreviewStepKind.walk,
      ],
    );
    expect(data.steps.map((step) => step.title), [
      'Walk to Makadara Stage',
      'Board Route 34',
      '12 stops',
      'Get off at Utawala',
      'Walk to Utawala',
    ]);
    expect(data.steps[1].detail, 'towards Utawala');
    expect(data.steps[2].canExpand, isTrue);
    expect(data.steps[2].stops, ['Jogoo Road', 'Donholm']);
    expect(data.statusLine, 'Board at Makadara Stage');

    // Fare is present only for a Matatu ride; transfers and walk always are.
    expect(
      data.keyMetrics.map((metric) => metric.kind),
      [
        RoutePreviewKeyMetricKind.time,
        RoutePreviewKeyMetricKind.fare,
        RoutePreviewKeyMetricKind.transfers,
        RoutePreviewKeyMetricKind.walk,
      ],
    );
    expect(data.transferCount, 0);
    expect(data.walkDistanceMeters, greaterThan(0));
  });

  test('other route rows carry time, transfers and the real walk distance', () {
    final makadara = _stage('makadara', 'Makadara Stage');
    final utawala = _stage('utawala', 'Utawala');
    final option = _option(
      routeNumbers: const ['58'],
      totalTime: 2160,
      totalFare: 70,
      description: 'Makadara Stage → Utawala via 58',
      transferCount: 1,
      totalDistance: 3250,
      edges: [
        Edge(
          id: 'walk-to-makadara',
          from: makadara,
          to: makadara,
          distance: 450,
          routeNumbers: const ['walk'],
          averageTime: 320,
          baseFare: 0,
          trafficLevel: 'low',
          lastUpdated: DateTime(2026, 1, 1),
        ),
        Edge(
          id: 'makadara-utawala',
          from: makadara,
          to: utawala,
          distance: 2800,
          routeNumbers: const ['58'],
          averageTime: 1800,
          baseFare: 70,
          trafficLevel: 'medium',
          lastUpdated: DateTime(2026, 1, 1),
        ),
      ],
    );

    final alternative = RoutePreviewAlternative.from(
      option,
      destinationLabel: 'Utawala',
    );

    expect(alternative.routeNumber, '58');
    expect(alternative.routeLabel, 'Route 58');
    expect(alternative.title, 'Makadara Stage → Utawala');
    expect(alternative.timeLabel, '≈ 36 min');
    expect(alternative.transfers, 1);
    expect(alternative.walkingDistanceLabel, '450 m');
    expect(alternative.fareLabel, 'KSh 70');
  });
}
