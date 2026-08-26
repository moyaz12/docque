import 'package:flutter/material.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'confirmation_screen.dart';

const _kPrimary = Color(0xFF008B8B);

class PaymentScreen extends StatefulWidget {
  final String clinicId;
  final String bookingId;
  final String patientName;
  final int tokenNumber;
  final int amount; // rupees — the bookingFee actually charged online
  final String phone;

  const PaymentScreen({
    super.key,
    required this.clinicId,
    required this.bookingId,
    required this.patientName,
    required this.tokenNumber,
    required this.amount,
    required this.phone,
  });

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  late Razorpay _razorpay;
  bool _isProcessing = true;
  String? _errorMessage;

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
        'description': 'Booking Fee — Token #${widget.tokenNumber}',
        'order_id': orderId,
        'prefill': {
          'contact': widget.phone,
        },
        'theme': {'color': '#008B8B'},
      };

      _razorpay.open(options);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Could not start payment: $e';
      });
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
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

      if (!mounted) return;

      if (verified) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ConfirmationScreen(
              name: widget.patientName,
              token: widget.tokenNumber,
            ),
          ),
        );
      } else {
        setState(() {
          _isProcessing = false;
          _errorMessage =
              'Payment could not be verified. Please contact the clinic.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Verification failed: $e';
      });
    }
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _errorMessage = (response.message != null && response.message!.isNotEmpty)
          ? response.message
          : 'Payment failed or was cancelled.';
    });
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _errorMessage = 'Opened external wallet: ${response.walletName}';
    });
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
                    const Icon(Icons.error_outline,
                        color: Colors.red, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      _errorMessage ?? 'Something went wrong.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: textColor),
                    ),
                    const SizedBox(height: 24),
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
                  ],
                ),
        ),
      ),
    );
  }
}