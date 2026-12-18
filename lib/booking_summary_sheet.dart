import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';

const _kPrimary = AppColors.brandInk;

class BookingSummarySheet extends StatefulWidget {
  final String clinicName;
  final String doctorName;
  final String specialty;
  final String patientName;
  final int consultationFee; // informational — paid at clinic
  final int bookingFee; // charged online

  /// Called with 'online' once the user taps the button.
  final Future<void> Function(String paymentMethod) onConfirm;

  const BookingSummarySheet({
    super.key,
    required this.clinicName,
    required this.doctorName,
    required this.specialty,
    required this.patientName,
    required this.consultationFee,
    required this.bookingFee,
    required this.onConfirm,
  });

  @override
  State<BookingSummarySheet> createState() => _BookingSummarySheetState();
}

class _BookingSummarySheetState extends State<BookingSummarySheet> {
  bool _isLoading = false;
  static const String _selectedMethod = 'online'; // only option now

  void _logError(String context, Object error, [StackTrace? stack]) {
    debugPrint('[BookingSummarySheet] $context: $error');
    if (stack != null) debugPrint(stack.toString());
    // TODO: FirebaseCrashlytics.instance.recordError(error, stack, reason: context);
  }

  Future<void> _handleConfirm() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);

    try {
      await widget.onConfirm(_selectedMethod);
      // Parent closes the sheet and navigates on success.
    } catch (e, stack) {
      _logError('onConfirm failed', e, stack);
      if (!mounted) return;
      setState(() => _isLoading = false);
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Could not continue'),
          content: const Text(
            'Something went wrong while starting payment. Please try again.',
          ),
          actions: [
            MotionPress(child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            )),
          ],
        ),
      );
    }
  }

  String _initials(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts[0].substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1))
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final infoBg = _kPrimary.withValues(alpha: isDark ? 0.12 : 0.06);

    final payingNow = widget.bookingFee;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(24),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              'Booking Summary',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
            const SizedBox(height: 16),

            // Doctor + patient info card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: infoBg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppColors.brand,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Center(
                          child: Text(
                            _initials(
                              widget.doctorName.isNotEmpty
                                  ? widget.doctorName
                                  : widget.clinicName,
                            ),
                            style: const TextStyle(
                              color: AppColors.ink,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Booking with',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: subTextColor,
                              ),
                            ),
                            Text(
                              widget.doctorName,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.bold,
                                color: textColor,
                              ),
                            ),
                            if (widget.specialty.isNotEmpty)
                              Text(
                                widget.specialty,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: subTextColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Container(height: 1, color: dividerColor),
                  ),
                  Text(
                    'Patient Name',
                    style: TextStyle(fontSize: 11.5, color: subTextColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.patientName,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.confirmation_number_outlined,
                        size: 15,
                        color: subTextColor,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Token: Auto-generated on confirm',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            Text(
              'Payment Method',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: subTextColor,
              ),
            ),
            const SizedBox(height: 8),

            _PaymentOptionTile(
              icon: Icons.qr_code_scanner_rounded,
              label: 'Pay Booking Fee Online (₹${widget.bookingFee})',
              selected: true,
              isDark: isDark,
            ),

            const SizedBox(height: 18),
            Container(height: 1, color: dividerColor),
            const SizedBox(height: 14),

            _FeeRow(
              label: 'Consultation (at clinic)',
              value: '₹${widget.consultationFee}',
              textColor: textColor,
            ),
            const SizedBox(height: 8),
            _FeeRow(
              label: 'Booking Fee',
              value: '₹${widget.bookingFee}',
              textColor: subTextColor,
            ),
            const SizedBox(height: 12),
            _FeeRow(
              label: 'Payable Now',
              value: '₹$payingNow',
              bold: true,
              textColor: textColor,
            ),
            const SizedBox(height: 22),

            SizedBox(
              width: double.infinity,
              height: 54,
              child: MotionPress(child: ElevatedButton(
                onPressed: _isLoading ? null : _handleConfirm,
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
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.4,
                        ),
                      )
                    : Text(
                        'Proceed to Pay ₹${widget.bookingFee}',
                        style: const TextStyle(
                          fontSize: 16.5,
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

class _PaymentOptionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;

  const _PaymentOptionTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      decoration: BoxDecoration(
        color: selected
            ? _kPrimary.withValues(alpha: isDark ? 0.18 : 0.08)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: selected
              ? _kPrimary
              : (isDark ? Colors.grey.shade700 : Colors.grey.shade300),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: selected ? _kPrimary : Colors.grey, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: selected ? _kPrimary : Colors.grey.shade600,
              ),
            ),
          ),
          if (selected)
            Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary, size: 18),
        ],
      ),
    );
  }
}

class _FeeRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color textColor;

  const _FeeRow({
    required this.label,
    required this.value,
    required this.textColor,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: bold ? 16.5 : 14.5,
            fontWeight: bold ? FontWeight.bold : FontWeight.w500,
            color: textColor,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 16.5 : 14.5,
            fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            color: textColor,
          ),
        ),
      ],
    );
  }
}