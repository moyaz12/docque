import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:pinput/pinput.dart';
import 'main_navigation_screen.dart';

const _kPrimary = AppColors.brandInk;

class OtpScreen extends StatefulWidget {
  final String phone;
  final String verificationId;

  /// Optional token from the screen that sent the first OTP.
  /// If null, the first resend starts a fresh session; later resends
  /// still reuse tokens captured in [codeSent] on this screen.
  final int? forceResendingToken;

  const OtpScreen({
    super.key,
    required this.phone,
    required this.verificationId,
    this.forceResendingToken,
  });

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController _pinController = TextEditingController();
  bool _isLoading = false;
  bool _isVerifying = false;

  late String _currentVerificationId;
  int? _forceResendingToken;
  int _resendCountdown = 30;
  bool _canResend = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _currentVerificationId = widget.verificationId;
    _forceResendingToken = widget.forceResendingToken;
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinController.dispose();
    super.dispose();
  }

  void _startTimer() {
    _resendCountdown = 30;
    _canResend = false;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_resendCountdown > 0) {
          _resendCountdown--;
        } else {
          _canResend = true;
          timer.cancel();
        }
      });
    });
  }

  Future<void> _goHome() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('loggedInPhone', widget.phone);
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: '/home'),
        builder: (_) => MainNavigationScreen(phone: widget.phone),
      ),
      (route) => false,
    );
  }

  Future<void> _signInWithCredential(PhoneAuthCredential credential) async {
    try {
      await FirebaseAuth.instance.signInWithCredential(credential);
      if (!mounted) return;
      await _goHome();
    } catch (e) {
      debugPrint('[OtpScreen] auto-verify failed: $e');
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _isLoading = false;
        _canResend = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Auto-verification failed. Please enter the OTP manually.',
          ),
        ),
      );
    }
  }

  Future<void> _resendOtp() async {
    if (!_canResend) return;

    setState(() {
      _isLoading = true;
      _canResend = false;
    });

    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: '+91${widget.phone}',
      forceResendingToken: _forceResendingToken,
      verificationCompleted: (PhoneAuthCredential credential) {
        _signInWithCredential(credential);
      },
      verificationFailed: (FirebaseAuthException e) {
        debugPrint('[OtpScreen] resend failed: ${e.code} ${e.message}');
        if (!mounted) return;
        setState(() {
          _isLoading = false;
          _canResend = true;
        });
        String message = 'Failed to resend OTP. Please try again.';
        if (e.code == 'too-many-requests') {
          message = 'Too many attempts. Please wait a few minutes.';
        } else if (e.code == 'network-request-failed') {
          message = 'No internet connection. Please check your network.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      },
      codeSent: (String verificationId, int? resendToken) {
        if (!mounted) return;
        _pinController.clear();
        setState(() {
          _currentVerificationId = verificationId;
          _forceResendingToken = resendToken ?? _forceResendingToken;
          _isLoading = false;
        });
        _startTimer();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('OTP resent successfully!')),
        );
      },
      codeAutoRetrievalTimeout: (String verificationId) {},
      );
    } catch (error) {
      debugPrint('[OtpScreen] resend request could not start: $error');
      if (!mounted) return;
      setState(() { _isLoading = false; _canResend = true; });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not resend the code. Please try again.')));
    }
  }

  Future<void> _verifyOtp() async {
    if (_isVerifying) return;
    final otp = _pinController.text.trim();
    if (otp.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter the 6 digit OTP')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _isVerifying = true;
    });

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: _currentVerificationId,
        smsCode: otp,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);
      if (!mounted) return;
      await _goHome();
    } on FirebaseAuthException catch (e) {
      debugPrint('[OtpScreen] verify failed: ${e.code} ${e.message}');
      if (!mounted) return;
      _pinController.clear();
      setState(() {
        _isLoading = false;
        _isVerifying = false;
      });
      String message = 'Wrong OTP. Try again.';
      switch (e.code) {
        case 'too-many-requests':
          message =
              'Too many attempts. Please wait a few minutes and try again.';
          break;
        case 'session-expired':
          message = 'OTP expired. Please go back and request a new one.';
          break;
        case 'invalid-verification-code':
          message = 'Wrong OTP. Please check and try again.';
          break;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      debugPrint('[OtpScreen] verify failed: $e');
      if (!mounted) return;
      _pinController.clear();
      setState(() {
        _isLoading = false;
        _isVerifying = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verification failed. Please try again.'),
        ),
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
        leading: MotionPress(child: IconButton(
          icon: Icon(Icons.arrow_back, color: textColor),
          onPressed: () => Navigator.pop(context),
        )),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 20),
            Text(
              'Enter OTP 🔐',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Sent to +91 ${widget.phone}',
              style: TextStyle(fontSize: 16, color: subTextColor),
            ),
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
                    color: textColor,
                  ),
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
                    color: textColor,
                  ),
                  decoration: BoxDecoration(
                    color: pinFillColor,
                    border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onCompleted: (pin) => _verifyOtp(),
              ),
            ),
            const SizedBox(height: 24),
            Center(
              child: _canResend
                  ? MotionPress(child: TextButton(
                      onPressed: _isLoading ? null : _resendOtp,
                      child: Text(
                        'Resend OTP',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ))
                  : Text(
                      'Resend OTP in $_resendCountdown seconds',
                      style: TextStyle(color: subTextColor, fontSize: 14),
                    ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: MotionPress(child: ElevatedButton(
                onPressed: _isLoading ? null : _verifyOtp,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.brand,
                  foregroundColor: AppColors.ink,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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
                        'Verify OTP',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              )),
            ),
          ],
        ),
      ),
    );
  }
}