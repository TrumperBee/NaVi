# NaVi — UI button audit

Read-only audit of every tappable element (button, icon button, tile, chip,
switch, list row, gesture) reachable from `lib/main.dart`.

- Date: 2026-12-06
- Scope: `lib/` as of commit `442399d` — **no app code was changed**.
- Method: read every screen/sheet/widget that the routes or the Home shell can
  reach, trace each handler to its implementation, then check which entry points
  are actually wired. Widget tests for the main flows live in `test/ui/`.
- Status legend
  - **WORKS** — the handler does what the label says.
  - **WRONG** — it does something else, or shows fabricated data.
  - **DEAD** — empty handler, silent no-op, or "coming soon" placeholder.
  - **UNREACHABLE** — screen or widget is never instantiated by the running app.

---

## 1. Reachability map

`lib/main.dart` (`MyApp`, lines 143–169) declares seven named routes and a
Firebase auth gate. Only some of them are actually opened.

| Entry point | Target | Reached? | Why |
|---|---|---|---|
| `_AuthGate` (`main.dart:177`) | `AuthScreen` / `HomeScreen` | yes | app boot |
| `/settings` | `features/settings/settings_screen.dart` | **yes** | Home bottom nav (`home_screen.dart:571`) |
| `/profile` | `ProfileScreen` | **yes** | header avatar, settings account row, bottom-nav "History" |
| `/analytics` | `AnalyticsDashboard` | **yes** | only from Settings → "View Detailed Analytics" (`settings_screen.dart:223`) |
| `/submit` | `SubmitWaitScreen` | **yes** | Stage Details → "Report Wait" (`stage_details_sheet.dart:173`) |
| `/search` | `DestinationSearchScreen` | **no** | nothing calls `pushNamed('/search')` |
| `/map` | `MainMapScreen` | **no** | nothing calls `pushNamed('/map')` |
| `/community` | `CommunityScreen` | **no** | only opened from the unreachable `MainMapScreen` (`main_map_screen.dart:514`) |

Consequences:

- `DestinationSearchScreen`, `MainMapScreen`, the whole
  `features/community/` screen set, and `lib/screens/settings_screen.dart`
  (a second, older `SettingsScreen`) are dead code at runtime.
- `JourneyScreen` (with its pause/resume UI) is only instantiated by
  `MainMapScreen`, so its controls are unreachable too.

---

## 2. Inventory by screen

### 2.1 Auth screen — reachable

