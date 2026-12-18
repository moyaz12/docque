import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';


class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF5F7FF);
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;
    final bodyTextColor = isDark ? Colors.grey.shade300 : Colors.black87;

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: AppColors.brand,
        elevation: 0,
        leading: MotionPress(child: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        )),
        title: const Text('Terms & Conditions',
            style: TextStyle(
                color: AppColors.ink, fontWeight: FontWeight.bold)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Terms & Conditions',
                style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: textColor)),
            const SizedBox(height: 4),
            Text('Last updated: ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
                style: TextStyle(color: subTextColor, fontSize: 13)),
            const SizedBox(height: 24),
            _Section(
              title: '1. Acceptance of Terms',
              content:
                  'By downloading and using DocQue, you agree to these Terms & Conditions. If you do not agree, please do not use the app.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '2. Use of the App',
              content:
                  'DocQue is a clinic queue management system. You may use the app to:\n\n• Book appointments at registered clinics\n• Track your position in the queue\n• View appointment history and prescriptions\n\nYou may not use the app for any unlawful purpose or to harm others.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '3. User Accounts',
              content:
                  'You must provide a valid phone number to use DocQue. You are responsible for maintaining the confidentiality of your account and for all activities that occur under your account.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '4. Appointments',
              content:
                  'DocQue facilitates appointment bookings but is not responsible for the quality of medical services provided by clinics. Appointment availability depends on clinic hours and capacity.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '5. Cancellations',
              content:
                  'You may cancel your appointment through the app at any time before your turn. Once your appointment is marked as done or no-show, it cannot be cancelled.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '6. Medical Disclaimer',
              content:
                  'DocQue is a queue management tool only. We do not provide medical advice, diagnosis, or treatment. Always consult a qualified healthcare provider for medical decisions.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '7. Prescription Data',
              content:
                  'Prescriptions uploaded by clinic staff are stored securely and are only accessible to the patient associated with that appointment. DocQue is not responsible for the accuracy of prescription information.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '8. Intellectual Property',
              content:
                  'All content, logos, and features of DocQue are owned by DocQueue. You may not copy, modify, or distribute any part of the app without our permission.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '9. Limitation of Liability',
              content:
                  'DocQue is provided "as is" without warranties of any kind. We are not liable for any damages arising from your use of the app, including appointment delays or missed appointments.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '10. Changes to Terms',
              content:
                  'We may update these Terms at any time. Continued use of the app after changes constitutes acceptance of the new Terms.',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
            _Section(
              title: '11. Contact',
              content:
                  'For questions about these Terms, contact us at:\n\nEmail: docqueue.app@gmail.com',
              textColor: textColor,
              bodyTextColor: bodyTextColor,
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String content;
  final Color textColor;
  final Color bodyTextColor;

  const _Section({
    required this.title,
    required this.content,
    required this.textColor,
    required this.bodyTextColor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.bold, color: textColor)),
        const SizedBox(height: 8),
        Text(content,
            style: TextStyle(
                fontSize: 14, color: bodyTextColor, height: 1.6)),
        const SizedBox(height: 24),
      ],
    );
  }
}