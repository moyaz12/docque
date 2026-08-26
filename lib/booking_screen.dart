import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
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
  final int bookingFee; // charged online if user picks Pay Online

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

  @override
  void initState() {
    super.initState();
    _prefillName();
  }

  Future<void> _prefillName() async {
    final prefs = await SharedPreferences.getInstance();
    final savedName = prefs.getString('myName');
    if (!mounted) return;
    if (savedName != null && savedName.isNotEmpty) {
      _nameController.text = savedName;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  // Opens the Booking Summary sheet after validating the name.
  void _confirmBooking() {
    final name = _nameController.text.trim();
    if (name.isEmpty || name.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid name')),
      );
      return;
    }
    if (name.replaceAll(' ', '').isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid name')),
      );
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
        onConfirm: (paymentMethod) => _handleConfirm(name, paymentMethod),
      ),
    );
  }

  // Called from the summary sheet — creates the booking, then either
  // finishes (cash) or hands off to PaymentScreen (online).
  Future<void> _handleConfirm(String name, String paymentMethod) async {
    final booking = await _createBookingDoc(name, paymentMethod);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('myToken', booking.tokenNumber);
    await prefs.setString('myName', name);
    await prefs.setString('myDate', booking.date);
    await prefs.setString('myClinicId', widget.clinicId);
    await prefs.setString('myBookingId', booking.bookingId);

    if (!mounted) return;

    // Close the summary sheet first.
    Navigator.pop(context);

    if (paymentMethod == 'online') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentScreen(
            clinicId: widget.clinicId,
            bookingId: booking.bookingId,
            patientName: name,
            tokenNumber: booking.tokenNumber,
            amount: widget.bookingFee,
            phone: widget.phone,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ConfirmationScreen(
            name: name,
            token: booking.tokenNumber,
          ),
        ),
      );
    }
  }

  // Firestore write — creates the booking doc + assigns a token.
  Future<_NewBooking> _createBookingDoc(
      String name, String paymentMethod) async {
    final today = DateTime.now().toString().substring(0, 10);
    final clinicRef =
        FirebaseFirestore.instance.collection('clinic').doc(widget.clinicId);
    final bookingsRef = clinicRef.collection('bookings');

    final existingBooking = await bookingsRef
        .where('date', isEqualTo: today)
        .where('phone', isEqualTo: widget.phone)
        .where('status', isEqualTo: 'waiting')
        .get();

    if (existingBooking.docs.isNotEmpty) {
      throw Exception('You already have a booking today!');
    }

    // Get FCM token — optional, null if not available
    final fcmToken = await FirebaseMessaging.instance.getToken();

    int tokenNumber = 0;
    String bookingId = '';

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final clinicDoc = await transaction.get(clinicRef);

      final lastDate = clinicDoc.data()?['lastTokenDate'] ?? '';
      int nextToken = 1;

      if (lastDate == today) {
        nextToken = (clinicDoc.data()?['nextToken'] ?? 1) as int;
      }

      tokenNumber = nextToken;

      final newBookingRef = bookingsRef.doc();
      bookingId = newBookingRef.id;

      transaction.set(newBookingRef, {
        'name': name,
        'phone': widget.phone,
        'token': tokenNumber,
        'date': today,
        'status': 'waiting',
        'createdAt': FieldValue.serverTimestamp(),
        if (fcmToken != null) 'fcmToken': fcmToken,
        'paymentMethod': paymentMethod, // 'cash' or 'online'
        'paymentStatus': paymentMethod == 'online' ? 'pending' : 'cash',
        'consultationFee': widget.consultationFee,
        if (paymentMethod == 'online') 'bookingFee': widget.bookingFee,
      });

      transaction.update(clinicRef, {
        'nextToken': nextToken + 1,
        'lastTokenDate': today,
      });
    });

    return _NewBooking(
        tokenNumber: tokenNumber, bookingId: bookingId, date: today);
  }

  @override
  
  Widget build(BuildContext context) {
    debugPrint('DEBUG bookingFee=${widget.bookingFee} consultationFee=${widget.consultationFee} clinicName=${widget.clinicName}');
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
                    const Text('Book Appointment',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    const Text('Just a couple of details and you\'re set',
                        style:
                            TextStyle(color: Colors.white70, fontSize: 13.5)),
                            Text('DEBUG: bookingFee=${widget.bookingFee}',
    style: const TextStyle(color: Colors.yellow, fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('clinic')
                          .doc(widget.clinicId)
                          .collection('bookings')
                          .where('date',
                              isEqualTo:
                                  DateTime.now().toString().substring(0, 10))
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
                                      fontSize: 13.5),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    Text('Your Name',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: textColor)),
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
                          prefixIcon:
                              const Icon(Icons.person_outline, color: _kPrimary),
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
                    Container(
                      width: double.infinity,
                      padding:
                          const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
                          Text('+91 ${widget.phone}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: _kPrimary)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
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
                            ? const CircularProgressIndicator(
                                color: Colors.white)
                            : const Text('Confirm Booking',
                                style: TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.bold)),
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

class _NewBooking {
  final int tokenNumber;
  final String bookingId;
  final String date;
  _NewBooking(
      {required this.tokenNumber, required this.bookingId, required this.date});
}