`lib/screens/auth_screen.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Continue with Google | 218 | `_signInWithGoogle()` → Firebase/Google auth | WORKS |
| Continue as Guest | 245 | `_signInAnonymously()` → anonymous Firebase user | WORKS |
| "Terms of Service / Privacy Policy" text | 265 | plain `Text`, not tappable | DEAD (expected links) |

### 2.2 Home — header panel

`lib/widgets/home/home_header_panel.dart`, wired in
`lib/screens/home_screen.dart:1533-1559`

| Control | Line | What it does | Status |
|---|---|---|---|
| Avatar (user initial) | 134 | `_openProfile()` → pushes `ProfileScreen` (`home_screen.dart:517`) | WORKS |
| Search field | 151–152 | `_toggleSearch()` → shows the inline `SearchOverlay` | WORKS |
| Locate button | 195–196 | `_recenterOnUser(nav)` → `flyTo` current GPS (`home_screen.dart:1177`) | WORKS (silent no-op when there is no fix yet) |
| "See all →" (Quick Go) | 238 | `_openSavedPlacesSheet()` (`home_screen.dart:533`) | WORKS |
| Home tile (empty) | 258 | opens `SavedDestinationDialog(home)` | WORKS |
| Home tile (filled) | 258 | `_startNavigation(label, point)` | WORKS |
| Home tile long-press | 261 | edit/clear the saved home place | WORKS |
| Work tile | 272 / 275 | same as Home | WORKS |
| Campus tile | 286 / 289 | same as Home | WORKS |
| Saved tile | 302 | `_openSavedPlacesSheet()` | WORKS |

### 2.3 Home — map controls

`lib/widgets/home/home_map_controls.dart`, wired in `home_screen.dart:1609-1615`

| Control | Line | What it does | Status |
|---|---|---|---|
| Map style / layers | 43–47 | `_toggleMapStyle()` → flips `_satelliteEnabled`, map re-keys to satellite style | WORKS |
| Zoom in / out | 55–60 | `_zoomIn` / `_zoomOut` → `CameraOptions(zoom: …)` | WORKS (no-op before the map is ready) |
| Re-centre | 63–67 | `_recenterOnUser(nav)` | WORKS |

### 2.4 Home — Nearby Stages sheet

`lib/widgets/home/nearby_stages_sheet.dart`, wired in `home_screen.dart:1484-1502`

| Control | Line | What it does | Status |
|---|---|---|---|
| Drag handle / sheet swipe | 119–151 | `DraggableScrollableSheet` resize, extent reported to Home | WORKS |
| "See all →" | 198–199 | `_expand()` → animates the sheet to `maxSize` | WORKS |
| Stage row | 292 | `_showStageDetails(stage, userPosition:)` → modal Stage Details | WORKS |
| "Enable location" | 253–255 | `_requestLocationPermission()` | WORKS |
| "Open settings" (permanently denied) | 253–255 | `Geolocator.openAppSettings()` | WORKS |
| "Try again" (GPS timeout) | 262–268 | `_requestLocationPermission()` | WORKS |

### 2.5 Home — bottom navigation

`lib/widgets/home/home_bottom_nav.dart`, wired in
`home_screen.dart:1419-1422` → `_onTabSelected` (`home_screen.dart:560`)

| Control | Line | What it does | Status |
|---|---|---|---|
| Home | 27–28 / 61 | `case 0: break` — stays on Home | WORKS |
| History | 29 / 61 | `case 1:` pushes **`ProfileScreen`**, not a journey list | **WRONG** |
| Settings | 30–33 / 61 | `case 2:` `pushNamed('/settings')` | WORKS |

There is no "Journeys" tab and no "Saved/Favorites" tab (see §3).

### 2.6 Home — legacy destination sheet (mostly unreachable)

`home_screen.dart:1838-1993` (`_buildBottomSheet`) is rendered only when
`!_showJourneyPanel && !showPreTrip && isNavigating && nav.endName != null`.
Because `showPreTrip` is true whenever navigating with the journey panel
closed, that condition is only satisfiable while the search overlay is open (or
in the failed-start state), so the card is hidden behind the overlay.

| Control | Line | What it does | Status |
|---|---|---|---|
| Hero "nearest stage" card | 1892 | `_showStageDetails(heroEntry.stage)` | UNREACHABLE in normal use |
| Nearby stage rows | 1978 | `_showStageDetails` | UNREACHABLE |
| Popular destination chips (KICC, Westlands, JKIA, …) | 2296–2300 | `_onPopularDestinationTap` → seed lookup / Mapbox geocode → `_startNavigation` | UNREACHABLE |
| "Other routes" cards | 2215 | `nav.selectPathOption(option)` | UNREACHABLE |

### 2.7 Home — dialogs

| Control | Line | What it does | Status |
|---|---|---|---|
| Arrival dialog "Done" | `home_screen.dart:2370` | `nav.markArrivalComplete()` | WORKS |
| Arrival dialog "Navigate Again" | 2378 | `markArrivalComplete()` + opens search | WORKS (also flips `nav.showSearch`, which can desync from the local `_showSearch`) |
| Out-of-bounds dialog "Got it" | 1208 | closes dialog | WORKS |
| Saved-place dialog rows / Clear / Cancel | `widgets/saved_destination_dialog.dart:184,225,242,250` | use current location, save result, clear slot, cancel | WORKS |

### 2.8 Search overlay (Home)

`lib/widgets/search_overlay.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Query field | 94–102 | `SearchViewModel.updateQuery` on every keystroke | WORKS |
| Close | 104–106 | `onClose` → Home hides the overlay | WORKS |
| Result row | 388 | selects the resolved point (walk mode when "no matatu route") | WORKS |
| "Walk" / "Car" quick actions | 334 / 340 | re-selects with `preferredMode` | WORKS |
| Suggestions on open | — | query is empty → `updateQuery` clears results (`search_viewmodel.dart:54-58`); no chips/history are shown | **MISSING** |

### 2.9 Destination search screen — UNREACHABLE

`lib/screens/destination_search_screen.dart` (route `/search`, never opened)

