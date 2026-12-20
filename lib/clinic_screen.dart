import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'booking_screen.dart';
import 'token_screen.dart';

const _kPrimary = AppColors.brandInk;

class ClinicScreen extends StatefulWidget {
  final String phone;
  final String clinicName;
  final String doctorName;
  final String specialty;
  final String location;
  final String timing;
  final String clinicId;
  final int openHour;
  final int closeHour;
  final int consultationFee;
  final int bookingFee;
  final bool reviewMode;
  final ValueChanged<String>? onReviewBooked;

  const ClinicScreen({
    super.key,
    required this.phone,
    required this.clinicName,
    required this.doctorName,
    required this.specialty,
    required this.location,
    required this.timing,
    required this.clinicId,
    this.openHour = 9,
    this.closeHour = 18,
    this.consultationFee = 0,
    this.bookingFee = 19,
    this.reviewMode = false,
    this.onReviewBooked,
  });

  @override
  State<ClinicScreen> createState() => _ClinicScreenState();
}

class _ClinicScreenState extends State<ClinicScreen> {
  String get _today => DateFormat('yyyy-MM-dd').format(DateTime.now());

  String _initials(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts[0].substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  String _formatHour(int hour) {
    final h = hour % 24;
    final period = h >= 12 ? 'PM' : 'AM';
    final display = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$display:00 $period';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : AppColors.canvas;
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.03);

    final today = _today;
    final now = DateTime.now();
    final isClosed =
        now.hour < widget.openHour || now.hour >= widget.closeHour;

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ---- Header ----
              AppBrandHeader(child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
                        if (isClosed) ...[
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.circle,
                                    color: Colors.redAccent, size: 8),
                                SizedBox(width: 6),
                                Text(
                                  'Closed',
                                  style: TextStyle(
                                    color: AppColors.ink,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Center(
                            child: Text(
                              _initials(
                                widget.doctorName.isNotEmpty
                                    ? widget.doctorName
                                    : widget.clinicName,
                              ),
                              style: TextStyle(
                                color: AppColors.brandInk,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.clinicName,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.doctorName,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  color: AppColors.ink,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (widget.specialty.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      widget.specialty,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppColors.ink,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined,
                            color: AppColors.muted, size: 16),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.location,
                            style: const TextStyle(
                                color: AppColors.muted, fontSize: 13),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Icon(Icons.access_time,
                            color: AppColors.muted, size: 16),
                        const SizedBox(width: 4),
                        Text(
                          widget.timing,
                          style: const TextStyle(
                              color: AppColors.muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                ),
              )),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isClosed)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: Colors.red.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline,
                                color: Colors.red.shade600, size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Clinic is currently closed. Opens at ${_formatHour(widget.openHour)}',
                                style: TextStyle(
                                  color: Colors.red.shade700,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Review uses fictional data and never queries patient queues.
                    if (widget.reviewMode)
                      const ListTile(title: Text('Live Queue'), subtitle: Text('Sample queue · 3 waiting')),
                    // Live queue status
                    if (!widget.reviewMode) StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('clinic')
                          .doc(widget.clinicId)
                          .collection('bookings')
                          .where('date', isEqualTo: today)
                          .where('status', whereIn: ['waiting', 'done'])
                          .snapshots(),
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Colors.red.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: Colors.red.withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.wifi_off,
                                    color: Colors.red.shade600),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Unable to load queue. Check your connection.',
                                    style: TextStyle(
                                      color: Colors.red.shade700,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        final allBookings =
                            snapshot.hasData ? snapshot.data!.docs : [];
                        final doneCount = allBookings
                            .where((b) => b['status'] == 'done')
                            .length;

                        final waitingTokens = allBookings
                            .where((b) => b['status'] == 'waiting')
                            .map((b) => b['token'] as int)
                            .toList()
                          ..sort();
                        final waitingCount = waitingTokens.length;
                        final currentToken = waitingTokens.isNotEmpty
                            ? waitingTokens.first
                            : doneCount;

                        return Container(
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
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.groups_outlined,
                                      color: Theme.of(context).colorScheme.primary, size: 18),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Live Queue',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: textColor,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceAround,
                                children: [
                                  Column(
                                    children: [
                                      Text(
                                        allBookings.isEmpty
                                            ? '-'
                                            : '$currentToken',
                                        style: TextStyle(
                                          fontSize: 34,
                                          fontWeight: FontWeight.bold,
                                          color: Theme.of(context).colorScheme.primary,
                                        ),
                                      ),
                                      Text(
                                        'Now Serving',
                                        style: TextStyle(
                                          color: subTextColor,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Container(
                                      width: 1,
                                      height: 46,
                                      color: dividerColor),
                                  Column(
                                    children: [
                                      Text(
                                        '$waitingCount',
                                        style: const TextStyle(
                                          fontSize: 34,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.orange,
                                        ),
                                      ),
                                      Text(
                                        'Waiting',
                                        style: TextStyle(
                                          color: subTextColor,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Container(
                                      width: 1,
                                      height: 46,
                                      color: dividerColor),
                                  Column(
                                    children: [
                                      Text(
                                        '~${waitingCount * 10}+ min',
                                        style: const TextStyle(
                                          fontSize: 24,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.green,
                                        ),
                                      ),
                                      Text(
                                        'Est. Wait',
                                        style: TextStyle(
                                          color: subTextColor,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    // Your bookings today (family phone can have several)
                    if (!widget.reviewMode) StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('clinic')
                          .doc(widget.clinicId)
                          .collection('bookings')
                          .where('date', isEqualTo: today)
                          .where('phone', isEqualTo: widget.phone)
                          .where('status', isEqualTo: 'waiting')
                          .snapshots(),
                      builder: (context, snapshot) {
                        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                          return const SizedBox.shrink();
                        }

                        final myBookings = snapshot.data!.docs;

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                myBookings.length > 1
                                    ? 'Your bookings today'
                                    : 'Your booking today',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: subTextColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              ...myBookings.map((doc) {
                                final data = doc.data() as Map;
                                final token = data['token'] as int;
                                final name =
                                    data['name'] as String? ?? 'Patient';
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: GestureDetector(
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => TokenScreen(
                                            yourToken: token,
                                            clinicId: widget.clinicId,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: Colors.green.shade600,
                                        borderRadius:
                                            BorderRadius.circular(16),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.green.shade600
                                                .withValues(alpha: 0.25),
                                            blurRadius: 12,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.confirmation_number,
                                            color: Colors.white,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              '$name — Token #$token — Track Queue',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          const Icon(
                                            Icons.arrow_forward_ios,
                                            color: Colors.white,
                                            size: 16,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        );
                      },
                    ),

                    // Always available — shared phones can book multiple people
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: MotionPress(child: ElevatedButton.icon(
                        onPressed: () {
                          final hour = DateTime.now().hour;

                          if (hour < widget.openHour ||
                              hour >= widget.closeHour) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Clinic is closed. Booking available '
                                  '${_formatHour(widget.openHour)} – ${_formatHour(widget.closeHour)}',
                                ),
                              ),
                            );
                            return;
                          }

                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => BookingScreen(
                                phone: widget.phone,
                                reviewMode: widget.reviewMode,
                                onReviewBooked: widget.onReviewBooked,
                                clinicId: widget.clinicId,
                                clinicName: widget.clinicName,
                                doctorName: widget.doctorName,
                                specialty: widget.specialty,
                                consultationFee: widget.consultationFee,
                                bookingFee: widget.bookingFee,
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.add),
                        label: const Text(
                          'Book Appointment',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.brand,
                          foregroundColor: AppColors.ink,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      )),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}