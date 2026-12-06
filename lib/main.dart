import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'screens/home_screen.dart' as home_screen;
import 'screens/main_map_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/destination_search_screen.dart';
import 'screens/submit_wait_screen.dart';
import 'screens/analytics_dashboard.dart';
import 'screens/profile_screen.dart';

import 'providers/app_state_provider.dart';
import 'services/settings_service.dart';
import 'providers/navigation_provider.dart';
import 'providers/journey_provider.dart';
import 'viewmodels/search_viewmodel.dart';
import 'viewmodels/active_journey_viewmodel.dart';

import 'core/constants.dart';
import 'core/theme.dart';
import 'services/database/local_storage_service.dart';
import 'services/gtfs_import_service.dart';
import 'services/places_import_service.dart';
import 'services/transit_graph.dart';
import 'services/unified_search_index.dart';
import 'services/mapbox_config.dart';
import 'widgets/mapbox_token_debug_banner.dart';

import 'models/transport_models.dart';
import 'features/settings/settings_screen.dart';
import 'features/community/providers/community_provider.dart';
import 'features/community/screens/community_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MapboxConfig.logMissingTokenIfNeeded();

  try {
    await Firebase.initializeApp();
    print('Firebase initialized successfully');
  } catch (e) {
    print('Error initializing Firebase: $e');
  }

  await LocalStorageService().init();

  // One-time GTFS bundle import into the app's Hive cache (stages + routes).
  // Cheap on first run, a no-op after, and it guarantees fresh installs boot
  // straight onto the real 2,770+ stop universe.
  try {
    await GtfsImportService.loadBundledGtfsData();
  } catch (e, st) {
    print('GTFS import failed: $e\n$st');
  }

  // One-time transit graph over the same bundle: a node per stage and a ride
  // edge per consecutive pair in each route direction's ordered stops, plus
  // short walking transfers. Built here so later planner work can query it
  // instead of rebuilding per request. Pure Dart; the raw lists are decoded
  // because route records keep stage names, while the graph needs stage ids.
  try {
    final stopwatch = Stopwatch()..start();
    final stagesJson = jsonDecode(
      await rootBundle.loadString(GtfsImportService.stagesAsset),
    ) as List<dynamic>;
    final routesJson = jsonDecode(
      await rootBundle.loadString(GtfsImportService.routesAsset),
    ) as List<dynamic>;
    final graph = TransitGraph.build(
      stagesJson: stagesJson,
      routesJson: routesJson,
      logBuild: false,
    );
    TransitGraph.install(graph);
    stopwatch.stop();
    print('[GRAPH] ${graph.stageCount} stages, '
        '${graph.directionCount} route directions, '
        '${graph.rideEdgeCount} ride edges, '
        '${graph.transferPairCount} transfer pairs '
        'in ${stopwatch.elapsedMilliseconds} ms');
  } catch (e, st) {
    print('Transit graph build failed: $e\n$st');
  }

  // Bulk OpenStreetMap places sit behind the curated seed in PlaceRegistry, so
  // local search can resolve the thousands of named places the seed cannot
  // cover. One asset read + decode; failures leave the seed-only registry live.
  try {
    final stopwatch = Stopwatch()..start();
    final imported = await PlacesImportService.loadBundledPlaces();
    stopwatch.stop();
    print('[PLACES] registered $imported OSM places '
        'in ${stopwatch.elapsedMilliseconds} ms');
  } catch (e, st) {
    print('OSM place import failed: $e\n$st');
  }

  // One unified fuzzy index over places + stages (and their aliases). Built
  // once here so every keystroke in either search screen reuses it.
  try {
    final stopwatch = Stopwatch()..start();
    UnifiedSearchIndex.rebuild();
    stopwatch.stop();
    print('[SEARCH] indexed ${UnifiedSearchIndex.entryCount} places + stages '
        'in ${stopwatch.elapsedMilliseconds} ms');
  } catch (e, st) {
    print('Unified search index build failed: $e\n$st');
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppStateProvider()),
        ChangeNotifierProvider(create: (_) {
          final service = SettingsService();
          service.load();
          return service;
        }),
        ChangeNotifierProvider(create: (_) => NavigationProvider()),
        ChangeNotifierProvider(create: (_) {
          final provider = JourneyProvider();
          provider.loadPreferences();
          return provider;
        }),
        ChangeNotifierProvider(create: (_) => CommunityProvider()),
        ChangeNotifierProvider(create: (_) => SearchViewModel()),
      ],
      child: Selector<SettingsService, bool>(
        selector: (_, settings) => settings.isDarkTheme,
        builder: (context, isDarkTheme, child) {
          return MaterialApp(
            title: AppConstants.appName,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: isDarkTheme ? ThemeMode.dark : ThemeMode.light,
            debugShowCheckedModeBanner: false,
            builder: (context, child) {
              return MapboxTokenDebugBanner(
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: const _AuthGate(),
            routes: {
              '/search': (context) => const DestinationSearchScreen(),
              '/submit': (context) {
                final args = ModalRoute.of(context)?.settings.arguments;
                if (args is StageModel) {
                  return SubmitWaitScreen(initialStage: args);
                }
                return const SubmitWaitScreen();
              },
              '/settings': (context) => const SettingsScreen(),
              '/profile': (context) => const ProfileScreen(),
              '/analytics': (context) => const AnalyticsDashboard(),
              '/community': (context) => const CommunityScreen(),
              '/map': (context) => const MainMapScreen(),
            },
          );
        },
      ),
    );
  }
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  late final Stream<User?> _authStream;

  @override
  void initState() {
    super.initState();
    _authStream = FirebaseAuth.instance.authStateChanges();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _authStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _LoadingScreen();
        }
        if (snapshot.hasData && snapshot.data != null) {
          return const home_screen.HomeScreen();
        }
        return const AuthScreen();
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppConstants.nairobiGreen,
              Color(0xFF00B36B),
            ],
          ),
        ),
        child: const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
              SizedBox(height: 16),
              Text(
                'Loading NaVi...',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