| Control | Line | What it does | Status |
|---|---|---|---|
| Destination field | 306 | `_searchDestination` | UNREACHABLE |
| Result row | 487 | pops a start/destination map to the caller | UNREACHABLE |
| Suggestion chips | 517–525 | fills the field and searches | UNREACHABLE |

Note: this is the only search surface that has suggestions — and it is dead.

### 2.10 Stage Details sheet

`lib/screens/stage_details_sheet.dart`, opened from the Nearby list
(`home_screen.dart:1491`) and the legacy hero card.

| Control | Line | What it does | Status |
|---|---|---|---|
| Route row (GTFS summary) | 395 | `_selectRouteByNumber` → highlight + load prediction; GTFS-only routes get a snackbar with the headsign | WORKS |
| Legacy route chips | 504 | `_selectRoute` → prediction + `AppStateProvider.selectRoute` | WORKS |
| "Show all N routes" / "Show fewer" | 331–333 | toggles `_showAllRoutes` (6-row cap) | WORKS |
| **Navigate** | 600 | `_handleNavigate` → pops sheet, `onNavigate` → `_startNavigation(stage preview)` | WORKS |
| **Report Wait** | 618 | `_navigateToSubmit` → pops sheet, `pushNamed('/submit', arguments: stage)` | WORKS |
| **Save / bookmark** | — | no such control exists | **MISSING** |
| Sheet drag | 761–766 | resize 50–95 % | WORKS |

### 2.11 Route Preview

`lib/screens/route_preview_screen.dart` + `lib/widgets/route_preview/*`

| Control | Line | What it does | Status |
|---|---|---|---|
| Back | `route_preview_chrome.dart:34` | `onBack` → `nav.clearNavigation()` (`home_screen.dart:1668`) | WORKS |
| Fit route | `route_preview_chrome.dart:89` | `_fitRoutePadded(...)` with preview padding | WORKS |
| Matatu / Walk / Car chips | `travel_mode_selector.dart:91` | `_onTravelModeChanged` → persists mode, rebuilds confirmed route | WORKS (destination preview only; hidden in stage preview) |
| **Start Journey** | `route_preview_sheet.dart:483` | `_startJourney(nav, journey)` | WORKS, with two silent no-op paths (below) |
| Other Routes card | `route_preview_sheet.dart:558–560` | `onSelectOption` → `nav.selectPathOption` | WORKS |
| "See all →" (Other Routes) | 240–241 | `_expandSheet()` → 90 % sheet | WORKS |
| Retry (error state) | 733 | `_retryPreTrip` | WORKS |
| "Routes from this stage" cards | 297+ | informational, no tap handler | n/a |

`Start Journey` silent no-ops (`home_screen.dart`): returns at line 884 when
mode is Matatu and `selectedPath == null`; skips journey creation at line 924
when there is no origin. In both cases the button looks enabled and nothing
tells the user.

### 2.12 Active Navigation

`lib/screens/navigation_overlay.dart`, `lib/widgets/active_nav/*`

| Control | Line | What it does | Status |
|---|---|---|---|
| Voice on/off | `nav_map_controls.dart:40` | `onToggleVoiceGuidance` → `SettingsService.setVoiceGuidanceEnabled` → `TtsService` (`settings_service.dart:370-372`) | WORKS |
| Reset map rotation | `nav_map_controls.dart:53` | `_resetBearing` → `CameraOptions(bearing: 0)` | WORKS |
| Zoom in / out | `nav_map_controls.dart:78 / 89` | `_zoomIn` / `_zoomOut` | WORKS |
| Proximity alert dismiss | `nav_banner.dart:212` | `_clearProximityMessage` | WORKS |
| Timeline stop-count row | `journey_timeline.dart:315` | expands the list of stop names | WORKS |
| **End Journey** | `active_nav_panel.dart:122` | confirm dialog (132–157) → `onEndTrip` → `_endActiveTrip` (`home_screen.dart:2494`) | WORKS |
| **Pause / Resume** | — | not present in the active-navigation panel | **MISSING** |

### 2.13 Journeys / history

- The bottom-nav "History" tab opens Profile (WRONG, §2.5). There is no
  journey-history list anywhere reachable.
