import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kPrimary = Color(0xFF008B8B);

class TokenScreen extends StatefulWidget {
  final int yourToken;
  final String clinicId;

  const TokenScreen(
      {super.key, required this.yourToken, required this.clinicId});

  @override
  State<TokenScreen> createState() => _TokenScreenState();
}

class _TokenScreenState extends State<TokenScreen> {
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
        borderRadius: BorderRadius.circular(14),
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
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF4F6FA);
    final cardColor = theme.cardColor;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.05);

    final today = DateTime.now().toString().substring(0, 10);

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: Column(
          children: [
            // ---- Header ----
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              decoration: const BoxDecoration(
                color: _kPrimary,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.arrow_back,
                          color: Colors.white, size: 22),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('My Appointment',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 18)),
                      Text('DocQue',
                          style: TextStyle(
                              color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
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
                              Text('No internet connection',
                                  style: TextStyle(
                                      color: Colors.grey, fontSize: 16)),
                              SizedBox(height: 8),
                              Text(
                                  'Queue will update when connection is restored',
                                  style: TextStyle(
                                      color: Colors.grey, fontSize: 13)),
                            ],
                          ),
                        );
                      }

                      final allDocs =
                          snapshot.hasData ? snapshot.data!.docs : [];
                      final doneCount = allDocs
                          .where((d) =>
                              d['status'] == 'done' ||
                              d['status'] == 'noshow')
                          .length;

                      String myStatus = 'waiting';
                      for (final d in allDocs) {
                        if ((d['token'] as int?) == widget.yourToken) {
                          myStatus = d['status'] as String;
                          break;
                        }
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
                          .where((t) => t < widget.yourToken)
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
                      final isMyTurn = tokensAhead <= 0 &&
                          !myBookingDone &&
                          !myBookingCancelled;
                      final isNext = tokensAhead == 1 &&
                          !myBookingDone &&
                          !myBookingCancelled;

                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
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
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: myBookingCancelled
                                    ? Colors.grey
                                    : _kPrimary,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: (myBookingCancelled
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
                                    myBookingCancelled
                                        ? 'Booking Cancelled'
                                        : 'Suggested Arrival Time',
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 14),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    myBookingCancelled
                                        ? '—'
                                        : isMyTurn
                                            ? 'Go Now!'
                                            : arrivalTime,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 46,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    myBookingCancelled
                                        ? 'Book a new appointment to rejoin the queue'
                                        : isMyTurn
                                            ? 'Your turn is now'
                                            : 'Estimated wait: ~$waitMinutes minutes',
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 13.5),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(22),
                              decoration: BoxDecoration(
                                color: cardColor,
                                borderRadius: BorderRadius.circular(18),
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
                                      Text('Now Serving',
                                          style: TextStyle(
                                              color: subTextColor,
                                              fontSize: 12.5)),
                                      const SizedBox(height: 4),
                                      Text(
                                        hasStarted ? '#$currentToken' : '-',
                                        style: const TextStyle(
                                            fontSize: 30,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.orange),
                                      ),
                                    ],
                                  ),
                                  Container(
                                      width: 1, height: 46, color: dividerColor),
                                  Column(
                                    children: [
                                      Text('Your Token',
                                          style: TextStyle(
                                              color: subTextColor,
                                              fontSize: 12.5)),
                                      const SizedBox(height: 4),
                                      Text(
                                        '#${widget.yourToken}',
                                        style: TextStyle(
                                            fontSize: 30,
                                            fontWeight: FontWeight.bold,
                                            color: myBookingCancelled
                                                ? Colors.grey
                                                : _kPrimary),
                                      ),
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
                                        myBookingCancelled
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
                                borderRadius: BorderRadius.circular(14),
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

                            if (myBookingDone)
                              _banner(
                                icon: Icons.check_circle,
                                text: 'Your appointment is completed!',
                                color: Colors.green,
                              ),

                            if (!myBookingDone && !myBookingCancelled)
                              SizedBox(
                                width: double.infinity,
                                height: 56,
                                child: OutlinedButton.icon(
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
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('No, keep it'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              if (_isCancelling) return;
              setState(() => _isCancelling = true);

              try {
                // IMPORTANT: don't trust a single cached 'myBookingId' from
                // SharedPreferences here. A phone can have multiple active
                // bookings today (e.g. one person booking for several
                // family members), and that cached value only ever points
                // at whichever booking was created MOST RECENTLY on this
                // device — not necessarily the one shown on this screen.
                // Using it directly would silently cancel the wrong
                // person's appointment. Instead, look up the booking doc
                // that actually matches THIS screen's token.
                final bookingQuery = await FirebaseFirestore.instance
                    .collection('clinic')
                    .doc(widget.clinicId)
                    .collection('bookings')
                    .where('date', isEqualTo: today)
                    .where('token', isEqualTo: widget.yourToken)
                    .where('status', isEqualTo: 'waiting')
                    .limit(1)
                    .get();

                if (bookingQuery.docs.isEmpty) {
                  if (!mounted) return;
                  setState(() => _isCancelling = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'Could not find this booking. It may have already been updated.')),
                  );
                  return;
                }

                final bookingDoc = bookingQuery.docs.first;
                await bookingDoc.reference.update({'status': 'cancelled'});

                // Only clear the cached "my last booking" keys if they
                // were pointing at THIS booking. If they point at a
                // different (still-active) booking on this phone — e.g.
                // a family member booked afterward — leave them alone so
                // that booking's cached state isn't wiped out too.
                final prefs = await SharedPreferences.getInstance();
                if (prefs.getString('myBookingId') == bookingDoc.id) {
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
          ),
        ],
      ),
    );
  }
}