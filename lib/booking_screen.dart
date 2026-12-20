import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'confirmation_screen.dart';
import 'booking_summary_sheet.dart';
import 'payment_screen.dart';

const _kPrimary = AppColors.brandInk;

class BookingScreen extends StatefulWidget {
  final String phone;
  final String clinicId;
  final String clinicName;
  final String doctorName;
  final String specialty;
  final int consultationFee; // informational — paid at clinic
  final int bookingFee; // charged online
  final bool reviewMode;
  final ValueChanged<String>? onReviewBooked;

  const BookingScreen({
    super.key,
    required this.phone,
    required this.clinicId,
    this.clinicName = '',
    this.doctorName = '',
    this.specialty = '',
    this.consultationFee = 0,
    this.bookingFee = 19,
    this.reviewMode = false,
    this.onReviewBooked,
  });

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  final TextEditingController _nameController = TextEditingController();
  bool _isLoading = false;

  // Single source of truth for "today's" date string
  String get _today => DateFormat('yyyy-MM-dd').format(DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)));

  @override
  void initState() {
    super.initState();
    if (!widget.reviewMode) _prefillName();
  }

  Future<void> _prefillName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedName = prefs.getString('myName');
      if (!mounted) return;
      if (savedName != null && savedName.isNotEmpty) {
        _nameController.text = savedName;
      }
    } catch (_) {
      // Prefill is not critical
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  // Logs the full technical detail for debugging/crash-reporting, but never
  // shows raw backend error text (error codes, permission strings, etc.) to
  // the user — that's confusing/alarming for someone who just paid.
  // TODO: wire this into your crash reporter (e.g. Crashlytics.recordError)
  // in addition to debugPrint, so failures are visible outside a dev console.
  void _logError(String context, Object error) {
    debugPrint('[BookingScreen] $context: $error');
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Opens the Booking Summary sheet after validating the name.
  Future<void> _confirmBooking() async {
    if (_isLoading) return;
    final name = _nameController.text.trim();
    if (name.length < 2 || name.length > 100) {
      _showError('Please enter a patient name between 2 and 100 characters.');
      return;
    }
    if (widget.reviewMode) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => BookingSummarySheet(
          clinicName: widget.clinicName,
          doctorName: widget.doctorName,
          specialty: widget.specialty,
          patientName: name,
          consultationFee: widget.consultationFee,
          bookingFee: widget.bookingFee,
          onConfirm: (_) async {
            if (!mounted) return;
            widget.onReviewBooked?.call(name);
            Navigator.of(context).pop();
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
      );
      return;
    }
    setState(() => _isLoading = true);
    try {
      if (await _checkExistingBooking(name)) {
        _showError('$name already has a booking today!');
        return;
      }
      final clinic = await FirebaseFirestore.instance.collection('clinic')
          .doc(widget.clinicId).get(const GetOptions(source: Source.server));
      final data = clinic.data();
      if (data == null) throw StateError('Clinic unavailable');
      final fee = data['bookingFee'] ?? 19;
      final consultation = data['consultationFee'] ?? 0;
      if (fee is! num || !fee.isFinite || fee < 1 || fee != fee.roundToDouble() ||
          consultation is! num || !consultation.isFinite || consultation < 0) {
        _showError('The clinic fee needs a check. Please contact support.');
        return;
      }
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => BookingSummarySheet(
          clinicName: widget.clinicName,
          doctorName: widget.doctorName,
          specialty: widget.specialty,
          patientName: name,
          consultationFee: consultation.toInt(),
          bookingFee: fee.toInt(),
          onConfirm: (_) => _handleConfirm(name, fee.toInt()),
        ),
      );
    } catch (e) {
      _logError('Booking summary failed', e);
      _showError('Could not load the latest booking details. Please reconnect and try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<bool> _checkExistingBooking(String name) async {
    final bookingsRef = FirebaseFirestore.instance
        .collection('clinic')
        .doc(widget.clinicId)
        .collection('bookings');

    final existing = await bookingsRef
        .where('date', isEqualTo: _today)
        .where('phone', isEqualTo: widget.phone)
        .where('status', isEqualTo: 'waiting')
        .get();

    final normalizedName = name.trim().toLowerCase();
    return existing.docs.any((doc) =>
        (doc.data()['name'] as String? ?? '').trim().toLowerCase() ==
        normalizedName);
  }

  Future<void> _handleConfirm(String name, int bookingFee) async {
    try {
      final clinicRef =
          FirebaseFirestore.instance.collection('clinic').doc(widget.clinicId);
      final bookingId = clinicRef.collection('bookings').doc().id;

      if (!mounted) return;

      // Close the summary sheet first
      Navigator.pop(context);

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentScreen(
            clinicId: widget.clinicId,
            bookingId: bookingId,
            patientName: name,
            amount: bookingFee,
            phone: widget.phone,
            onPaymentVerified: (verifiedBookingId) => _createVerifiedBooking(
              bookingId: verifiedBookingId,
              name: name,
            ),
          ),
        ),
      );
    } catch (e) {
      _logError('handleConfirm failed', e);
      _showError('Unable to start payment. Please try again.');
    }
  }

  // Read the booking already finalized by the payment backend.
  Future<void> _createVerifiedBooking({
    required String bookingId,
    required String name,
  }) async {
    final booking = await FirebaseFirestore.instance.collection('clinic')
        .doc(widget.clinicId).collection('bookings').doc(bookingId).get();
    final data = booking.data();
    if (data == null || data['paymentStatus'] != 'paid' || data['token'] is! int) {
      throw StateError('Booking confirmation is not available yet.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('myToken', data['token'] as int);
    await prefs.setString('myName', data['name'] as String);
    await prefs.setString('myDate', data['date'] as String);
    await prefs.setString('myClinicId', widget.clinicId);
    await prefs.setString('myBookingId', bookingId);
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) =>
        ConfirmationScreen(name: data['name'] as String, token: data['token'] as int)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : AppColors.canvas;
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade500 : Colors.grey.shade400;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.04);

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
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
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
                    const SizedBox(height: 16),
                    const Text(
                      'Book Appointment',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Just a couple of details and you\'re set',
                      style: TextStyle(color: AppColors.muted, fontSize: 13.5),
                    ),
                  ],
                ),
              )),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Waiting patients
                    if (!widget.reviewMode) StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('clinic')
                          .doc(widget.clinicId)
                          .collection('bookings')
                          .where('date', isEqualTo: _today)
                          .where('status', isEqualTo: 'waiting')
                          .snapshots(),
                      builder: (context, snapshot) {
                        final waiting =
                            snapshot.hasData ? snapshot.data!.docs.length : 0;
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: const BoxDecoration(
                                  color: AppColors.brand,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.people,
                                    color: Colors.white, size: 18),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '$waiting patients ahead — ~${waiting * 10} min wait',
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),

                    const SizedBox(height: 24),

                    // Name field
                    Text(
                      'Your Name',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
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
                        controller: _nameController,
                        style: TextStyle(color: textColor),
                        decoration: InputDecoration(
                          hintText: 'Enter your full name',
                          hintStyle: TextStyle(color: subTextColor),
                          prefixIcon: Icon(Icons.person_outline,
                              color: Theme.of(context).colorScheme.primary),
                          filled: true,
                          fillColor: cardColor,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Phone (read-only)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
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
                      child: Row(
                        children: [
                          Icon(Icons.phone_outlined,
                              color: Theme.of(context).colorScheme.primary, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            '+91 ${widget.phone}',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    // Confirm button
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: MotionPress(child: ElevatedButton(
                        onPressed: _isLoading ? null : _confirmBooking,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.brand,
                          foregroundColor: AppColors.ink,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: _isLoading
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  color: AppColors.ink,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : const Text(
                                'Confirm Booking',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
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