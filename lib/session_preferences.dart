import 'package:shared_preferences/shared_preferences.dart';

/// Clear patient UI hints, preserving theme, doctor choice and UID-scoped payment recovery.
Future<void> clearPatientPreferences(SharedPreferences prefs) async {
  for (final key in ['loggedInPhone', 'myName', 'myToken', 'mySlot', 'myDate', 'myClinicId', 'myBookingId']) {
    await prefs.remove(key);
  }
  if (prefs.getString('pendingChatPhoto')?.startsWith('[DEFAULT]|') == true) await prefs.remove('pendingChatPhoto');
}
