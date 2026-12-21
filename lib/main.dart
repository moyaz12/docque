import 'app_check_setup.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'launch_intro.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'firebase_options.dart';
import 'otp_screen.dart';
import 'main_navigation_screen.dart';
import 'force_update_screen.dart';
import 'history_screen.dart';
import 'payment_recovery.dart';
import 'consultation_screens.dart';
import 'doctor_session.dart';
import 'consultation_notifications.dart';
import 'session_preferences.dart';
import 'patient_email_login.dart';
import 'review_demo_screen.dart';
import 'app_route_observer.dart';

// ---- Dark mode ----
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

const String _kThemePrefKey = 'isDarkMode';

Future<void> loadSavedTheme() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final isDark = prefs.getBool(_kThemePrefKey) ?? false;
    themeNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;
  } catch (e) {
    debugPrint('[main] loadSavedTheme failed: $e');
  }
}

void toggleDarkMode(bool isDark) async {
  themeNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kThemePrefKey, isDark);
  } catch (e) {
    debugPrint('[main] toggleDarkMode prefs failed: $e');
  }
}

// ---- Notifications ----
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final FlutterLocalNotificationsPlugin flnp = FlutterLocalNotificationsPlugin();

const AndroidNotificationChannel _appointmentChannel =
    AndroidNotificationChannel(
  'appointment_updates',
  'Appointment Updates',
  description:
      'Booking confirmations, reminders, cancellations, prescriptions',
  importance: Importance.high,
);

Map<String, dynamic>? _pendingConsultationTap;
FirebaseApp? _consultationRecipientApp(String uid) {
  if (FirebaseAuth.instance.currentUser?.uid == uid) return Firebase.app();
  try {
    final app = Firebase.app('doctorChat');
    if (FirebaseAuth.instanceFor(app: app).currentUser?.uid == uid) return app;
  } catch (_) {}
  return null;
}
Future<void> _handleNotificationTap([Map<String, dynamic> data = const {}]) async {
  try {
    if (data['type'] == 'consultation_update') {
      if (navigatorKey.currentState == null || launchIntroActive.value) {
        _pendingConsultationTap = data;
        return;
      }
      final recipient = data['recipientUid'], consultationId = data['consultationId'];
      if (recipient is! String || recipient.isEmpty || consultationId is! String || consultationId.isEmpty) return;
      final app = _consultationRecipientApp(recipient);
      navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => app == null
          ? (data['recipientType'] == 'doctor' ? DoctorChatLogin(consultationId: consultationId, expectedUid: recipient) : const PhoneScreen())
          : ConsultationRoom(app: app, consultationId: consultationId)));
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final phone = prefs.getString('loggedInPhone') ?? '';
    if (phone.isEmpty) return;
    navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => HistoryScreen(phone: phone)),
    );
  } catch (e) {
    debugPrint('[main] notification tap failed: $e');
  }
}

Future<void> _setupNotifications() async {
  try {
    await flnp
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_appointmentChannel);

    await flnp.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null) {
          try { _handleNotificationTap(Map<String, dynamic>.from(jsonDecode(payload) as Map)); }
          catch (_) { _handleNotificationTap(); }
        } else { _handleNotificationTap(); }
      },
    );

    FirebaseMessaging.onMessage.listen((message) {
      if (message.data['type'] == 'consultation_update') {
        final recipient = message.data['recipientUid'];
        if (recipient is! String || _consultationRecipientApp(recipient) == null) return;
      }
      final notification = message.notification;
      if (notification == null) return;
      flnp.show(
        message.hashCode,
        notification.title,
        notification.body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'appointment_updates',
            'Appointment Updates',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: jsonEncode(message.data),
      );
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _handleNotificationTap(message.data);
    });

    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationTap(initialMessage.data);
    }
  } catch (e) {
    debugPrint('[main] notification setup failed: $e');
  }
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.black, statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark, systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light));
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  await configureAppCheck(Firebase.app());
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await loadSavedTheme();

  runApp(const ClinicApp());
}

