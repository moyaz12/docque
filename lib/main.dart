import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'firebase_options.dart';
import 'otp_screen.dart';
import 'main_navigation_screen.dart';
import 'force_update_screen.dart';
import 'history_screen.dart';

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

Future<void> _handleNotificationTap() async {
  try {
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
        _handleNotificationTap();
      },
    );

    FirebaseMessaging.onMessage.listen((message) {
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
      );
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _handleNotificationTap();
    });

    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationTap();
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
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  try {
    await FirebaseMessaging.instance.requestPermission();
  } catch (e) {
    debugPrint('[main] FCM permission request failed: $e');
  }

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  await _setupNotifications();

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
          title: 'DocQue',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: ThemeData(
            colorScheme:
                ColorScheme.fromSeed(seedColor: const Color(0xFF008B8B)),
            useMaterial3: true,
            textTheme: GoogleFonts.dmSansTextTheme(),
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF008B8B),
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
            textTheme: GoogleFonts.dmSansTextTheme(
              ThemeData(brightness: Brightness.dark).textTheme,
            ),
          ),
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
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1800), _checkLogin);
  }

  Future<void> _checkLogin() async {
    if (!mounted) return;

    // Force-update check (fail open if offline / config missing)
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;

      final configDoc = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('android')
          .get();

      if (configDoc.exists) {
        final minVersion = (configDoc.data()?['minVersionCode'] ?? 0) as int;

        if (minVersion > currentVersionCode) {
          if (!mounted) return;

          final message = configDoc.data()?['updateMessage'] as String? ??
              'A new version of DocQue is available. Please update to continue.';

          final playStoreUrl = configDoc.data()?['playStoreUrl'] as String? ??
              'https://play.google.com/store/apps/details?id=com.docqueue.app';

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
    final phone = prefs.getString('loggedInPhone');

    if (!mounted) return;

    if (firebaseUser != null && phone != null) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/home'),
          builder: (_) => MainNavigationScreen(phone: phone),
        ),
      );
    } else {
      if (phone != null && firebaseUser == null) {
        try {
          await prefs.clear();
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
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Image.asset(
          'assets/docque_logo.jpeg',
          width: MediaQuery.of(context).size.width * 0.6,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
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
            ),
          ),
        );
      },
      codeAutoRetrievalTimeout: (String verificationId) {},
    );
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
        child: Padding(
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
                      color: Color(0xFF008B8B),
                      width: 2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _sendOtp,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008B8B),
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}