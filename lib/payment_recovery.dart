import 'dart:convert';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keep references before opening checkout, so interrupted payments can be checked.
class PaymentRecovery {
  static String _key(String uid) => 'pendingPayments_$uid';
  static String _uid() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in before checking payments.');
    return uid;
  }
  static Future<void> remember(String clinicId, String bookingId) async {
    final uid = _uid();
    final prefs = await SharedPreferences.getInstance();
    final items = prefs.getStringList(_key(uid)) ?? <String>[];
    final item = jsonEncode({'clinicId': clinicId, 'bookingId': bookingId});
    if (!items.contains(item)) {
      await prefs.setStringList(_key(uid), [...items, item]);
    }
  }

  static Future<Map<dynamic, dynamic>> check(String clinicId, String bookingId) async {
    final uid = _uid();
    final result = await FirebaseFunctions.instanceFor(region: 'asia-south1')
        .httpsCallable('getBookingPaymentStatus')
        .call({'clinicId': clinicId, 'bookingId': bookingId}).timeout(const Duration(seconds: 15));
    if (FirebaseAuth.instance.currentUser?.uid != uid) throw StateError('Account changed during payment check.');
    if (['confirmed', 'refunded', 'cancelled'].contains(result.data['status'])) {
      final prefs = await SharedPreferences.getInstance();
      final items = prefs.getStringList(_key(uid)) ?? <String>[];
      items.remove(jsonEncode({'clinicId': clinicId, 'bookingId': bookingId}));
      await prefs.setStringList(_key(uid), items);
    }
    return Map<dynamic, dynamic>.from(result.data as Map);
  }

  static Future<void> recoverOnLaunch() async {
    if (FirebaseAuth.instance.currentUser == null) return;
    final uid = _uid();
    final prefs = await SharedPreferences.getInstance();
    for (final item in (prefs.getStringList(_key(uid)) ?? <String>[]).take(10)) {
      if (FirebaseAuth.instance.currentUser?.uid != uid) break;
      try {
        final refs = jsonDecode(item) as Map;
        await check(refs['clinicId'] as String, refs['bookingId'] as String);
      } catch (_) {
        // Keep unresolved references. The webhook can complete the booking independently.
      }
    }
  }
}
