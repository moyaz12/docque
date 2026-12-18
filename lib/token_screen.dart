import 'appointment_attendance.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'travel_plan_card.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kPrimary = AppColors.brandInk;

class TokenScreen extends StatefulWidget {
  final int yourToken;
  final String clinicId;
  final String? bookingId;

  const TokenScreen(
      {super.key, required this.yourToken, required this.clinicId, this.bookingId});

  @override
  State<TokenScreen> createState() => _TokenScreenState();
}

class _TokenScreenState extends State<TokenScreen> {
  String? _resolvedBookingId;
  bool _isCancelling = false;

  String _getArrivalTime(int tokensAhead, int avgMins, int delayMins) {
    final now = DateTime.now();
    final minutesToAdd = (tokensAhead * avgMins) + delayMins;
    final arrivalTime = now.add(Duration(minutes: minutesToAdd));
    final hour = arrivalTime.hour;
    final minute = arrivalTime.minute;
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
    final displayMinute = minute.toString().padLeft(2, '0');
    return '$displayHour:$displayMinute $period';
  }

  Widget _banner({
    required IconData icon,
    required String text,
    required Color color,
    bool bold = true,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontWeight: bold ? FontWeight.bold : FontWeight.w500,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : AppColors.canvas;
    final cardColor = theme.cardColor;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.03);

    final today = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).toString().substring(0, 10);

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: Column(
          children: [
            // ---- Header ----
            AppBrandHeader(child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              decoration: const BoxDecoration(
                color: AppColors.brand,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(24),
                  bottomRight: Radius.circular(24),
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.ink.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(Icons.arrow_back,
                          color: AppColors.ink, size: 22),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('My Appointment',
                          style: TextStyle(
                              color: AppColors.ink,
                              fontWeight: FontWeight.bold,
                              fontSize: 18)),
                      Text('DocQue',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            )),
            Expanded(
              child: StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('clinic')
                    .doc(widget.clinicId)
                    .collection('alerts')
                    .doc('delay')
                    .snapshots(),
                builder: (context, alertSnapshot) {
                  return StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('clinic')
                        .doc(widget.clinicId)
                        .collection('bookings')
                        .where('date', isEqualTo: today)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.wifi_off,
                                  color: Colors.grey, size: 48),
                              SizedBox(height: 16),
                              Text('Could not load the queue',
                                  style: TextStyle(
                                      color: Colors.grey, fontSize: 16)),
                              SizedBox(height: 8),
                              Text(
                                  'Check your connection and reopen your appointment',
                                  style: TextStyle(
                                      color: Colors.grey, fontSize: 13)),
                            ],
                          ),
                        );
                      }

                      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                      final allDocs =
                          snapshot.hasData ? snapshot.data!.docs : [];
                      final doneCount = allDocs
                          .where((d) =>
                              d['status'] == 'done' ||
                              d['status'] == 'noshow')
                          .length;

                      String myStatus = 'waiting';
                      String? ownBookingId;
                      Map<String, dynamic>? ownBooking;
                      int myToken = widget.yourToken;
                      bool leaveAlertEnabled = false;
                      final user = FirebaseAuth.instance.currentUser;
                      for (final d in allDocs) {
                        final expectedId = widget.bookingId ?? _resolvedBookingId;
                        if (expectedId != null ? d.id == expectedId : (d['token'] as int?) == widget.yourToken) {
                          myStatus = d['status'] as String;
                          final data = d.data() as Map<String, dynamic>?;
                          final owner = data?['ownerUid'];
                          if (user != null && (owner != null ? owner == user.uid : '+91${data?['phone']}' == user.phoneNumber)) {
                            ownBookingId = d.id;
                            _resolvedBookingId = d.id;
                            ownBooking = data;
                            myToken = (data?['token'] as int?) ?? widget.yourToken;
                            leaveAlertEnabled = data?['travelReminderEnabled'] == true;
                          }
                          break;
                        }
                      }

                      if (widget.bookingId != null && ownBookingId == null) {
                        return const Center(child: Padding(padding: EdgeInsets.all(24),
                          child: Text('This appointment is unavailable for today or belongs to another account. Open Appointments for your booking history.')));
                      }
                      final myBookingDone =
                          myStatus == 'done' || myStatus == 'noshow';
                      final myBookingCancelled = myStatus == 'cancelled';

                      // "Now serving" and "tokens ahead" derive from the
                      // actual set of waiting tokens, so cancellations and
                      // no-shows don't break the queue position.
                      final waitingTokens = allDocs
                          .where((d) => d['status'] == 'waiting')
                          .map((d) => d['token'] as int)
                          .toList()
                        ..sort();

                      final currentToken = waitingTokens.isNotEmpty
                          ? waitingTokens.first
                          : doneCount;
                      final hasStarted = doneCount > 0;
                      final tokensAhead = waitingTokens
                          .where((t) => t < myToken)
                          .length;

