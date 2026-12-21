import 'app_check_setup.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'consultation_notifications.dart';

class DoctorSession {
  static Future<FirebaseApp>? _ready;
  static bool keepSignedIn = false;
  static Future<FirebaseApp> ensure() async {
    final pending = _ready ??= _initialize();
    try { return await pending; }
    catch (_) { if (identical(_ready, pending)) _ready = null; rethrow; }
  }
  static Future<FirebaseApp> _initialize() async {
    FirebaseApp app;
    try { app = Firebase.app('doctorChat'); }
    catch (_) { app = await Firebase.initializeApp(name: 'doctorChat', options: DefaultFirebaseOptions.currentPlatform); }
    await configureAppCheck(app);
    final prefs = await SharedPreferences.getInstance();
    keepSignedIn = prefs.getBool('doctorKeepSignedIn') ?? false;
    final auth = FirebaseAuth.instanceFor(app: app);
    await auth.authStateChanges().first;
    if (!keepSignedIn && auth.currentUser != null) await signOut(app);
    return app;
  }
  static Future<void> preference(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('doctorKeepSignedIn', value);
    keepSignedIn = value;
  }
  static Future<void> signOut(FirebaseApp app) async {
    await ConsultationNotifications.unregister(app);
    await FirebaseAuth.instanceFor(app: app).signOut();
    await preference(false);
  }
}