class ClinicApp extends StatelessWidget {
  const ClinicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [appRouteObserver],
          title: 'DocQue',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          themeAnimationDuration: WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations ? Duration.zero : const Duration(milliseconds: 220),
          themeAnimationCurve: Curves.easeOut,
          theme: docQueTheme(Brightness.light),
          darkTheme: docQueTheme(Brightness.dark),
          builder: (context, child) => DocQueChrome(child: child ?? const SizedBox.shrink()),
          initialRoute: '/',
          routes: {
            '/': (context) => const SplashScreen(),
          },
        );
      },
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool continuing = false;

  Future<void> _finishIntro() async {
    if (continuing || !mounted) return;
    continuing = true;
    try {
      await _checkLogin();
    } catch (error) {
      debugPrint('[Splash] Startup routing failed: $error');
      if (mounted) Navigator.pushReplacement(context,
        MaterialPageRoute(builder: (_) => const PhoneScreen()));
    } finally {
      launchIntroActive.value = false;
      // Permission dialogs must not cover the video intro.
      unawaited(_configureNotificationsAfterIntro());
    }
  }

  Future<void> _configureNotificationsAfterIntro() async {
    try { await FirebaseMessaging.instance.requestPermission(); }
    catch (error) { debugPrint('[main] FCM permission request failed: $error'); }
    try {
      final doctorApp = await DoctorSession.ensure();
      ConsultationNotifications.watch(doctorApp);
      ConsultationNotifications.watch(Firebase.app());
    } catch (_) {}
    await _setupNotifications();
  }

  Future<void> _checkLogin() async {
    if (!mounted) return;

    // Force-update check (fail open if offline / config missing)
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;
      final isApple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;

      final configDoc = await FirebaseFirestore.instance
          .collection('app_config')
          .doc(isApple ? 'ios' : 'android')
          .get().timeout(const Duration(seconds: 4));

      if (configDoc.exists) {
        final minVersion = (configDoc.data()?['minVersionCode'] ?? 0) as int;

        if (minVersion > currentVersionCode) {
          if (!mounted) return;

          final message = configDoc.data()?['updateMessage'] as String? ??
              'A new version of DocQue is available. Please update to continue.';

          final playStoreUrl = configDoc.data()?[isApple ? 'appStoreUrl' : 'playStoreUrl'] as String? ??
              (isApple ? '' : 'https://play.google.com/store/apps/details?id=com.docqueue.app');
          // A missing Apple link must not trap an iPad in an Android update screen.
          if (isApple && playStoreUrl.trim().isEmpty) throw StateError('Missing iOS update link');

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => ForceUpdateScreen(
                message: message,
                playStoreUrl: playStoreUrl,
              ),
            ),
          );
          return;
        }
      }
    } catch (e) {
      debugPrint('[Splash] force-update check failed: $e');
    }

    if (!mounted) return;

    final firebaseUser = FirebaseAuth.instance.currentUser;
    final prefs = await SharedPreferences.getInstance();
    final savedPhone = prefs.getString('loggedInPhone');
    final authPhone = firebaseUser?.phoneNumber;
    final phone = authPhone != null && RegExp(r'^\+91[0-9]{10}$').hasMatch(authPhone) ? authPhone.substring(3) : null;

    if (!mounted) return;

    if (firebaseUser != null &&
        firebaseUser.phoneNumber == null &&
        firebaseUser.providerData.any((provider) => provider.providerId == 'password')) {
      await clearPatientPreferences(prefs);
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(
        builder: (_) => const ReviewDemoScreen(),
      ));
      return;
    }

    if (firebaseUser != null && phone != null) {
      if (savedPhone != phone) await clearPatientPreferences(prefs);
      await prefs.setString('loggedInPhone', phone);
      // Recover captured payments without holding the user on the splash screen.
      unawaited(PaymentRecovery.recoverOnLaunch().catchError((_) {}));
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/home'),
          builder: (_) => MainNavigationScreen(phone: phone),
        ),
      );
      if (_pendingConsultationTap != null) {
        final data = _pendingConsultationTap!;
        _pendingConsultationTap = null;
        WidgetsBinding.instance.addPostFrameCallback((_) => _handleNotificationTap(data));
      }
    } else {
      if (savedPhone != null) {
        try {
          await clearPatientPreferences(prefs);
        } catch (e) {
          debugPrint('[Splash] prefs clear failed: $e');
        }
      }

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => const PhoneScreen(),
        ),
      );
      if (_pendingConsultationTap?['recipientType'] == 'doctor') {
        final data = _pendingConsultationTap!;
        _pendingConsultationTap = null;
        WidgetsBinding.instance.addPostFrameCallback((_) => _handleNotificationTap(data));
      }
    }
  }

  @override
  Widget build(BuildContext context) => LaunchIntro(onFinished: _finishIntro);
}

