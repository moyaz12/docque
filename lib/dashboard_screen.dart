import 'clinic_hours.dart';
import 'appointment_attendance.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'dart:io';

const _kPrimary = AppColors.brandInk;

class DashboardScreen extends StatefulWidget {
  final String clinicId;
  final String staffName;
  final FirebaseApp staffApp;

  const DashboardScreen({
    super.key,
    required this.clinicId,
    required this.staffName,
    required this.staffApp,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final FirebaseFirestore _firestore =
      FirebaseFirestore.instanceFor(app: widget.staffApp);
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  String get _today => clinicToday();

  @override
  void initState() {
    super.initState();
    _resetStaleAlert();
  }

  void _resetStaleAlert() {
    final today = _today;
    _firestore
        .collection('clinic')
        .doc(widget.clinicId)
        .collection('alerts')
        .doc('delay')
        .get()
        .then((doc) {
      if (doc.exists && doc['date'] != today) {
        doc.reference.update({'active': false});
      }
    }).catchError((e) {
      debugPrint('[Dashboard] resetStaleAlert failed: $e');
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : AppColors.canvas;
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;
    final hintColor = isDark ? Colors.grey.shade500 : Colors.grey.shade400;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.03);
    final inactiveCardColor =
        isDark ? Colors.grey.shade800 : Colors.grey.shade100;
    final inactiveBorderColor =
        isDark ? Colors.grey.shade700 : Colors.grey.shade300;
    final inactiveTokenColor =
        isDark ? Colors.grey.shade600 : Colors.grey.shade300;

    final today = _today;
    final now = clinicNow();
    final timeString =
        '${now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour)}:${now.minute.toString().padLeft(2, '0')} ${now.hour >= 12 ? 'PM' : 'AM'}';
    final dateString = '${now.day}/${now.month}/${now.year}';

    return Scaffold(
      backgroundColor: scaffoldBg,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.brand,
        icon: const Icon(Icons.person_add, color: AppColors.ink),
        label: const Text('Add Walk-in', style: TextStyle(color: AppColors.ink)),
        onPressed: () => _addWalkIn(context, today),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              decoration: const BoxDecoration(
                color: AppColors.brand,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(24),
                  bottomRight: Radius.circular(24),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(Icons.arrow_back,
                              color: AppColors.ink, size: 22),
                        ),
                      ),
                      const Spacer(),
                      StreamBuilder<DocumentSnapshot>(
                        stream: _firestore
                            .collection('clinic')
                            .doc(widget.clinicId)
                            .collection('alerts')
                            .doc('delay')
                            .snapshots(),
                        builder: (context, snapshot) {
                          final isActive = snapshot.hasData &&
                              snapshot.data!.exists &&
                              snapshot.data!['active'] == true &&
                              snapshot.data!['date'] == today;
                          if (isActive) {
                            return _HeaderIconButton(
                              icon: Icons.cancel,
                              tooltip: 'Clear Delay Alert',
                              iconColor: Colors.orangeAccent,
                              onPressed: () async {
                                try {
                                  await _firestore
                                      .collection('clinic')
                                      .doc(widget.clinicId)
                                      .collection('alerts')
                                      .doc('delay')
                                      .update({'active': false});
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('Delay alert cleared')),
                                  );
                                } catch (e) {
                                  debugPrint(
                                      '[Dashboard] clear delay alert failed: $e');
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Failed to clear alert. Check your connection.'),
                                    ),
                                  );
                                }
                              },
                            );
                          }
                          return const SizedBox();
                        },
                      ),
                      _HeaderIconButton(
                        icon: Icons.access_time,
                        tooltip: 'Send Delay Alert',
                        onPressed: () => _showDelayAlert(context, today),
                      ),
                      const SizedBox(width: 8),
                      _HeaderIconButton(
                        icon: Icons.logout,
                        tooltip: 'Staff Logout',
                        onPressed: () async {
                          try {
                            final staffAuth =
                                FirebaseAuth.instanceFor(app: widget.staffApp);
                            await staffAuth.signOut();
                            await widget.staffApp.delete();
                          } catch (e) {
                            debugPrint('[Dashboard] logout failed: $e');
                          }
                          if (!context.mounted) return;
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Staff Dashboard',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${widget.staffName} · $dateString $timeString',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            ),
            Expanded(
              child: StreamBuilder<QuerySnapshot>(
                stream: _firestore
                    .collection('clinic')
                    .doc(widget.clinicId)
                    .collection('bookings')
                    .where('date', isEqualTo: today)
                    .where('status',
                        whereIn: ['waiting', 'done', 'noshow', 'cancelled'])
                    .snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.wifi_off, color: Colors.grey, size: 48),
                          SizedBox(height: 16),
                          Text(
                            'Connection error',
                            style: TextStyle(
                              color: Colors.grey,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Check your internet and try again',
                            style: TextStyle(color: Colors.grey, fontSize: 13),
                          ),
                        ],
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final bookings = snapshot.data!.docs;
                  bookings.sort((a, b) =>
                      (a['token'] as int).compareTo(b['token'] as int));

                  final query = _searchQuery.trim().toLowerCase();
                  final visibleBookings = query.isEmpty
                      ? bookings
                      : bookings.where((b) {
                          final name =
                              (b['name'] ?? '').toString().toLowerCase();
                          final token = b['token'].toString();
                          return name.contains(query) || token == query;
                        }).toList();

                  final waiting = bookings
                      .where((b) => b['status'] == 'waiting')
                      .toList();
                  final done =
                      bookings.where((b) => b['status'] == 'done').toList();
                  final noshow = bookings
                      .where((b) => b['status'] == 'noshow')
                      .toList();

                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 16),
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
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _StatCard(
                                label: 'Total',
                                value:
                                    '${waiting.length + done.length + noshow.length}',
                                color: Colors.blue,
                              ),
                              _StatCard(
                                label: 'Waiting',
                                value: '${waiting.length}',
                                color: Colors.orange,
                              ),
                              _StatCard(
                                label: 'Done',
                                value: '${done.length}',
                                color: Colors.green,
                              ),
                              _StatCard(
                                label: 'No-show',
                                value: '${noshow.length}',
                                color: Colors.red,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: Container(
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: shadowColor,
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: TextField(
                            controller: _searchController,
                            style: TextStyle(color: textColor),
                            onChanged: (value) =>
                                setState(() => _searchQuery = value),
                            decoration: InputDecoration(
                              hintText: 'Search by name or token...',
                              hintStyle: TextStyle(color: hintColor),
                              prefixIcon:
                                  Icon(Icons.search, color: Theme.of(context).colorScheme.primary),
                              suffixIcon: _searchQuery.isEmpty
                                  ? null
                                  : MotionPress(child: IconButton(
                                      icon: const Icon(Icons.clear,
                                          color: Colors.grey),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )),
                              filled: true,
                              fillColor: cardColor,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (waiting.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 56,
                                  child: MotionPress(child: ElevatedButton.icon(
                                    onPressed: () {
                                      showDialog(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: const Text('Mark as Done?'),
                                          content: Text(
                                            'Mark #${waiting.first['token']} ${waiting.first['name']} as done?',
                                          ),
                                          actions: [
                                            MotionPress(child: TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context),
                                              child: const Text('Cancel'),
                                            )),
                                            MotionPress(child: ElevatedButton(
                                              onPressed: () async {
                                                Navigator.pop(context);
                                                try {
                                                  final doc = await _firestore
                                                      .collection('clinic')
                                                      .doc(widget.clinicId)
                                                      .collection('bookings')
                                                      .doc(waiting.first.id)
                                                      .get();
                                                  if (doc['status'] !=
                                                      'waiting') {
                                                    return;
                                                  }
                                                  await _firestore
                                                      .collection('clinic')
                                                      .doc(widget.clinicId)
                                                      .collection('bookings')
                                                      .doc(waiting.first.id)
                                                      .update({
                                                    'status': 'done',
                                                    'doneAt': FieldValue
                                                        .serverTimestamp(),
                                                  });
                                                } catch (e) {
                                                  debugPrint(
                                                      '[Dashboard] mark done failed: $e');
                                                  if (!context.mounted) {
                                                    return;
                                                  }
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                          'Failed to update. Check your internet connection.'),
                                                    ),
                                                  );
                                                }
                                              },
                                              style: ElevatedButton.styleFrom(
                                                  backgroundColor:
                                                      Colors.green),
                                              child: const Text(
                                                'Yes, Done',
                                                style: TextStyle(
                                                    color: AppColors.ink),
                                              ),
                                            )),
                                          ],
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.check),
                                    label: Text(
                                      'Done — #${waiting.first['token']} ${waiting.first['name']}',
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.green,
                                      foregroundColor: AppColors.ink,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  )),
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                height: 56,
                                child: MotionPress(child: ElevatedButton.icon(
                                  onPressed: () {
                                    showDialog(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text('Mark as No-show?'),
                                        content: Text(
                                          'Mark #${waiting.first['token']} ${waiting.first['name']} as no-show? This removes the token from the waiting queue and alerts the patient if notifications are enabled.',
                                        ),
                                        actions: [
                                          MotionPress(child: TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context),
                                            child: const Text('Cancel'),
                                          )),
                                          MotionPress(child: ElevatedButton(
                                            onPressed: () async {
                                              Navigator.pop(context);
                                              try {
                                                await _updateBookingStatus(context, waiting.first, 'noshow');
                                              } catch (e) {
                                                debugPrint(
                                                    '[Dashboard] mark noshow failed: $e');
                                                if (!context.mounted) {
                                                  return;
                                                }
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                        'Failed to update. Check your internet connection.'),
                                                  ),
                                                );
                                              }
                                            },
                                            style: ElevatedButton.styleFrom(
                                                backgroundColor: Colors.red),
                                            child: const Text(
                                              'Yes, No-show',
                                              style: TextStyle(
                                                  color: AppColors.ink),
                                            ),
                                          )),
                                        ],
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.person_off),
                                  label: const Text('No-show'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.red,
                                    foregroundColor: AppColors.ink,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                )),
                              ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: visibleBookings.isEmpty
                            ? Center(
                                child: Text(
                                  query.isEmpty
                                      ? 'No bookings today'
                                      : 'No matches for "$_searchQuery"',
                                  style: TextStyle(color: subTextColor),
                                ),
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                itemCount: visibleBookings.length,
                                itemBuilder: (context, index) {
                                  final booking = visibleBookings[index];
                                  final status = booking['status'];

                                  Color statusColor = Colors.blue;
                                  String statusText = 'Waiting';
                                  if (status == 'done') {
                                    statusColor = Colors.green;
                                    statusText = 'Done ✓';
                                  } else if (status == 'noshow') {
                                    statusColor = Colors.red;
                                    statusText = 'No-show';
                                  } else if (status == 'cancelled') {
                                    statusColor = Colors.grey;
                                    statusText = 'Cancelled ✕';
                                  }

                                  final data =
                                      booking.data() as Map<String, dynamic>;
                                  final prescriptionUrl = data['prescriptionUrl'] as String?;
                                  if (status == 'waiting' && data['checkInStatus'] == 'requested') statusText = 'Check-in requested';
                                  if (status == 'waiting' && data['checkInStatus'] == 'confirmed') statusText = 'Checked in';
                                  if (status == 'noshow' && data['rejoinStatus'] == 'requested') statusText = 'Return requested';

                                  return GestureDetector(
                                    onTap: () {
                                      if (status == 'waiting' || status == 'noshow') {
                                        _showBookingActions(context, booking);
                                      } else if (status == 'done') {
                                        _showPrescriptionActions(
                                            context, booking, prescriptionUrl);
                                      }
                                    },
                                    onLongPress: () {
                                      if (status == 'waiting') return;
                                      if (status == 'noshow') {
                                        _showBookingActions(context, booking);
                                        return;
                                      }
                                      showDialog(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: const Text('Undo?'),
                                          content: Text(
                                            'Move #${booking['token']} ${booking['name']} back to waiting?',
                                          ),
                                          actions: [
                                            MotionPress(child: TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context),
                                              child: const Text('Cancel'),
                                            )),
                                            MotionPress(child: ElevatedButton(
                                              onPressed: () async {
                                                Navigator.pop(context);
                                                try {
                                                  await _firestore
                                                      .collection('clinic')
                                                      .doc(widget.clinicId)
                                                      .collection('bookings')
                                                      .doc(booking.id)
                                                      .update({
                                                    'status': 'waiting',
                                                  });
                                                  if (!context.mounted) {
                                                    return;
                                                  }
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                          'Moved back to waiting'),
                                                    ),
                                                  );
                                                } catch (e) {
                                                  debugPrint(
                                                      '[Dashboard] undo failed: $e');
                                                  if (!context.mounted) {
                                                    return;
                                                  }
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                          'Failed to update. Check your internet connection.'),
                                                    ),
                                                  );
                                                }
                                              },
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: AppColors.brand,
                                              ),
                                              child: const Text(
                                                'Yes, Undo',
                                                style: TextStyle(
                                                    color: AppColors.ink),
                                              ),
                                            )),
                                          ],
                                        ),
                                      );
                                    },
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: status == 'waiting'
                                            ? cardColor
                                            : inactiveCardColor,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: status == 'waiting'
                                              ? _kPrimary
                                              : inactiveBorderColor,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 48,
                                            height: 48,
                                            decoration: BoxDecoration(
                                              color: status == 'waiting'
                                                  ? _kPrimary
                                                  : inactiveTokenColor,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Center(
                                              child: Text(
                                                '#${booking['token']}',
                                                style: TextStyle(
                                                  color: status == 'waiting'
                                                      ? Colors.white
                                                      : subTextColor,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 16),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  booking['name'],
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 16,
                                                    color: textColor,
                                                  ),
                                                ),
                                                Text(
                                                  booking['phone'] == 'Walk-in'
                                                      ? 'Walk-in patient'
                                                      : '+91 ${booking['phone'] ?? ''}',
                                                  style: TextStyle(
                                                    color: subTextColor,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (status == 'done' &&
                                                      prescriptionUrl != null)
                                                    Padding(
                                                      padding: EdgeInsets.only(
                                                          right: 6),
                                                      child: Icon(
                                                        Icons.description,
                                                        size: 14,
                                                        color: Theme.of(context).colorScheme.primary,
                                                      ),
                                                    ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: statusColor
                                                          .withValues(
                                                              alpha: 0.1),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              20),
                                                    ),
                                                    child: Text(
                                                      statusText,
                                                      style: TextStyle(
                                                        color: statusColor,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              if (status == 'noshow' ||
                                                  status == 'cancelled')
                                                Text(
                                                  'Long press to undo',
                                                  style: TextStyle(
                                                    color: subTextColor,
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              if (status == 'waiting')
                                                Text(
                                                  'Tap for options',
                                                  style: TextStyle(
                                                    color: subTextColor,
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              if (status == 'done')
                                                Text(
                                                  prescriptionUrl == null
                                                      ? 'Tap: prescription • Hold: undo'
                                                      : 'Tap: view Rx • Hold: undo',
                                                  style: TextStyle(
                                                    color: subTextColor,
                                                    fontSize: 10,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPrescriptionActions(
    BuildContext context,
    QueryDocumentSnapshot booking,
    String? prescriptionUrl,
  ) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.brand,
                    child: Text(
                      '#${booking['token']}',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      booking['name'],
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (prescriptionUrl != null)
              ListTile(
                leading: Icon(Icons.visibility_outlined, color: Theme.of(context).colorScheme.primary),
                title: const Text('View Prescription'),
                onTap: () {
                  Navigator.pop(context);
                  _viewPrescription(context, prescriptionUrl);
                },
              ),
            ListTile(
              leading:
                  Icon(Icons.document_scanner_outlined, color: Theme.of(context).colorScheme.primary),
              title: Text(
                prescriptionUrl == null
                    ? 'Scan & Upload Prescription'
                    : 'Replace Prescription',
              ),
              onTap: () {
                Navigator.pop(context);
                _scanAndUploadPrescription(context, booking);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _viewPrescription(BuildContext context, String url) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) return child;
                    return const Padding(
                      padding: EdgeInsets.all(48),
                      child: CircularProgressIndicator(),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => const Padding(
                    padding: EdgeInsets.all(48),
                    child: Text('Could not load prescription image.'),
                  ),
                ),
              ),
            ),
            MotionPress(child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            )),
          ],
        ),
      ),
    );
  }

  Future<void> _scanAndUploadPrescription(
    BuildContext context,
    QueryDocumentSnapshot booking,
  ) async {
    List<String>? imagesPath;
    try {
      imagesPath = await CunningDocumentScanner.getPictures(noOfPages: 1);
    } catch (e) {
      debugPrint('[Dashboard] scanner failed: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open the scanner. Check camera permission and try again.',
          ),
        ),
      );
      return;
    }

    if (imagesPath == null || imagesPath.isEmpty) return;

    final messenger =
        context.mounted ? ScaffoldMessenger.of(context) : null;

    if (context.mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => Center(
          child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary),
        ),
      );
    }

    try {
      final file = File(imagesPath.first);
      final storage = FirebaseStorage.instanceFor(app: widget.staffApp);
      final ref = storage
          .ref('prescriptions/${widget.clinicId}/${booking.id}.jpg');

      await ref.putFile(file);
      final url = await ref.getDownloadURL();

      await booking.reference.update({
        'prescriptionUrl': url,
        'prescriptionUploadedAt': FieldValue.serverTimestamp(),
      });

      if (context.mounted) {
        Navigator.pop(context); // close loading dialog
      }
      messenger?.showSnackBar(
        const SnackBar(content: Text('Prescription uploaded ✅')),
      );
    } catch (e) {
      debugPrint('[Dashboard] prescription upload failed: $e');
      if (context.mounted) {
        Navigator.pop(context);
      }
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Upload failed. Check your connection and try again.'),
        ),
      );
    }
  }

  void _showBookingActions(
    BuildContext context,
    QueryDocumentSnapshot booking,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.brand,
                    child: Text(
                      '#${booking['token']}',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      booking['name'],
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            StaffAttendanceActions(app: widget.staffApp, clinicId: widget.clinicId, bookingId: booking.id),
            if (booking['status'] == 'waiting') ListTile(
              leading: const Icon(Icons.check_circle, color: Colors.green),
              title: const Text('Mark as Done'),
              onTap: () async {
                Navigator.pop(context);
                await _updateBookingStatus(
                  context,
                  booking,
                  'done',
                  extra: {'doneAt': FieldValue.serverTimestamp()},
                );
              },
            ),
            if (booking['status'] == 'waiting') ListTile(
              leading: const Icon(Icons.person_off, color: Colors.red),
              title: const Text('Mark as No-show'),
              onTap: () async {
                Navigator.pop(context);
                await _updateBookingStatus(context, booking, 'noshow');
              },
            ),
            if (booking['status'] == 'waiting') ListTile(
              leading: const Icon(Icons.cancel_outlined, color: Colors.grey),
              title: const Text('Cancel Booking'),
              onTap: () async {
                Navigator.pop(context);
                await _updateBookingStatus(context, booking, 'cancelled');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      )),
    );
  }

  Future<void> _updateBookingStatus(
    BuildContext context,
    QueryDocumentSnapshot booking,
    String newStatus, {
    Map<String, dynamic>? extra,
  }) async {
    try {
      final reference = booking.reference;
      await _firestore.runTransaction((transaction) async {
        final current = await transaction.get(reference);
        if (!current.exists || current['status'] != 'waiting') return;
        transaction.update(reference, {
          'status': newStatus,
          if (newStatus == 'noshow') ...{'noShowAt': FieldValue.serverTimestamp(), 'rejoinStatus': 'none', 'checkInStatus': 'none'},
          if (extra != null) ...extra,
        });
      });
    } catch (e) {
      debugPrint('[Dashboard] update status failed: $e');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update. Check your internet connection.'),
        ),
      );
    }
  }

  void _showDelayAlert(BuildContext context, String today) {
    showDialog(
      context: context,
      builder: (context) {
        String selectedDelay = '10';
        return StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: const Text('Send Delay Alert'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Doctor is delayed by:'),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: ['10', '20', '30', '45', '60'].map((mins) {
                    return ChoiceChip(
                      label: Text('$mins min'),
                      selected: selectedDelay == mins,
                      onSelected: (_) => setState(() => selectedDelay = mins),
                      selectedColor: _kPrimary,
                      labelStyle: TextStyle(
                        color: selectedDelay == mins
                            ? Colors.white
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
            actions: [
              MotionPress(child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              )),
              MotionPress(child: ElevatedButton(
                onPressed: () async {
                  try {
                    await _firestore
                        .collection('clinic')
                        .doc(widget.clinicId)
                        .collection('alerts')
                        .doc('delay')
                        .set({
                      'message': 'Doctor delayed by $selectedDelay minutes',
                      'delayMinutes': int.parse(selectedDelay),
                      'date': today,
                      'active': true,
                      'updatedAt': FieldValue.serverTimestamp(),
                    });
                    if (!context.mounted) return;
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Alert sent — delayed by $selectedDelay mins',
                        ),
                      ),
                    );
                  } catch (e) {
                    debugPrint('[Dashboard] send delay alert failed: $e');
                    if (!context.mounted) return;
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Failed to send alert. Check your connection.',
                        ),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand),
                child: const Text(
                  'Send Alert',
                  style: TextStyle(color: AppColors.ink),
                ),
              )),
            ],
          ),
        );
      },
    );
  }

  void _addWalkIn(BuildContext context, String today) {
    final nameController = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Walk-in Patient'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(hintText: 'Patient name'),
        ),
        actions: [
          MotionPress(child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          )),
          MotionPress(child: ElevatedButton(
            onPressed: () async {
              final walkInName = nameController.text.trim();
              if (walkInName.isEmpty ||
                  walkInName.length < 2 ||
                  walkInName.replaceAll(' ', '').isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Please enter a valid name')),
                );
                return;
              }

              try {
                final existingWalkIn = await _firestore
                    .collection('clinic')
                    .doc(widget.clinicId)
                    .collection('bookings')
                    .where('date', isEqualTo: today)
                    .where('phone', isEqualTo: 'Walk-in')
                    .where('name', isEqualTo: walkInName)
                    .where('status', isEqualTo: 'waiting')
                    .get();

                if (existingWalkIn.docs.isNotEmpty) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('$walkInName is already in the queue!'),
                    ),
                  );
                  return;
                }

                final clinicRef =
                    _firestore.collection('clinic').doc(widget.clinicId);

                await _firestore.runTransaction((transaction) async {
                  final clinicDoc = await transaction.get(clinicRef);
                  final lastDate = clinicDoc.data()?['lastTokenDate'] ?? '';
                  int nextToken = 1;
                  if (lastDate == today) {
                    nextToken =
                        (clinicDoc.data()?['nextToken'] ?? 1) as int;
                  }
                  final newBookingRef = clinicRef.collection('bookings').doc();
                  transaction.set(newBookingRef, {
                    'name': walkInName,
                    'phone': 'Walk-in',
                    'token': nextToken,
                    'date': today,
                    'status': 'waiting',
                    'createdAt': FieldValue.serverTimestamp(),
                  });
                  transaction.update(clinicRef, {
                    'nextToken': nextToken + 1,
                    'lastTokenDate': today,
                  });
                });

                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                debugPrint('[Dashboard] add walk-in failed: $e');
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Failed to add walk-in. Please try again.'),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand),
            child: const Text('Add', style: TextStyle(color: AppColors.ink)),
          )),
        ],
      ),
    ).whenComplete(nameController.dispose);
  }
}

class _HeaderIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color iconColor;

  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          margin: const EdgeInsets.only(left: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, color: iconColor, size: 20),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatCard({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          Text(
            label,
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
      ),
    );
  }
}