- `JourneyScreen` (`lib/features/journey/screens/journey_screen.dart`) does have
  pause/resume (`107–108`), back (`65`), and phase actions (`752, 783, 813,
  841`), but it is only instantiated by `MainMapScreen:291` → **UNREACHABLE**.

### 2.14 Saved places

| Control | Line | What it does | Status |
|---|---|---|---|
| Saved tile / "See all" | `home_header_panel.dart:238,302` | opens `SavedPlacesSheet` | WORKS |
| Saved row | `saved_places_sheet.dart:174–175` | pops sheet → `_startNavigation` to that place | WORKS |
| Empty saved sheet | `saved_places_sheet.dart:95–104` | explanatory text, no action | WORKS |
| Dedicated Saved screen / tab | — | none | **MISSING** |

Editing/deleting saved places is available via the tile long-press dialog
(`SavedDestinationDialog`), not from the sheet.

### 2.15 Profile

`lib/screens/profile_screen.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Report Route Issue | 178 | WhatsApp deep link with prefilled text | WORKS |
| Report Fare Issue | 196 | same | WORKS |
| Suggest New Stage | 214 | same — opens WhatsApp rather than the in-app /community form | WORKS as coded / arguably **WRONG** label |
| Email row | 246 | `mailto:` | WORKS |
| WhatsApp row | 253 | `https://wa.me/...` | WORKS |
| Instagram row | 259 | Instagram profile URL | WORKS |
| Sign Out | 271 | `signOut()` + `pushReplacementNamed('/')`; only shown for non-anonymous users | WORKS |

### 2.16 Settings (real, `/settings`)

`lib/features/settings/settings_screen.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Account row | 92 | `pushNamed('/profile')` | WORKS |
| Avoid busy junctions | 96–102 | `toggleAvoidBusyJunctions()` | WORKS |
| Prefer walking paths | 104–110 | `togglePreferWalkingPaths()` | WORKS |
| High accuracy mode | 112–118 | `toggleHighAccuracyMode()` (+ stream reconfigure in Home) | WORKS |
| Distance unit km / mi | 127–138 | `setDistanceUnit` | WORKS |
| Dark mode | 142–154 | `toggleTheme()` → `MaterialApp.themeMode` via selector | WORKS |
| Notifications | 155–162 | `toggleNotifications()` | WORKS |
| Voice guidance | 163–170 | `toggleVoiceGuidance()` → `TtsService` | WORKS |
| Location sharing | 171–178 | `toggleLocationSharing()` (persisted; nothing consumes it yet) | WORKS as coded / no effect elsewhere |
| Clear Journey History | 181–187 | confirm dialog → `clearJourneyHistory()` (338–348) | WORKS |
| Download Offline Maps | 354–374 | real Mapbox `OfflineMapService.downloadRegion`, progress + result snackbar | WORKS |
| View Detailed Analytics | 222–229 | `pushNamed('/analytics')` | WORKS |
| About NaVi | 240–246 | `showAboutDialog` | WORKS |
| Sign Out | 253–273 | signOut + replace route | WORKS |
| Clear-history "Cancel" | 334–336 | closes dialog | WORKS |

### 2.17 Analytics — reachable only via Settings

`lib/screens/analytics_dashboard.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Refresh (app bar) | 70–72 | `_loadAnalytics()` re-reads Firestore | WORKS |
| Summary + charts | 24–36, 130–149, 428–434 | see §4 — falls back to fabricated values | **WRONG** |

### 2.18 Submit Wait (`/submit`) — reachable via Stage Details

`lib/screens/submit_wait_screen.dart`

| Control | Line | What it does | Status |
|---|---|---|---|
| Stage dropdown | 206 | sets stage, filters routes | WORKS |
| Route dropdown | 244 | sets route | WORKS |
| Sacco dropdown | 277 | sets sacco | WORKS |
| Wait-time tiles (0-5 / 5-10 / 10-15 / 15+ min) | 353–358 | sets `_selectedWaitTime` | WORKS |
| Submit Report | 321 | `_submitReport` → Firestore insert, snackbar, pop | WORKS |

### 2.19 Legacy settings screen — UNREACHABLE

`lib/screens/settings_screen.dart` (no route; `main.dart` imports the features
version). Kept in the audit because it is the only place with "coming soon"
copy.