class PhoneScreen extends StatefulWidget {
  const PhoneScreen({super.key});

  @override
  State<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends State<PhoneScreen> {
  final TextEditingController _phoneController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    if (_isLoading) return;
    final phone = _phoneController.text.trim().replaceAll(' ', '');

    if (phone.length != 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a 10-digit phone number')),
      );
      return;
    }
    if (!RegExp(r'^[0-9]+$').hasMatch(phone)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid phone number')),
      );
      return;
    }

    setState(() => _isLoading = true);

    final firebasePhone = '+91$phone';

    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: firebasePhone,
      verificationCompleted: (PhoneAuthCredential credential) async {
        try {
          await FirebaseAuth.instance.signInWithCredential(credential);
          if (!mounted) return;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('loggedInPhone', phone);
          if (!mounted) return;
          setState(() => _isLoading = false);
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              settings: const RouteSettings(name: '/home'),
              builder: (_) => MainNavigationScreen(phone: phone),
            ),
            (route) => false,
          );
        } catch (e) {
          debugPrint('[PhoneScreen] auto-verify failed: $e');
          if (!mounted) return;
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Auto-verification failed. Please enter OTP manually.',
              ),
            ),
          );
        }
      },
      verificationFailed: (FirebaseAuthException e) {
        debugPrint('[PhoneScreen] verificationFailed: ${e.code} ${e.message}');
        if (!mounted) return;
        setState(() => _isLoading = false);
        String message = 'Failed to send OTP. Please try again.';
        if (e.code == 'invalid-phone-number') {
          message = 'Invalid phone number. Please check and try again.';
        } else if (e.code == 'too-many-requests') {
          message = 'Too many attempts. Please wait a few minutes.';
        } else if (e.code == 'network-request-failed') {
          message = 'No internet connection. Please check your network.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      },
      codeSent: (String verificationId, int? resendToken) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OtpScreen(
              phone: phone,
              verificationId: verificationId,
              forceResendingToken: resendToken,
            ),
          ),
        );
      },
      codeAutoRetrievalTimeout: (String verificationId) {},
      );
    } catch (error) {
      debugPrint('[PhoneScreen] OTP request could not start: $error');
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Could not send the code. Try again, or use your linked email account.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : Colors.white;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 60),
              Text(
                'Welcome 👋',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Enter your phone number to book an appointment',
                style: TextStyle(fontSize: 16, color: subTextColor),
              ),
              const SizedBox(height: 48),
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                style: TextStyle(color: textColor),
                decoration: InputDecoration(
                  prefixText: '+91 ',
                  hintText: 'Phone number',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AppColors.brandInk,
                      width: 2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: MotionPress(child: ElevatedButton(
                  onPressed: _isLoading ? null : _sendOtp,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandInk,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.5,
                          ),
                        )
                      : const Text(
                          'Send OTP',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                )),
              ),
              const SizedBox(height: 16),
              TextButton.icon(onPressed: _isLoading ? null : () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const PatientEmailLogin())),
                icon: const Icon(Icons.email_outlined), label: const Text('Sign in with email')),
              TextButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DoctorChatLogin())),
                icon: const Icon(Icons.medical_services_outlined), label: const Text('Doctor sign-in')),
            ],
          ),
        ),
      ),
    );
  }
}