                      int avgMins = 10;
                      if (snapshot.hasData) {
                        final doneDocs = snapshot.data!.docs
                            .where((d) =>
                                d['status'] == 'done' &&
                                d.data().toString().contains('doneAt'))
                            .toList();
                        if (doneDocs.length >= 2) {
                          final times = doneDocs
                              .where((d) => d['doneAt'] != null)
                              .map((d) => (d['doneAt'] as Timestamp).toDate())
                              .toList();
                          times.sort();
                          if (times.length >= 2) {
                            final totalMins =
                                times.last.difference(times.first).inMinutes;
                            avgMins = (totalMins / (times.length - 1))
                                .round()
                                .clamp(5, 30);
                          }
                        }
                      }

                      final waitMinutes = tokensAhead * avgMins;

                      // Reads delayMinutes directly instead of parsing the
                      // free-text alert message.
                      int delayMins = 0;
                      if (alertSnapshot.hasData &&
                          alertSnapshot.data!.exists &&
                          alertSnapshot.data!['active'] == true &&
                          alertSnapshot.data!['date'] == today) {
                        final data = alertSnapshot.data!.data()
                            as Map<String, dynamic>?;
                        delayMins = (data?['delayMinutes'] ?? 0) as int;
                      }

                      final arrivalTime =
                          _getArrivalTime(tokensAhead, avgMins, delayMins);
                      final isMyTurn = ownBookingId != null && tokensAhead <= 0 &&
                          !myBookingDone &&
                          !myBookingCancelled;
                      final isNext = ownBookingId != null && tokensAhead == 1 &&
                          !myBookingDone &&
                          !myBookingCancelled;

                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            if (myBookingDone)
                              _banner(
                                icon: myStatus == 'noshow' ? Icons.event_busy_outlined : Icons.check_circle,
                                text: myStatus == 'noshow'
                                    ? 'Your token was missed. You can request to rejoin below; reception will decide.'
                                    : 'Your appointment is completed!',
                                color: myStatus == 'noshow' ? Colors.orange : Colors.green,
                              ),

                            if (myBookingCancelled)
                              _banner(
                                icon: Icons.cancel,
                                text: 'Your booking has been cancelled.',
                                color: Colors.red,
                              ),

                            if (alertSnapshot.hasData &&
                                alertSnapshot.data!.exists &&
                                alertSnapshot.data!['active'] == true &&
                                alertSnapshot.data!['date'] == today)
                              _banner(
                                icon: Icons.warning_amber_rounded,
                                text: '${alertSnapshot.data!['message']}',
                                color: Colors.orange,
                              ),

                            if (isMyTurn)
                              _banner(
                                icon: Icons.campaign,
                                text: "It's your turn! Please go in now.",
                                color: Colors.blue,
                              ),

