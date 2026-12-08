import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:navi_app/data/seed_data.dart';
import 'package:navi_app/features/journey/models/journey_models.dart';
import 'package:navi_app/features/settings/settings_screen.dart';
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/app_settings.dart';
import 'package:navi_app/models/journey_record.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/models/travel_mode.dart';
import 'package:navi_app/screens/analytics_dashboard.dart';
import 'package:navi_app/screens/journeys_screen.dart';
import 'package:navi_app/screens/navigation_overlay.dart';
import 'package:navi_app/screens/profile_screen.dart';
import 'package:navi_app/screens/route_preview_screen.dart';
import 'package:navi_app/screens/saved_places_screen.dart';
import 'package:navi_app/screens/stage_details_sheet.dart';
import 'package:navi_app/services/geocoding_service.dart';
import 'package:navi_app/services/settings_service.dart';
import 'package:navi_app/viewmodels/search_viewmodel.dart';
import 'package:navi_app/widgets/home/home_bottom_nav.dart';
import 'package:navi_app/widgets/home/home_header_panel.dart';
import 'package:navi_app/widgets/home/home_map_controls.dart';
import 'package:navi_app/widgets/home/nearby_stages_sheet.dart';
import 'package:navi_app/widgets/nearby_stages_list.dart' show NearbyStageEntry;
import 'package:navi_app/widgets/route_preview/route_preview_data.dart'
    show RoutePreviewMode;
import 'package:navi_app/widgets/search_overlay.dart';

import 'fake_firebase.dart';

const _origin = LatLng(-1.2800, 36.8100);
const _boarding = LatLng(-1.2833, 36.8167);
const _alight = LatLng(-1.2900, 36.8300);
const _destination = LatLng(-1.2950, 36.8400);

ActiveJourney _rideJourney() => ActiveJourney(segments: [
      RouteSegment.walk(
        label: 'Walk to stage',
        coordinates: const [_origin, _boarding],
        startPoint: _origin,
        endPoint: _boarding,
      ),
      RouteSegment.matatu(
        label: 'Ride Route 34',
        coordinates: const [_boarding, _alight],
        routeNumber: '34',
        fromStageId: 'makadara',
        toStageId: 'utawala',
        startPoint: _boarding,
        endPoint: _alight,
      ),
      RouteSegment.walk(
        label: 'Walk to destination',
        coordinates: const [_alight, _destination],
        startPoint: _alight,
        endPoint: _destination,
      ),
    ]);

PathOption _pathOption() {
  final boarding = StageModel(
    id: 'makadara',
    name: 'Makadara Stage',
    lat: _boarding.latitude,
    lng: _boarding.longitude,
    corridor: 'Jogoo Road',
    routes: const ['34'],
  );
  final alightStage = StageModel(
    id: 'utawala',
    name: 'Utawala',
    lat: _alight.latitude,
    lng: _alight.longitude,
    corridor: 'Jogoo Road',
    routes: const ['34'],
  );
  return PathOption(
    path: [
      Node(
        id: 'user',
        name: 'Current location',
        lat: _origin.latitude,
        lng: _origin.longitude,
        type: 'place',
      ),
      boarding,
      alightStage,
    ],
    edges: const [],
    totalDistance: 3200,
    totalTime: 1740,
    totalFare: 60,
    transferCount: 0,
    routeNumbers: const ['34'],
    description: 'Makadara Stage → Utawala',
  );
}

TravelMode _noop(TravelMode mode) => mode;

