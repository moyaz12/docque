import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

const _kPrimary = Color(0xFF008B8B);

class PaymentScreen extends StatefulWidget {
  final String clinicId;
  final String bookingId;
  final String patientName;
  final int amount; // rupees
  final String phone;

  /// Called ONLY after the backend confirms the Razorpay signature is valid.
  final Future<void> Function() onPaymentVerified;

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
  bool _isProcessing = true;
  String? _errorMessage;

  /// True once payment is verified server-side (or we know a charge likely
  /// went through). Never show "Retry Payment" in that state.
  bool _paymentSucceeded = false;

  @override
  void initState() {
    super.initState();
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
    debugPrint('[PaymentScreen] $context: $error');
    // TODO: FirebaseCrashlytics.instance.recordError(...)
  }

  Future<void> _startCheckout() async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
      final callable = functions.httpsCallable('createRazorpayOrder');
      final result = await callable.call({
        'amount': widget.amount,
        'clinicId': widget.clinicId,
        'bookingId': widget.bookingId,
      });

      final data = result.data as Map;
      final orderId = data['orderId'] as String;
      final amountPaise = data['amount'];
      final keyId = data['keyId'] as String;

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
        'theme': {'color': '#008B8B'},
      };

      _razorpay.open(options);
      // Stay in processing until Razorpay fires success/error.
    } catch (e) {
      _logError('createRazorpayOrder failed', e);
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage =
            'Could not start payment. Please check your connection and try again.';
      });
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    setState(() => _isProcessing = true);

    try {
      final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
      final callable = functions.httpsCallable('verifyRazorpayPayment');
      final result = await callable.call({
        'orderId': response.orderId,
        'paymentId': response.paymentId,
        'signature': response.signature,
        'clinicId': widget.clinicId,
        'bookingId': widget.bookingId,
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

      await widget.onPaymentVerified();
      // Expected to navigate away (e.g. ConfirmationScreen).
    } catch (e) {
      _logError('handlePaymentSuccess failed', e);
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = _paymentSucceeded
            ? 'Payment succeeded but we could not finalize your booking. '
                'Please contact the clinic with your payment reference — do not pay again.'
            : 'We could not verify your payment. Please contact the clinic '
                'before trying again.';
      });
    }
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    _logError(
      'Razorpay payment error',
      'code=${response.code} message=${response.message}',
    );
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      // User cancel / decline is safe to retry.
      _errorMessage = (response.message != null && response.message!.isNotEmpty)
          ? response.message
          : 'Payment failed or was cancelled.';
    });
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    // Informational only — payment may still complete via the wallet flow.
    debugPrint('[PaymentScreen] External wallet: ${response.walletName}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColor = theme.colorScheme.onSurface;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payment'),
        backgroundColor: _kPrimary,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _isProcessing
              ? const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: _kPrimary),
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
                    if (!_paymentSucceeded) ...[
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _startCheckout,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _kPrimary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('Retry Payment'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () => Navigator.pop(context),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _kPrimary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('OK'),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}