                            if (isNext)
                              _banner(
                                icon: Icons.notifications_active,
                                text:
                                    'You are next! Please make your way to the clinic.',
                                color: Colors.green,
                              ),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: myBookingCancelled
                                    ? Colors.grey
                                    : AppColors.brand,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: ((myBookingCancelled || myBookingDone)
                                            ? Colors.grey
                                            : _kPrimary)
                                        .withValues(alpha: 0.25),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    myBookingCancelled ? 'Booking cancelled'
                                        : myStatus == 'noshow' ? 'Token missed'
                                        : myBookingDone ? 'Visit completed' : 'Estimated turn',
                                    style: const TextStyle(
                                        color: AppColors.muted, fontSize: 14),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    (myBookingCancelled || myBookingDone)
                                        ? '—'
                                        : isMyTurn
                                            ? 'Go Now!'
                                            : arrivalTime,
                                    style: const TextStyle(
                                        color: AppColors.ink,
                                        fontSize: 42,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    myStatus == 'noshow'
                                        ? 'A new token is assigned only after reception approves'
                                        : (myBookingCancelled || myBookingDone)
                                        ? 'You can book another appointment from Home'
                                        : isMyTurn
                                            ? 'Your turn is now'
                                            : 'Estimated wait: ~$waitMinutes minutes',
                                    style: const TextStyle(
                                        color: AppColors.muted, fontSize: 13.5),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: cardColor,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: shadowColor,
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceAround,
                                children: [
                                  Column(
                                    children: [
                                      Text('Now serving',
                                          style: TextStyle(
                                              color: subTextColor,
                                              fontSize: 12.5)),
                                      const SizedBox(height: 4),
                                      MotionSwap(child: Text(key: ValueKey(currentToken), 
                                        hasStarted ? '#$currentToken' : '-',
                                        style: const TextStyle(
                                            fontSize: 30,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.brandInk),
                                      )),
                                    ],
                                  ),
                                  Container(
                                      width: 1, height: 46, color: dividerColor),
                                  Column(
                                    children: [
                                      Text('Your token',
                                          style: TextStyle(
                                              color: subTextColor,
                                              fontSize: 12.5)),
                                      const SizedBox(height: 4),
                                      MotionSwap(child: Text(key: ValueKey(myToken), 
                                        '#$myToken',
                                        style: TextStyle(
                                            fontSize: 30,
                                            fontWeight: FontWeight.bold,
                                            color: myBookingCancelled
                                                ? Colors.grey
                                                : _kPrimary),
                                      )),
                                    ],
                                  ),
                                  Container(
                                      width: 1, height: 46, color: dividerColor),
                                  Column(
                                    children: [
                                      Text('Ahead',
                                          style: TextStyle(
                                              color: subTextColor,
                                              fontSize: 12.5)),
                                      const SizedBox(height: 4),
                                      Text(
                                        (myBookingCancelled || myBookingDone)
                                            ? '-'
                                            : '${tokensAhead < 0 ? 0 : tokensAhead}',
                                        style: const TextStyle(
                                            fontSize: 30,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.green),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.green.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                    color:
                                        Colors.green.withValues(alpha: 0.3)),
                              ),
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.circle,
                                      color: Colors.green, size: 10),
                                  SizedBox(width: 8),
                                  Text('Live — updates automatically',
                                      style: TextStyle(
                                          color: Colors.green,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14.5)),
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),



                            if (ownBookingId != null && ownBooking != null)
                              AppointmentAttendanceCard(key: ValueKey('attendance-$ownBookingId'),
                                clinicId: widget.clinicId, bookingId: ownBookingId, booking: ownBooking),
                            if (myStatus == 'waiting' && ownBookingId != null) ...[
                              TravelPlanCard(key: ValueKey(ownBookingId), clinicId: widget.clinicId, bookingId: ownBookingId,
                                waitMinutes: waitMinutes + delayMins, alertsEnabled: leaveAlertEnabled),
                              const SizedBox(height: 16),
                            ],
                            if (!myBookingDone && !myBookingCancelled && ownBookingId != null)
                              SizedBox(
                                width: double.infinity,
                                height: 56,
                                child: MotionPress(child: OutlinedButton.icon(
                                  onPressed: _isCancelling
                                      ? null
                                      : () => _cancelBooking(context, today),
                                  icon: const Icon(Icons.cancel_outlined,
                                      color: Colors.red),
                                  label: const Text('Cancel My Booking',
                                      style: TextStyle(color: Colors.red)),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(color: Colors.red),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                )),
                              ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _cancelBooking(BuildContext context, String today) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel Booking?'),
        content: const Text(
            'Are you sure you want to cancel your appointment?'),
        actions: [
          MotionPress(child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('No, keep it'),
          )),
          MotionPress(child: ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              if (_isCancelling) return;
              setState(() => _isCancelling = true);

              try {
                final bookingId = widget.bookingId ?? _resolvedBookingId;
                if (bookingId == null) throw StateError('Appointment unavailable');
                final bookingRef = FirebaseFirestore.instance.collection('clinic')
                    .doc(widget.clinicId).collection('bookings').doc(bookingId);
                await FirebaseFirestore.instance.runTransaction((transaction) async {
                  final current = (await transaction.get(bookingRef)).data();
                  final user = FirebaseAuth.instance.currentUser;
                  if (current == null || user == null || current['date'] != today || current['status'] != 'waiting' ||
                      (current['ownerUid'] != null ? current['ownerUid'] != user.uid : '+91${current['phone']}' != user.phoneNumber)) {
                    throw StateError('Appointment changed. Refresh before cancelling.');
                  }
                  transaction.update(bookingRef, {'status': 'cancelled'});
                });

                // Only clear the cached "my last booking" keys if they
                // were pointing at THIS booking. If they point at a
                // different (still-active) booking on this phone — e.g.
                // a family member booked afterward — leave them alone so
                // that booking's cached state isn't wiped out too.
                final prefs = await SharedPreferences.getInstance();
                if (prefs.getString('myBookingId') == bookingId) {
                  await prefs.remove('myToken');
                  await prefs.remove('mySlot');
                  await prefs.remove('myDate');
                  await prefs.remove('myClinicId');
                  await prefs.remove('myBookingId');
                }
                // NOTE: 'myName' is intentionally NOT cleared here — it's
                // now the user's persistent profile name (editable in
                // ProfileScreen), not just booking-specific state.

                if (!mounted) return;
                setState(() => _isCancelling = false);

                Navigator.popUntil(context, (route) {
                  return route.settings.name == '/home' || route.isFirst;
                });

                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('Booking cancelled successfully')),
                );
              } catch (e) {
                if (!mounted) return;
                setState(() => _isCancelling = false);
                String message = 'Failed to cancel. Please try again.';
                if (e.toString().contains('permission-denied')) {
                  message = 'Permission denied. Please login again.';
                } else if (e.toString().contains('network')) {
                  message = 'No internet. Please check your connection.';
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(message)),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Yes, cancel',
                style: TextStyle(color: Colors.white)),
          )),
        ],
      ),
    );
  }
}
