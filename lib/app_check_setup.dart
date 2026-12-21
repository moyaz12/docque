import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

Future<void> configureAppCheck(FirebaseApp app) async {
  if (kIsWeb ||
      !const [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform))
    return;
  const debug = kDebugMode && bool.fromEnvironment('DOCQUE_DEBUG_APP_CHECK');
  const attest = bool.fromEnvironment('DOCQUE_APP_ATTEST');
  try {
    await FirebaseAppCheck.instanceFor(app: app)
        .activate(
          androidProvider: debug
              ? AndroidProvider.debug
              : AndroidProvider.playIntegrity,
          appleProvider: debug
              ? AppleProvider.debug
              : attest
              ? AppleProvider.appAttestWithDeviceCheckFallback
              : AppleProvider.deviceCheck,
        )
        .timeout(const Duration(seconds: 10));
  } catch (error) {
    // Keep local demo access available. The server remains authoritative.
    debugPrint('App Check initialization unavailable (${error.runtimeType})');
  }
}
