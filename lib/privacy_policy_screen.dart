import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';


class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF5F7FF);
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: AppColors.brand,
        elevation: 0,
        leading: MotionPress(child: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        )),
        title: const Text('Privacy Policy',
            style: TextStyle(
                color: AppColors.ink, fontWeight: FontWeight.bold)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Privacy Policy',
                style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: textColor)),
            const SizedBox(height: 4),
            Text('Last updated: ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
                style: TextStyle(color: subTextColor, fontSize: 13)),
            const SizedBox(height: 24),
            _Section(
              title: 'Introduction',
              content:
                  'DocQue ("we", "our", or "us") is a clinic queue management application developed by DocQueue. This Privacy Policy explains how we collect, use, and protect your information when you use our app.',
              textColor: textColor,
            ),
            _Section(
              title: 'Information We Collect',
              content:
                  'We collect the following information:\n\n• Phone number (for OTP verification and identity)\n• Name (entered during appointment booking)\n• Appointment details (clinic, token number, date, status)\n• Device token (for push notifications)\n• Prescription photos (uploaded by clinic staff only)',
              textColor: textColor,
            ),
            _Section(
              title: 'How We Use Your Information',
              content:
                  'We use your information to:\n\n• Verify your identity via OTP\n• Create and manage your clinic appointments\n• Show you live queue updates\n• Send you appointment notifications\n• Allow clinic staff to attach prescriptions to your appointments',
              textColor: textColor,
            ),
            _Section(
              title: 'Data Storage',
              content:
                  'Your data is stored securely on Google Firebase servers. We use Firebase Authentication, Firestore Database, and Firebase Storage. All data is encrypted in transit and at rest.',
              textColor: textColor,
            ),
            _Section(
              title: 'Data Sharing',
              content:
                  'We do not sell, trade, or share your personal information with third parties. Your data is only accessible to:\n\n• You (via the DocQue app)\n• Clinic staff at the clinic where you have an appointment\n• Our secure Firebase backend',
              textColor: textColor,
            ),
            _Section(
              title: 'Push Notifications',
              content:
                  'We use Firebase Cloud Messaging to send you appointment-related notifications such as queue updates, your turn alerts, and delay notifications. You can disable notifications in your device settings at any time.',
              textColor: textColor,
            ),
            _Section(
              title: 'Camera and Photo Access',
              content:
                  'Camera and photo access is only used by clinic staff to upload prescription photos. Patients do not need to grant camera permissions to use the app.',
              textColor: textColor,
            ),
            _Section(
              title: 'Data Retention',
              content:
                  'We retain your appointment data for record-keeping purposes. You may request deletion of your data by contacting us at the email below.',
              textColor: textColor,
            ),
            _Section(
              title: 'Children\'s Privacy',
              content:
                  'DocQue is not intended for children under 13. We do not knowingly collect data from children under 13.',
              textColor: textColor,
            ),
            _Section(
              title: 'Changes to This Policy',
              content:
                  'We may update this Privacy Policy from time to time. We will notify you of any changes by updating the date at the top of this page.',
              textColor: textColor,
            ),
            _Section(
              title: 'Contact Us',
              content:
                  'If you have any questions about this Privacy Policy, please contact us at:\n\nEmail: docqueue.app@gmail.com\nApp: DocQue by DocQueue',
              textColor: textColor,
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

  const _Section({
    required this.title,
    required this.content,
    required this.textColor,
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
            style: TextStyle(fontSize: 14, color: textColor, height: 1.6)),
        const SizedBox(height: 24),
      ],
    );
  }
}