| Control | Line | What it does | Status |
|---|---|---|---|
| Avoid busy junctions / Prefer walking / High accuracy | 76, 91, 106 | `onChanged: (val) {}` / static `value:` | **DEAD** |
| Dark Mode | 112–131 | `appState.toggleTheme()` — `AppStateProvider` is never read by `MaterialApp` (`main.dart:140-147` reads `SettingsService`), so the theme never changes | **WRONG** |
| Notifications / Location Sharing | 133–161 | `AppStateProvider` toggles nothing else consumes | **WRONG** |
| Clear Journey History | 178–206 | dialog "Clear" only shows "History cleared"; it never calls `clearJourneyHistory()` | **WRONG** |
| Download Offline Maps | 220–224 | SnackBar "Offline maps coming soon!" | **DEAD** |
| Rate NaVi | 272–276 | SnackBar "Rate us on Play Store!" — no store intent | **DEAD** |
| Share NaVi | 290–294 | SnackBar "Share dialog coming soon!" | **DEAD** |
| App version row | 229–259 | static display | n/a |
| Sign Out | 303–308 | signOut + replace | UNREACHABLE (screen itself) |

### 2.20 Legacy `/map` + Community — UNREACHABLE

`lib/screens/main_map_screen.dart` and `lib/features/community/screens/*`

| Control | Line | What it does | Status |
|---|---|---|---|
| Search FAB | 498 | `nav.toggleSearch()` | UNREACHABLE |
| Community FAB | 514 | `pushNamed('/community')` | UNREACHABLE |
| Start Journey CTA | 418 | `_startJourney` | UNREACHABLE |
| Favorites bar rows / add buttons | 445–459 | start navigation / add saved place | UNREACHABLE |
| Stop navigation / centre / zoom | 463–487 | provider + camera | UNREACHABLE |
| Path option rows | 386–393 | `selectPathOption` | UNREACHABLE |
| Transport-mode toggle | 357 | `_toggleNavigationMode` | UNREACHABLE |
| Arrival dialog | 542 | same arrival flow as Home | UNREACHABLE |
| Community: Suggest Stage / Suggest Route / Fare Trends / Health Dashboard / Trust Scores / Moderation / refresh | `community_screen.dart:29,44,55,68,81,94,108`; sub-screen submit buttons | real provider actions | UNREACHABLE |

### 2.21 Unused widgets and empty stubs

| File | Why it is dead |
|---|---|
| `lib/widgets/pre_trip_card.dart` (`PreTripCard`, Start 419, options 567, retry 893) | never instantiated; only `PreTripExtras` is imported |
| `lib/widgets/quick_go_row.dart` (`QuickGoRow`) | never imported |
| `lib/widgets/journey_info_panel.dart` (`JourneyInfoPanel` panel + voice button 419) | only its static text helpers are used |
| `lib/widgets/arrival_alert_modal.dart` | never instantiated |
| `lib/widgets/navigation_overlay.dart` (legacy instruction strip) | only used by `/map` |
| `lib/features/map/live_map_layer.dart`, `map_intelligence_overlay.dart` | never instantiated |
| `lib/design/design_preview.dart` | standalone dev `main()` |
| `lib/app.dart`, `lib/models/prediction_model.dart`, `lib/providers/{map,report,search}_provider.dart`, `lib/screens/search_results_screen.dart`, `lib/utils/math_utils.dart`, `lib/widgets/{corridor_chip,prediction_card,stage_marker}.dart` | **empty files (0 bytes)** |

---

## 3. What is missing vs the brief

| Brief item | Present? | Notes |
|---|---|---|
| Bottom tabs **Home / Journeys / Saved** | No | Bar is **Home / History / Settings** (`home_bottom_nav.dart:27-34`); "History" actually opens Profile, "Saved" exists only as a Quick Go tile |
| Profile **and settings icons in the header** | Partial | Avatar opens Profile; there is **no settings icon** in the header (settings is only in the bottom nav) |
| Quick Go **Home / Work / Campus / More** | Partial | Home / Work / Campus are there; the 4th tile is **Saved**, not "More"; "More" does not exist |
| Nearby Stages **draggable sheet** | Yes | `nearby_stages_sheet.dart`, 28 %→85 % with "See all →" |
| Stage Details with **Save (bookmark)** | **No** | only Navigate + Report Wait |
| Route Preview with **mode selector** | Yes | Matatu / Walk / Car (`travel_mode_selector.dart`) |
| Route Preview with **Other Routes** | Yes | Matatu only, when >1 path option |
| Active Navigation **voice toggle** | Yes | |
| Active Navigation **pause / resume** | **No** | only exists in the unreachable `JourneyScreen` |
| Active Navigation **End Journey** | Yes | with confirmation |
| Search with **suggestions** | **No** | the Home overlay shows nothing until 1+ characters; the only suggestion chips are in the unreachable `/search` screen |
| Journey history list | **No** | no screen; history stats only appear in Profile/Settings |

