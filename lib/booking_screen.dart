import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:intl/intl.dart';
import 'confirmation_screen.dart';
import 'booking_summary_sheet.dart';
import 'payment_screen.dart';

const _kPrimary = Color(0xFF008B8B);

class BookingScreen extends StatefulWidget {
  final String phone;
  final String clinicId;
  final String clinicName;
  final String doctorName;
  final String specialty;
  final int consultationFee; // informational — paid at clinic
  final int bookingFee; // charged online

  const BookingScreen({
    super.key,
    required this.phone,
    required this.clinicId,
    this.clinicName = '',
    this.doctorName = '',
    this.specialty = '',
    this.consultationFee = 0,
    this.bookingFee = 0,
  });

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  final TextEditingController _nameController = TextEditingController();
  bool _isLoading = false;

  // Single source of truth for "today's" date string
  String get _today => DateFormat('yyyy-MM-dd').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    _prefillName();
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
  void _confirmBooking() {
    if (_isLoading) return;

    final name = _nameController.text.trim();
    if (name.isEmpty || name.length < 2 || name.replaceAll(' ', '').isEmpty) {
      _showError('Please enter a valid name');
      return;
    }

    setState(() => _isLoading = true);

    _checkExistingBooking(name).then((alreadyBooked) {
      if (!mounted) return;
      setState(() => _isLoading = false);

      if (alreadyBooked) {
        _showError('$name already has a booking today!');
        return;
      }

      showModalBottomSheet(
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
          onConfirm: (paymentMethod) => _handleConfirm(name),
        ),
      );
    }).catchError((e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _logError('checkExistingBooking failed', e);
      _showError('Unable to check existing bookings. Please try again.');
    });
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

  Future<void> _handleConfirm(String name) async {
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
            amount: widget.bookingFee,
            phone: widget.phone,
            onPaymentVerified: () => _createVerifiedBooking(
              bookingId: bookingId,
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

  // Only called after Razorpay payment is verified
  Future<void> _createVerifiedBooking({
    required String bookingId,
    required String name,
  }) async {
    if (!mounted) return;

    try {
      final today = _today;
      final clinicRef =
          FirebaseFirestore.instance.collection('clinic').doc(widget.clinicId);
      final bookingsRef = clinicRef.collection('bookings');
      final bookingRef = bookingsRef.doc(bookingId);

      // Guard against double-booking
      final existingBooking = await bookingsRef
          .where('date', isEqualTo: today)
          .where('phone', isEqualTo: widget.phone)
          .where('status', isEqualTo: 'waiting')
          .get();

      final normalizedName = name.trim().toLowerCase();
      final duplicateForThisPerson = existingBooking.docs.any((doc) =>
          (doc.data()['name'] as String? ?? '').trim().toLowerCase() ==
          normalizedName);

      if (duplicateForThisPerson) {
        throw Exception(
            '$name already has a booking today! If you were charged, please contact the clinic.');
      }

      // FCM token is optional
      String? fcmToken;
      try {
        fcmToken = await FirebaseMessaging.instance.getToken();
      } catch (e) {
        _logError('getToken failed (non-fatal)', e);
      }

      int tokenNumber = 0;

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final clinicDoc = await transaction.get(clinicRef);

        final lastDate = clinicDoc.data()?['lastTokenDate'] ?? '';
        int nextToken = 1;

        if (lastDate == today) {
          nextToken = (clinicDoc.data()?['nextToken'] ?? 1) as int;
        }

        tokenNumber = nextToken;

        // merge: true keeps any razorpayOrderId / paymentId already written
        transaction.set(
          bookingRef,
          {
            'name': name,
            'phone': widget.phone,
            'token': tokenNumber,
            'date': today,
            'status': 'waiting',
            'createdAt': FieldValue.serverTimestamp(),
            'fcmToken': fcmToken,
            'paymentMethod': 'online',
            'paymentStatus': 'paid',
            'consultationFee': widget.consultationFee,
            'bookingFee': widget.bookingFee,
          },
          SetOptions(merge: true),
        );

        transaction.update(clinicRef, {
          'nextToken': nextToken + 1,
          'lastTokenDate': today,
        });
      });

      // Persist locally
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('myToken', tokenNumber);
      await prefs.setString('myName', name);
      await prefs.setString('myDate', today);
      await prefs.setString('myClinicId', widget.clinicId);
      await prefs.setString('myBookingId', bookingId);

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ConfirmationScreen(
            name: name,
            token: tokenNumber,
          ),
        ),
      );
    } on FirebaseException catch (e) {
      // Log the technical detail (code + message) for debugging, but never
      // surface it directly to the user — a paying patient shouldn't see
      // "PERMISSION_DENIED" or "FAILED_PRECONDITION: index required".
      _logError('createVerifiedBooking failed', '${e.code} - ${e.message}');
      _showError(
        'Booking could not be saved. '
        'If money was deducted, please contact the clinic with your payment details.',
      );
    } catch (e) {
      _logError('createVerifiedBooking failed', e);
      final msg = e.toString().replaceFirst('Exception: ', '');
      // The duplicate-booking message above is safe to show as-is (it's our
      // own copy, not backend error text). Anything else falls back to a
      // generic, non-technical message.
      final isKnownUserFacingMessage = msg.contains('already has a booking');
      _showError(
        isKnownUserFacingMessage
            ? msg
            : 'Something went wrong while creating your booking. Please contact the clinic.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF4F6FA);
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
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                decoration: const BoxDecoration(
                  color: _kPrimary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(28),
                    bottomRight: Radius.circular(28),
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
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.arrow_back,
                            color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Book Appointment',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Just a couple of details and you\'re set',
                      style: TextStyle(color: Colors.white70, fontSize: 13.5),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Waiting patients
                    StreamBuilder<QuerySnapshot>(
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
                            color: _kPrimary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: const BoxDecoration(
                                  color: _kPrimary,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.people,
                                    color: Colors.white, size: 18),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '$waiting patients ahead — ~${waiting * 10} min wait',
                                  style: const TextStyle(
                                    color: _kPrimary,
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
                        borderRadius: BorderRadius.circular(14),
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
                          prefixIcon: const Icon(Icons.person_outline,
                              color: _kPrimary),
                          filled: true,
                          fillColor: cardColor,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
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
                        borderRadius: BorderRadius.circular(14),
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
                          const Icon(Icons.phone_outlined,
                              color: _kPrimary, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            '+91 ${widget.phone}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _kPrimary,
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
                      child: ElevatedButton(
                        onPressed: _isLoading ? null : _confirmBooking,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kPrimary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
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
                                'Confirm Booking',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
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