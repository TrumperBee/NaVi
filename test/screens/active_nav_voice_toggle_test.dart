import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navi_app/models/active_journey.dart';
import 'package:navi_app/models/route_segment.dart';
import 'package:navi_app/screens/navigation_overlay.dart';
import 'package:provider/provider.dart';

class _VoiceSettings extends ChangeNotifier {
  bool voiceGuidanceEnabled = true;
  void setVoiceGuidanceEnabled(bool value) {
    if (voiceGuidanceEnabled == value) return;
    voiceGuidanceEnabled = value;
    notifyListeners();
  }
}

void main() {
  testWidgets('toggling voice keeps active navigation visible', (tester) async {
    final settings = _VoiceSettings();
    final journey = ActiveJourney(
      segments: [
        RouteSegment.walk(
          label: 'Walk to stage',
          coordinates: const [LatLng(0, 0), LatLng(0.001, 0.001)],
          startPoint: const LatLng(0, 0),
          endPoint: const LatLng(0.001, 0.001),
        ),
      ],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<_VoiceSettings>.value(
        value: settings,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              final voiceEnabled = context.select<_VoiceSettings, bool>(
                (s) => s.voiceGuidanceEnabled,
              );
              return Scaffold(
                body: NavigationOverlay(
                  map: const ColoredBox(key: Key('mapZone'), color: Colors.grey),
                  journey: journey,
                  voiceGuidanceEnabled: voiceEnabled,
                  onToggleVoiceGuidance: context
                      .read<_VoiceSettings>()
                      .setVoiceGuidanceEnabled,
                  onEndTrip: () {},
                ),
              );
            },
          ),
        ),
      ),
    );

    expect(find.byType(NavigationOverlay), findsOneWidget);
    expect(find.byTooltip('Mute voice guidance'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Mute voice guidance'));
    await tester.pump();
    await tester.tap(find.byTooltip('Mute voice guidance'), warnIfMissed: false);
    await tester.pump();

    expect(find.byType(NavigationOverlay), findsOneWidget);
    expect(find.byTooltip('Turn on voice'), findsOneWidget);
  });
}