---

## 4. User-visible placeholder / hardcoded strings

| String | Location | Problem |
|---|---|---|
| "Offline maps coming soon!" | `screens/settings_screen.dart:222` | placeholder snackbar on a dead screen |
| "Share dialog coming soon!" | `screens/settings_screen.dart:292` | placeholder snackbar |
| "Rate us on Play Store!" | `screens/settings_screen.dart:274` | fake action; no store intent |
| "History cleared" | `screens/settings_screen.dart:195` | claims success without clearing anything |
| `KSh 4,520` / `KSh 65` / `42` / `Route 44` / `Super Metro` / `7:30 - 8:30 AM` | `analytics_dashboard.dart:130,136,142,428,431,432,433` | fabricated fallbacks shown as the user's own analytics when Firestore returns nothing |
| Hardcoded chart data: Jan–Jun, routes 44/111/24/58, Walking 25 % / Waiting 30 % / Traveling 45 % | `analytics_dashboard.dart:24-36` | same: always rendered, never derived from real trips |
| `'Victor Ochieng'` used as the display name of every signed-in user | `profile_screen.dart:94` | hardcoded developer identity in the profile header |
| `'Beta Tester'` badge | `profile_screen.dart:113` | hardcoded badge |
| `ochiengv250@gmail.com`, `+254 713 079 528`, `@404._victor` | `profile_screen.dart:245,252,258` | hardcoded personal contact data |
| `_appVersion = '…'` | `features/settings/settings_screen.dart:24` | placeholder until `package_info_plus` resolves |
| `KSh 20` floor for a matatu leg with no fare | `home_screen.dart:2043` | invented fare rather than "fare unknown" |
| `'N/A'` route badge fallback | `home_screen.dart:2128` | placeholder route code |
| `'Tap to set'`, `'Tap "Start Journey" to begin'` | `home_header_panel.dart:312`, `home_screen.dart:2078` | instructs a control that may be a silent no-op |
| Popular destinations `KICC / Westlands / JKIA / Chiromo Campus / Sarit Centre / Roysambu` | `home_screen.dart:2263-2270` | hardcoded list (and unreachable) |

---

## 5. Widget tests

Added under `test/ui/` (new files only; no `lib/` changes):

- `test/ui/fake_firebase.dart` — minimal `FirebasePlatform` stand-in so screens
  that read `FirebaseAuth.instance.currentUser` can be pumped.
- `test/ui/ui_flows_test.dart` — five tests:

| Flow | Assertion | Result |
|---|---|---|
| Open stage → Stage Details → **Navigate** | nearby row opens the sheet, "Navigate" fires `onNavigate` | **pass** |
| **Start Journey** | `startJourneyButton` fires `onStartJourney` from Route Preview | **pass** |
| **Toggle voice** + **End Journey** | voice tooltip flips state; End Journey asks, "Keep going" cancels, confirm ends | **pass** |
| **Switch tabs** | Home/History/Settings present; taps report indices 1 and 2 | **pass** |
| **Open Settings** + **toggle a setting** | route opens `SettingsScreen`; "Avoid busy junctions" flips the service and persists to prefs | **pass** |

Run: `flutter test test/ui` → `+5: All tests passed!`

Not covered by widget tests (by design or because the surface is unreachable):
HomeScreen itself (needs Mapbox + Firestore), `/map`, `/search`, `/community`,
the legacy settings screen, and the pause/resume control (does not exist).

---

## 6. Severity table

WRONG and DEAD first, then unreachable, then working-but-notable.

