import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'privacy_policy_screen.dart';
import 'terms_screen.dart';

const _kPrimary = AppColors.brandInk;

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const String appVersion = '1.0.8 (9)';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF5F7FF);
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: AppColors.brand,
        elevation: 0,
        leading: MotionPress(child: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        )),
        title: const Text('About',
            style: TextStyle(
                color: AppColors.ink, fontWeight: FontWeight.bold)),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Column(
                  children: [
                    Container(
                      width: 88,
                      height: 88,
                      decoration: BoxDecoration(
                        color: AppColors.brand,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Center(
                        child:
                            Text('🏥', style: TextStyle(fontSize: 40)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('DocQue',
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: textColor)),
                    const SizedBox(height: 4),
                    Text('Skip the wait. Book smart.',
                        style: TextStyle(fontSize: 14, color: subTextColor)),
                    const SizedBox(height: 8),
                    Text('Version $appVersion',
                        style: TextStyle(fontSize: 12, color: subTextColor)),
                  ],
                ),
              ),
              const SizedBox(height: 32),
              _AboutCard(
                title: 'What is DocQue?',
                child: Text(
                  'DocQue lets you book a clinic appointment in seconds and '
                  'track your position in the queue live — no more sitting '
                  'in a waiting room guessing when it\'s your turn.',
                  style: TextStyle(
                      fontSize: 14, height: 1.5, color: textColor),
                ),
              ),
              const SizedBox(height: 16),
              _AboutCard(
                title: 'Developers',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    _DevRow(name: 'Milind Sudheer'),
                    SizedBox(height: 8),
                    _DevRow(name: 'Abdul Hanan'),
                    SizedBox(height: 8),
                    _DevRow(name: 'Manas Maliyakkal'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _AboutCard(
                title: 'Contact & Support',
                child: Row(
                  children: [
                    Icon(Icons.email_outlined,
                        color: Theme.of(context).colorScheme.primary, size: 18),
                    const SizedBox(width: 8),
                    Text('queuedoc.app@gmail.com',
                        style: TextStyle(fontSize: 14, color: textColor)),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Legal section
              _AboutCard(
                title: 'Legal',
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.privacy_tip_outlined,
                          color: Theme.of(context).colorScheme.primary),
                      title: Text('Privacy Policy',
                          style: TextStyle(fontSize: 14, color: textColor)),
                      trailing: Icon(Icons.arrow_forward_ios,
                          size: 14, color: subTextColor),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PrivacyPolicyScreen(),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: subTextColor.withValues(alpha: 0.3)),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.description_outlined,
                          color: Theme.of(context).colorScheme.primary),
                      title: Text('Terms & Conditions',
                          style: TextStyle(fontSize: 14, color: textColor)),
                      trailing: Icon(Icons.arrow_forward_ios,
                          size: 14, color: subTextColor),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const TermsScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),
              Center(
                child: Text(
                  'Made with care for patients and clinics.',
                  style: TextStyle(fontSize: 12, color: subTextColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _AboutCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.06);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: textColor)),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _DevRow extends StatelessWidget {
  final String name;
  const _DevRow({required this.name});

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Row(
      children: [
        Icon(Icons.person_outline, color: Theme.of(context).colorScheme.primary, size: 18),
        const SizedBox(width: 8),
        Text(name, style: TextStyle(fontSize: 14, color: textColor)),
      ],
    );
  }
}