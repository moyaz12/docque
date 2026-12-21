import 'checkout_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'payment_recovery.dart';


class PaymentScreen extends StatefulWidget {
  final String clinicId;
  final String bookingId;
  final String patientName;
  final int amount; // rupees
  final String phone;

  /// Called only after the backend confirms capture and creates the booking.
  final Future<void> Function(String bookingId) onPaymentVerified;

  const PaymentScreen({
    super.key,
    required this.clinicId,
    required this.bookingId,
    required this.patientName,
    required this.amount,
    required this.phone,
    required this.onPaymentVerified,
  });

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  late Razorpay _razorpay;
  late String _activeBookingId;
  bool _isProcessing = false;
  String? _errorMessage;

  /// True once payment is verified server-side (or we know a charge likely
  /// went through). Never show "Retry Payment" in that state.
  bool _paymentSucceeded = false;
  bool _checkoutPaused = false;

  @override
  void initState() {
    super.initState();
    _activeBookingId = widget.bookingId;
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
    _startCheckout();
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  void _logError(String context, Object error) {
    if(kDebugMode)debugPrint('[PaymentScreen] $context (${error.runtimeType})');
    // TODO: FirebaseCrashlytics.instance.recordError(...)
  }

  Future<void> _startCheckout() async {
    if (_isProcessing || _paymentSucceeded || _checkoutPaused) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      await PaymentRecovery.remember(widget.clinicId, _activeBookingId);
      String? fcmToken;
      try { fcmToken = await FirebaseMessaging.instance.getToken(); } catch (_) {}
      final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
      final callable = functions.httpsCallable('createRazorpayOrder');
      final result = await callable.call({
        'patientName': widget.patientName,
        'fcmToken': fcmToken,
        'clinicId': widget.clinicId,
        'bookingId': _activeBookingId,
      });

      final data = result.data as Map;
      _activeBookingId = data['bookingId'] as String;
      await PaymentRecovery.remember(widget.clinicId, _activeBookingId);
      final recovered = await PaymentRecovery.check(widget.clinicId, _activeBookingId);
      if (!mounted) return;
      if (recovered['status'] == 'confirmed') {
        _paymentSucceeded = true;
        await widget.onPaymentVerified(_activeBookingId);
        return;
      }
      if (['review_required', 'refunded', 'refund_pending', 'cancelled'].contains(recovered['status'])) {
        _paymentSucceeded = true;
        setState(() {
          _isProcessing = false;
          _errorMessage = _statusMessage(recovered['status']);
        });
        return;
      }
      if(!canResumeOrder(recovered)){
        setState((){
          _isProcessing=false;
          _checkoutPaused=true;
          _errorMessage='Checkout is paused. Check booking status before paying. If this continues, contact support.';
        });
        return;
      }
      final orderId = data['orderId'] as String;
      final amountPaise = data['amount'];
      final keyId = data['keyId'] as String;

      if (amountPaise is! int || amountPaise < 100 || data['currency']!='INR'||orderId.isEmpty||keyId.isEmpty) {
        throw StateError('Invalid server fee');
      }
      if (amountPaise != widget.amount * 100) {
        final approved = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
          title: const Text('Confirm booking fee'),
          content: Text('The booking fee for this saved payment is ₹${(amountPaise / 100).toStringAsFixed(2)}. The consultation fee is paid separately at the clinic.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Continue')),
          ],
        ));
        if (!mounted) return;
        if (approved == true) {
          final recheck=await PaymentRecovery.check(widget.clinicId,_activeBookingId);
          if(!mounted)return;
          if(!canResumeOrder(recheck)){
            setState((){_isProcessing=false;_checkoutPaused=true;_errorMessage='Payment status changed. Please check booking status.';});
            return;
          }
        }
        if (approved != true) {
          setState(() { _isProcessing = false; _errorMessage = 'Payment was not started. Your saved order can be resumed.'; });
          return;
        }
      }
      final options = {
        'key': keyId,
        'amount': amountPaise,
        'currency': 'INR',
        'name': 'DocQue',
        'description': 'Booking Fee',
        'order_id': orderId,
        'prefill': {
          'contact': widget.phone,
          'name': widget.patientName,
        },
        'theme': {'color': '#78CDE2'},
      };

      if(!mounted)return;
      if(ModalRoute.of(context)?.isCurrent!=true)throw StateError('Checkout interrupted');
      _razorpay.open(options);
      // Stay in processing until Razorpay fires success/error.
    } catch (e) {
      _logError('createRazorpayOrder failed', e);
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage =
            e is FirebaseFunctionsException && ['failed-precondition', 'already-exists'].contains(e.code)
                ? e.message ?? 'Please check your existing payment before trying again.'
                : 'Could not start payment. Check your connection, then check the booking status before retrying.';
      });
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    setState(() {
      _isProcessing = true;
      _paymentSucceeded = true; // A success callback means no fresh charge is safe.
    });

    try {
      final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
      final callable = functions.httpsCallable('verifyRazorpayPayment');
      final result = await callable.call({
        'orderId': response.orderId,
        'paymentId': response.paymentId,
        'signature': response.signature,
        'clinicId': widget.clinicId,
        'bookingId': _activeBookingId,
      });

      final verified = (result.data as Map)['verified'] == true;

      if (!verified) {
        // Money may already be captured — never offer Retry Payment.
        _paymentSucceeded = true;
        _logError(
          'verifyRazorpayPayment returned verified=false',
          'orderId=${response.orderId} paymentId=${response.paymentId}',
        );
        if (!mounted) return;
        setState(() {
          _isProcessing = false;
          _errorMessage =
              'Payment could not be verified. Please contact the clinic '
              'with payment ID ${response.paymentId ?? "N/A"} — do not pay again.';
        });
        return;
      }

      _paymentSucceeded = true;

      await widget.onPaymentVerified(_activeBookingId);
      await PaymentRecovery.check(widget.clinicId, _activeBookingId);
      // Expected to navigate away (e.g. ConfirmationScreen).
    } catch (e) {
      _logError('handlePaymentSuccess failed', e);
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Payment confirmation is unavailable. Check booking status or contact the clinic. Do not pay again.';
      });
    }
  }

  String _statusMessage(dynamic status) {
    if (status == 'refunded') return 'The booking fee has been refunded. This payment cannot open a new appointment.';
    if (status == 'refund_pending') return 'A refund is being checked. Please do not pay again for this booking.';
    if (status == 'cancelled') return 'This appointment was cancelled. Check Payment details in your appointments for refund help.';
    if (status == 'review_required') return 'Your payment needs a booking review. Contact support with the payment reference; do not pay again.';
    return 'Confirmation is still pending. Check again shortly. If money was deducted, do not pay again.';
  }

  Future<void> _checkStatus() async {
    if(_isProcessing)return;
    setState(() => _isProcessing = true);
    try {
      final result = await PaymentRecovery.check(widget.clinicId, _activeBookingId);
      if (!mounted) return;
      if (result['status'] == 'confirmed') {
        _paymentSucceeded = true;
        await widget.onPaymentVerified(_activeBookingId);
        return;
      }
      setState(() {
        _isProcessing = false;
        if (['review_required', 'refunded', 'refund_pending', 'cancelled'].contains(result['status'])) _paymentSucceeded = true;
        _checkoutPaused = !canResumeOrder(result);
        _errorMessage = !_checkoutPaused && !_paymentSucceeded
            ? 'You can retry payment for this booking.'
            : _statusMessage(result['status']);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Could not check your booking. Check your connection and try Check Status again.';
      });
    }
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    _logError(
      'Razorpay payment error',
      'code=${response.code} message=${response.message}',
    );
    if (!mounted||_paymentSucceeded) return;
    setState(() {
      _isProcessing = false;
      // Retry always reuses the same saved order and checks server status first.
      _errorMessage = (response.message != null && response.message!.isNotEmpty)
          ? response.message
          : 'Payment failed or was cancelled.';
    });
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    // Informational only — payment may still complete via the wallet flow.
    if(!mounted||_paymentSucceeded)return;
    setState((){
      _isProcessing=false;
      _errorMessage='Check the payment status after returning from your wallet. Do not pay twice.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColor = theme.colorScheme.onSurface;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payment'),
        backgroundColor: AppColors.brand,
        foregroundColor: AppColors.ink,
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: _isProcessing
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Theme.of(context).colorScheme.primary),
                    SizedBox(height: 16),
                    Text('Processing payment...'),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _paymentSucceeded
                          ? Icons.warning_amber_rounded
                          : Icons.error_outline,
                      color: _paymentSucceeded ? Colors.orange : Colors.red,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _errorMessage ?? 'Something went wrong.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: textColor),
                    ),
                    const SizedBox(height: 24),
                    MotionPress(child: OutlinedButton(
                      onPressed: _checkStatus,
                      child: const Text('Check Booking Status'),
                    )),
                    const SizedBox(height: 12),
                    if (!_paymentSucceeded && !_checkoutPaused) ...[
                      SizedBox(
                        width: double.infinity,
                        child: MotionPress(child: ElevatedButton(
                          onPressed: _startCheckout,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.brand,
                            foregroundColor: AppColors.ink,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('Retry Payment'),
                        )),
                      ),
                      const SizedBox(height: 12),
                      MotionPress(child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      )),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: MotionPress(child: ElevatedButton(
                          onPressed: () => Navigator.pop(context),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.brand,
                            foregroundColor: AppColors.ink,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('OK'),
                        )),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}