| # | Severity | Control | Location | Issue |
|---|---|---|---|---|
| 1 | WRONG | Bottom nav **History** | `home_screen.dart:564-568` | Opens Profile; no journey history is shown anywhere |
| 2 | WRONG | Legacy **Dark Mode** | `screens/settings_screen.dart:112-131` | Toggles `AppStateProvider`, which does not drive the app theme |
| 3 | WRONG | Legacy **Notifications / Location Sharing** | `screens/settings_screen.dart:133-161` | Toggle state nothing consumes |
| 4 | WRONG | Legacy **Clear Journey History → Clear** | `screens/settings_screen.dart:178-206` | Claims "History cleared" without clearing |
| 5 | WRONG | **Analytics numbers/charts** | `analytics_dashboard.dart:24-36,130-149,428-434` | Fabricated figures presented as the user's own data |
| 6 | WRONG | Profile **Suggest New Stage** | `profile_screen.dart:211-218` | Opens WhatsApp instead of the in-app suggestion form |
| 7 | DEAD | Legacy **Avoid busy / Prefer walking / High accuracy** | `screens/settings_screen.dart:76,91,106` | Empty `onChanged` handlers, hardcoded values |
| 8 | DEAD | Legacy **Download Offline Maps** | `screens/settings_screen.dart:220-224` | "coming soon" snackbar |
| 9 | DEAD | Legacy **Rate NaVi** | `screens/settings_screen.dart:272-276` | Fake snackbar, no store intent |
| 10 | DEAD | Legacy **Share NaVi** | `screens/settings_screen.dart:290-294` | "coming soon" snackbar |
| 11 | DEAD | **Start Journey** (no path / no origin) | `home_screen.dart:884, 924` | Enabled button silently does nothing |
| 12 | DEAD | **Search suggestions** | `search_viewmodel.dart:54-58` | Empty query clears results; overlay opens blank |
| 13 | DEAD | Header **locate**, map **zoom** without a GPS fix / map | `home_screen.dart:1177-1179`, `580-588` | Silent no-op, no feedback |
| 14 | UNREACHABLE | `/search` (`DestinationSearchScreen`) | `main.dart:156` | No caller; the only search with suggestion chips |
| 15 | UNREACHABLE | `/map` (`MainMapScreen`) | `main.dart:168` | No caller; also the only entry to /community |
| 16 | UNREACHABLE | `/community` + 6 community screens | `main.dart:167` | Only reachable from /map |
| 17 | UNREACHABLE | Legacy `SettingsScreen` | `screens/settings_screen.dart` | Not imported by `main.dart` |
| 18 | UNREACHABLE | `JourneyScreen` pause/resume/phase buttons | `journey_screen.dart:65,107,752,783,813,841` | Only instantiated by /map |
| 19 | UNREACHABLE | Popular destination chips | `home_screen.dart:2296-2300` | Inside the legacy destination sheet, hidden behind the search overlay |
| 20 | UNREACHABLE | `PreTripCard`, `QuickGoRow`, `JourneyInfoPanel`, `ArrivalAlertModal`, legacy `NavigationOverlay`, `LiveMapLayer`, `MapIntelligenceOverlay` | see §2.21 | Never instantiated |
| 21 | WORKS (gap) | Stage Details | `stage_details_sheet.dart` | No Save/bookmark control |
| 22 | WORKS (gap) | Active Navigation | `navigation_overlay.dart` | No pause/resume |
| 23 | WORKS (gap) | Bottom nav | `home_bottom_nav.dart` | No Journeys or Saved tab |
| 24 | WORKS | Everything else in §2 | — | Handlers match their labels |

---

## 7. Recommended fixes, in order

1. Point the **History** tab at a real journey list (or relabel it "Profile").
2. Delete the unreachable `screens/settings_screen.dart` (and its "coming soon"
   copy) so nobody maintains two settings screens.
3. Delete or wire `/map` + `/community`; if kept, add an entry point and audit
   their flows in the same way.
4. Replace the analytics fallbacks with an honest empty state.
5. Add the missing Stage Details **Save** action and Active Navigation
   **pause/resume** (the logic already exists in `JourneyProvider`).
6. Show search suggestions on an empty query (reuse the `/search` chip list).
7. Disable (or explain) **Start Journey** when no route/origin is available.
