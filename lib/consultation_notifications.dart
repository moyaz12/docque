import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One installation token may serve both signed-in roles, with separate server ownership.
class ConsultationNotifications {
  static final Map<String, FirebaseApp> _apps = {};
  static final Map<String, ValueNotifier<String>> _status = {};
  static StreamSubscription<String>? _refresh;
  static final Map<String, Future<void>> _operations = {};
  static Future<void> _serial(FirebaseApp app, Future<void> Function() work) {
    final next = (_operations[app.name] ?? Future<void>.value())
        .catchError((_) {})
        .then((_) => work());
    _operations[app.name] = next;
    return next;
  }

  static const _tokenKey = 'consultationInstallationToken';
  static ValueNotifier<String> status(FirebaseApp app) =>
      _status.putIfAbsent(app.name, () => ValueNotifier('Not checked'));
  static void watch(FirebaseApp app) {
    if (_apps.containsKey(app.name)) return;
    _apps[app.name] = app;
    FirebaseAuth.instanceFor(app: app).authStateChanges().listen((user) {
      if (user == null) {
        status(app).value = 'Signed out';
      } else {
        unawaited(sync(app));
      }
    });
    _refresh ??= FirebaseMessaging.instance.onTokenRefresh.listen((
      token,
    ) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final old = prefs.getString(_tokenKey);
        if (old != null && old != token) {
          for (final a in _apps.values.toList()) {
            await _serial(a, () => _remove(a, old));
          }
        }
        await prefs.setString(_tokenKey, token);
        for (final a in _apps.values.toList()) {
          await sync(a, token: token);
        }
      } catch (_) {
        for (final a in _apps.values) {
          if (FirebaseAuth.instanceFor(app: a).currentUser != null)
            status(a).value = 'Notification update failed. Try again.';
        }
      }
    }, onError: (_) {});
  }

  static Future<void> _remove(FirebaseApp app, String token) async {
    if (FirebaseAuth.instanceFor(app: app).currentUser == null) return;
    try {
      await FirebaseFunctions.instanceFor(app: app, region: 'asia-south1')
          .httpsCallable('registerConsultationDevice')
          .call({'token': null, 'removeToken': token})
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      /* Network may be unavailable; no health content is in push previews. */
    }
  }

  static Future<void> unregister(FirebaseApp app) =>
      _serial(app, () => _unregister(app));
  static Future<void> _unregister(FirebaseApp app) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    if (token != null) await _remove(app, token);
    status(app).value = 'Signed out';
  }

  static Future<void> sync(
    FirebaseApp app, {
    String? token,
    bool requestPermission = false,
  }) => _serial(
    app,
    () => _sync(app, token: token, requestPermission: requestPermission),
  );
  static Future<void> _sync(
    FirebaseApp app, {
    String? token,
    bool requestPermission = false,
  }) async {
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) return;
    try {
      final settings = requestPermission
          ? await FirebaseMessaging.instance.requestPermission()
          : await FirebaseMessaging.instance.getNotificationSettings();
      if (settings.authorizationStatus == AuthorizationStatus.denied ||
          settings.authorizationStatus == AuthorizationStatus.notDetermined) {
        status(app).value = 'Notifications disabled in device settings';
        return;
      }
      token ??= await FirebaseMessaging.instance.getToken();
      if (token == null) {
        status(app).value = 'Device token not available yet';
        return;
      }
      if (FirebaseAuth.instanceFor(app: app).currentUser?.uid != user.uid)
        return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, token);
      if (FirebaseAuth.instanceFor(app: app).currentUser?.uid != user.uid)
        return;
      await FirebaseFunctions.instanceFor(app: app, region: 'asia-south1')
          .httpsCallable('registerConsultationDevice')
          .call({'token': token})
          .timeout(const Duration(seconds: 12));
      if (FirebaseAuth.instanceFor(app: app).currentUser?.uid == user.uid)
        status(app).value = 'Device registered · notifications enabled';
    } catch (_) {
      status(app).value = 'Registration could not finish. Tap retry.';
    }
  }
}