void main() {
  setUpAll(installFakeFirebase);

  testWidgets('open stage → Stage Details → Navigate starts the trip',
      (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final stage = SeedData.getStages().first;
    StageModel? opened;
    var navigated = false;

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>(
        create: (_) => SettingsService(),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Stack(
                children: [
                  Positioned.fill(
                    child: NearbyStagesSheet(
                      initialSize: 0.4,
                      minSize: 0.3,
                      maxSize: 0.85,
                      status: NearbyStagesStatus.ready,
                      entries: [
                        NearbyStageEntry(stage: stage, distanceMeters: 120),
                      ],
                      distanceUnit: DistanceUnit.km,
                      onStageTap: (s) {
                        opened = s;
                        showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => StageDetailsSheet(
                            stage: s,
                            onNavigate: () => navigated = true,
                          ),
                        );
                      },
                      onEnableLocation: () {},
                      onOpenSettings: () {},
                      permanentlyDenied: false,
                      onRetry: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The nearby list exposes the stage as a tappable row.
    await tester.tap(find.text(stage.name).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(opened?.id, stage.id);
    expect(find.byType(StageDetailsSheet), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('Report Wait'), findsOneWidget);

    await tester.tap(find.text('Navigate'));
    await tester.pump();
    expect(navigated, isTrue);
  });

  testWidgets('Route Preview Start Journey fires the start callback',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var started = false;
    final option = _pathOption();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoutePreviewScreen(
            map: const ColoredBox(color: Color(0xFFEFEFEF)),
            mode: RoutePreviewMode.destination,
            journey: _rideJourney(),
            selectedPath: option,
            pathOptions: [option],
            stages: const [],
            destinationLabel: 'Utawala',
            selectedTravelMode: TravelMode.matatu,
            onTravelModeChanged: _noop,
            onBack: () {},
            onStartJourney: () => started = true,
            onSelectOption: (_) {},
            onRetry: () {},
            onFitRoute: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    final cta = find.byKey(const Key('startJourneyButton'));
    expect(cta, findsOneWidget);
    await tester.tap(cta);
    await tester.pump();
    expect(started, isTrue);
  });

  testWidgets('Active Navigation: voice toggle and End Journey confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var voiceEnabled = true;
    var ended = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NavigationOverlay(
              map: const ColoredBox(color: Colors.grey),
              journey: _rideJourney(),
              voiceGuidanceEnabled: voiceEnabled,
              onToggleVoiceGuidance: (value) =>
                  setState(() => voiceEnabled = value),
              onEndTrip: () => ended = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Mute voice guidance'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute voice guidance'));
    await tester.pump();
    expect(voiceEnabled, isFalse);
    expect(find.byTooltip('Turn on voice'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'End Journey'));
    await tester.pump();
    expect(find.text('End this journey?'), findsOneWidget);

    // "Keep going" leaves the trip running.
    await tester.tap(find.text('Keep going'));
    await tester.pump();
    expect(ended, isFalse);

    await tester.tap(find.widgetWithText(FilledButton, 'End Journey'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'End Journey').last);
    await tester.pump();
    expect(ended, isTrue);
  });

  testWidgets('bottom navigation is Home / Journeys / Saved and can switch',
      (tester) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: HomeBottomNav(
            selectedIndex: 0,
            onSelected: (index) => selected = index,
          ),
        ),
      ),
    );

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Journeys'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('History'), findsNothing);
    expect(find.text('Settings'), findsNothing);

    await tester.tap(find.text('Journeys'));
    expect(selected, 1);

    await tester.tap(find.text('Saved'));
    expect(selected, 2);
  });

  testWidgets('Settings screen opens and a preference toggle persists',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();
    await settings.load();
    final before = settings.avoidBusyJunctions;

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: MaterialApp(
          routes: {'/settings': (_) => const SettingsScreen()},
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.pushNamed(context, '/settings'),
                child: const Text('open settings'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open settings'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Avoid busy junctions'), findsOneWidget);

    await tester
        .tap(find.widgetWithText(SwitchListTile, 'Avoid busy junctions'));
    await tester.pump();

    expect(settings.avoidBusyJunctions, !before);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('navi.settings.avoid_busy_junctions'),
        settings.avoidBusyJunctions);
  });

  testWidgets('Journeys screen shows an empty state, then completed trips',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();
    await settings.load();

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: MaterialApp(home: JourneysScreen(onBack: () {})),
      ),
    );

    expect(find.byKey(const Key('journeysEmptyState')), findsOneWidget);
    expect(find.text(JourneysScreen.emptyMessage), findsOneWidget);

    await settings.addJourneyRecord(
      JourneyRecord(
        date: DateTime(2026, 12, 1, 9, 30),
        originLabel: 'CBD',
        destinationLabel: 'Utawala',
        distanceKm: 6.4,
        fareKsh: 60,
        durationMinutes: 25,
        stageNames: const ['Makadara'],
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('journeysEmptyState')), findsNothing);
    expect(find.text('Utawala'), findsOneWidget);
    expect(find.text('KSh 60'), findsOneWidget);
    expect(find.textContaining('From CBD'), findsOneWidget);
  });

  testWidgets('Saved screen lists saved slots and reports the tapped place',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();
    await settings.load();
    settings.setSavedPlace(
      SavedPlaceKind.home,
      const SavedPlace(lat: -1.28, lng: 36.81, label: 'Chiromo Road'),
    );

    SavedDestination? tapped;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: MaterialApp(
          home: SavedPlacesScreen(
            onBack: () {},
            onDestinationTap: (destination) => tapped = destination,
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('savedSlot_home')), findsOneWidget);
    expect(find.text('Chiromo Road'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('savedSlot_work_empty')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('savedSlot_home')));
    await tester.pump();

    expect(tapped?.label, 'Chiromo Road');
    expect(tapped?.type, SavedDestinationType.home);
  });

  testWidgets('Home header has separate Profile and Settings icons',
      (tester) async {
    var profileTapped = false;
    var settingsTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeHeaderPanel(
            userInitial: 'V',
            onAvatarTap: () => profileTapped = true,
            onSettingsTap: () => settingsTapped = true,
            onSearchTap: () {},
            onLocateTap: () {},
            onSeeAllQuickGo: () {},
            destinations: const [],
            onDestinationTap: (_) {},
            onDestinationLongPress: (_) {},
            onSetDestination: (_) {},
            onSavedTap: () {},
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('homeProfileButton')), findsOneWidget);
    expect(find.byKey(const Key('homeSettingsButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('homeProfileButton')));
    await tester.tap(find.byKey(const Key('homeSettingsButton')));

    expect(profileTapped, isTrue);
    expect(settingsTapped, isTrue);
  });

  testWidgets('Route Preview disables Start Journey and says why',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var started = false;
    final option = _pathOption();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoutePreviewScreen(
            map: const ColoredBox(color: Color(0xFFEFEFEF)),
            mode: RoutePreviewMode.destination,
            journey: _rideJourney(),
            selectedPath: option,
            pathOptions: [option],
            stages: const [],
            destinationLabel: 'Utawala',
            selectedTravelMode: TravelMode.matatu,
            onTravelModeChanged: _noop,
            onBack: () {},
            onStartJourney: () => started = true,
            canStartJourney: false,
            startBlockedReason: 'Waiting for your location…',
            onSelectOption: (_) {},
            onRetry: () {},
            onFitRoute: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    final cta = find.byKey(const Key('startJourneyButton'));
    expect(cta, findsOneWidget);
    expect(tester.widget<FilledButton>(cta).onPressed, isNull);
    expect(find.byKey(const Key('startBlockedReason')), findsOneWidget);
    expect(find.text('Waiting for your location…'), findsOneWidget);

    await tester.tap(cta);
    await tester.pump();
    expect(started, isFalse);
  });

  testWidgets('Re-center is visibly disabled until a GPS fix arrives',
      (tester) async {
    var recentered = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeMapControls(
            satellite: false,
            onToggleLayers: () {},
            onZoomIn: () {},
            onZoomOut: () {},
            onRecenter: () => recentered = true,
            canRecenter: false,
          ),
        ),
      ),
    );

    final button = find.byTooltip('Waiting for your location…');
    expect(button, findsOneWidget);
    expect(find.byTooltip('Re-centre on my location'), findsNothing);

    await tester.tap(button);
    await tester.pump();
    expect(recentered, isFalse);
  });

  testWidgets('Search overlay offers suggestions while the query is empty',
      (tester) async {
    final viewModel = SearchViewModel(
      geocodingService: _EmptyGeocodingService(),
      debounceMs: 1,
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<SearchViewModel>.value(
        value: viewModel,
        child: MaterialApp(
          home: Scaffold(
            body: SearchOverlay(
              isTransportMode: true,
              onSelectDestination: (label, point, {preferredMode}) {},
              onClose: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('searchSuggestions')), findsOneWidget);
    for (final suggestion in SearchOverlay.popularSuggestions) {
      expect(
          find.byKey(ValueKey('searchSuggestion_$suggestion')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('searchSuggestion_CBD')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('searchSuggestions')), findsNothing);
    expect(viewModel.searchQuery, 'CBD');
  });

  testWidgets(
      'Profile never shows a hardcoded identity and names the '
      'WhatsApp hand-off', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService();
    await settings.load();

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );

    // The developer credit card still names the developer; the signed-in
    // header must not.
    expect(find.text('NaVi User'), findsOneWidget);
    expect(find.text('Beta Tester'), findsNothing);
    expect(find.text('Suggest a stage on WhatsApp'), findsOneWidget);
  });

  testWidgets('Analytics shows an honest empty state, not sample figures',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AnalyticsDashboard()));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('analyticsEmptyState')), findsOneWidget);
    expect(find.textContaining('KSh 4,520'), findsNothing);
    expect(find.textContaining('KSh 65'), findsNothing);
  });

  testWidgets('System back during a live trip asks End Journey first',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var ended = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NavigationOverlay(
            map: const ColoredBox(color: Colors.grey),
            journey: _rideJourney(),
            voiceGuidanceEnabled: true,
            onToggleVoiceGuidance: (_) {},
            onEndTrip: () => ended = true,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('End this journey?'), findsOneWidget);
    expect(ended, isFalse);

    await tester.tap(find.text('Keep going'));
    await tester.pump();
    expect(ended, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'End Journey').last);
    await tester.pump();
    expect(ended, isTrue);
  });
}

/// A geocoding service that never performs a network request: suggestion taps
/// run the local index and then settle quietly.
class _EmptyGeocodingService extends GeocodingService {
  @override
  Future<List<GeocodingResult>> geocodeMultiple(
    String query, {
    int limit = 5,
    LatLng? proximity,
  }) async =>
      <GeocodingResult>[];
}
