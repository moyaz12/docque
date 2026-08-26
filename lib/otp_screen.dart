import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main_navigation_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:pinput/pinput.dart';

const _kPrimary = Color(0xFF008B8B);

class OtpScreen extends StatefulWidget {
  final String phone;
  final String verificationId;

  const OtpScreen({
    super.key,
    required this.phone,
    required this.verificationId,
  });

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController _pinController = TextEditingController();
  bool _isLoading = false;
  bool _isVerifying = false; // guard against double OTP submission

  // FIX #5: resend OTP state
  late String _currentVerificationId;
  int _resendCooldown = 30;
  bool _canResend = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _currentVerificationId = widget.verificationId;
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinController.dispose();
    super.dispose();
  }

  void _startTimer() {
    _resendCooldown = 30;
    _canResend = false;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_resendCooldown > 0) {
          _resendCooldown--;
        } else {
          _canResend = true;
          timer.cancel();
        }
      });
    });
  }

  void _resendOtp() async {
    if (!_canResend) return;

    setState(() {
      _isLoading = true;
      _canResend = false;
    });

    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: '+91${widget.phone}',
      verificationCompleted: (PhoneAuthCredential credential) {},
      verificationFailed: (FirebaseAuthException e) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${e.message}')),
        );
      },
      codeSent: (String verificationId, int? resendToken) {
        if (!mounted) return;
        setState(() {
          _currentVerificationId = verificationId;
          _isLoading = false;
        });
        _startTimer();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('OTP resent successfully!')),
        );
      },
      codeAutoRetrievalTimeout: (String verificationId) {},
    );
  }

  void _verifyOtp() async {
    if (_isVerifying) return;
    final otp = _pinController.text.trim();
    if (otp.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter the 6 digit OTP')),
      );
      return;
    }

    setState(() { _isLoading = true; _isVerifying = true; });

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: _currentVerificationId,
        smsCode: otp,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);

      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('loggedInPhone', widget.phone);

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/home'),
          builder: (_) => MainNavigationScreen(phone: widget.phone),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() { _isLoading = false; _isVerifying = false; });
      String message = 'Wrong OTP. Try again.';
      if (e.toString().contains('too-many-requests')) {
        message =
            'Too many attempts. Please wait a few minutes and try again.';
      } else if (e.toString().contains('session-expired')) {
        message = 'OTP expired. Please go back and request a new one.';
      } else if (e.toString().contains('invalid-verification-code')) {
        message = 'Wrong OTP. Please check and try again.';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = theme.scaffoldBackgroundColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;
    final pinBorderColor = isDark ? Colors.grey.shade700 : Colors.grey.shade300;
    final pinFillColor = theme.cardColor;

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: scaffoldBg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: textColor),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 20),
            Text('Enter OTP 🔐',
                style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: textColor)),
            const SizedBox(height: 8),
            Text('Sent to +91 ${widget.phone}',
                style: TextStyle(fontSize: 16, color: subTextColor)),
            const SizedBox(height: 48),
            Center(
              child: Pinput(
                length: 6,
                autofocus: true,
                controller: _pinController,
                autofillHints: const [AutofillHints.oneTimeCode],
                defaultPinTheme: PinTheme(
                  width: 50,
                  height: 60,
                  textStyle: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: textColor),
                  decoration: BoxDecoration(
                    color: pinFillColor,
                    border: Border.all(color: pinBorderColor),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                focusedPinTheme: PinTheme(
                  width: 50,
                  height: 60,
                  textStyle: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: textColor),
                  decoration: BoxDecoration(
                    color: pinFillColor,
                    border: Border.all(color: _kPrimary, width: 2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onCompleted: (pin) => _verifyOtp(),
              ),
            ),
            const SizedBox(height: 24),

            // FIX #5: resend button with countdown
            Center(
              child: _canResend
                  ? TextButton(
                      onPressed: _isLoading ? null : _resendOtp,
                      child: const Text(
                        'Resend OTP',
                        style: TextStyle(
                          color: _kPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    )
                  : Text(
                      'Resend OTP in $_resendCooldown seconds',
                      style: TextStyle(color: subTextColor, fontSize: 14),
                    ),
            ),

            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _verifyOtp,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPrimary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isLoading
                    ? const CircularProgressIndicator(
                        color: Colors.white)
                    : const Text('Verify OTP',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}