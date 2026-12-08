// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart';

/// Minimal stand-ins for the Firebase platform so widgets that read
/// `FirebaseAuth.instance.currentUser` can be pumped in a widget test without a
/// real app. Only the handful of members the UI touches are implemented.
class _FakeFirebaseApp extends FirebaseAppPlatform {
  _FakeFirebaseApp()
      : super(
          '[DEFAULT]',
          const FirebaseOptions(
            apiKey: 'test-api-key',
            appId: 'test-app-id',
            messagingSenderId: 'test-sender-id',
            projectId: 'test-project',
          ),
        );

  @override
  Future<void> delete() async {}

  @override
  Future<void> setAutomaticDataCollectionEnabled(bool enabled) async {}
}

class _FakeFirebasePlatform extends FirebasePlatform {
  @override
  Future<FirebaseAppPlatform> initializeApp({
    String? name,
    FirebaseOptions? options,
  }) async =>
      _FakeFirebaseApp();

  @override
  FirebaseAppPlatform app([String name = '[DEFAULT]']) => _FakeFirebaseApp();

  @override
  List<FirebaseAppPlatform> get apps => [_FakeFirebaseApp()];
}

/// Installs the fake platform. Call once from `setUpAll`.
void installFakeFirebase() {
  FirebasePlatform.instance = _FakeFirebasePlatform();
}
