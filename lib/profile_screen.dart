import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'consultation_notifications.dart';
import 'session_preferences.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'main.dart';
import 'staff_login_screen.dart';
import 'about_screen.dart';
import 'consultation_screens.dart';

// ---- Palette (sky blue + deep navy) ----
const _kPrimary = AppColors.brandInk;
const _kBg = AppColors.canvas;
const _kSurface = Color(0xFFFFFFFF);
const _kTint = AppColors.tint;
const _kText = AppColors.ink;
const _kTextSecondary = AppColors.muted;
const _kDanger = Color(0xFFE5484D);
// Darker danger shade: AA contrast for text on white and for white text on fill.
const _kDangerText = Color(0xFFB3282D);
const _kBorder = AppColors.border;

const _kHeaderGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [AppColors.brand, AppColors.brand],
);

class ProfileScreen extends StatefulWidget {
  final String phone;

  /// When true, ProfileScreen renders without its own Scaffold/AppBar so
  /// it can sit as a page inside MainNavigationScreen's PageView (used as
  /// the Profile tab). When false (default), it behaves as a standalone
  /// pushed screen with a back arrow.
  final bool embedded;
  final bool reviewMode;

  const ProfileScreen({
    super.key,
    required this.phone,
    this.embedded = false,
    this.reviewMode = false,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String? _name;

  @override
  void initState() {
    super.initState();
    _loadName();
  }

  Future<void> _loadName() async {
    if (widget.reviewMode) {
      setState(() => _name = 'Review Patient');
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _name = prefs.getString('myName'));
    } catch (e) {
      debugPrint('[ProfileScreen] loadName failed: $e');
    }
  }

  void _editName() {
    final controller = TextEditingController(text: _name ?? '');
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Enter your full name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          MotionPress(child: TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary),
            child: const Text('Cancel'),
          )),
          MotionPress(child: ElevatedButton(
            onPressed: () async {
              final newName = controller.text.trim();
              if (newName.isEmpty || newName.length < 2) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Please enter a valid name')),
                );
                return;
              }
              try {
                if (!widget.reviewMode) {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('myName', newName);
                }
                if (!mounted) return;
                setState(() => _name = newName);
                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                debugPrint('[ProfileScreen] save name failed: $e');
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not save name. Please try again.'),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand),
            child: const Text('Save', style: TextStyle(color: AppColors.ink)),
          )),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  void _reviewUnavailable() {
    showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('Review mode'),
      content: const Text('This action is unavailable for the sample account.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ));
  }

  void _requestDeletion() {
    if (widget.reviewMode) { _reviewUnavailable(); return; }
    const email = 'queuedoc.app@gmail.com';
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete My Data'),
        content: const Text(
          'To request deletion of your personal data, please email us at:\n\n$email\n\n'
          'Include your registered phone number so we can locate and remove your records.',
        ),
        actions: [
          MotionPress(child: TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary),
            child: const Text('Close'),
          )),
          MotionPress(child: ElevatedButton(
            onPressed: () async {
              try {
                await Clipboard.setData(const ClipboardData(text: email));
                if (!context.mounted) return;
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Email address copied')),
                );
              } catch (e) {
                debugPrint('[ProfileScreen] copy email failed: $e');
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not copy email. Please try again.'),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand),
            child: const Text(
              'Copy Email',
              style: TextStyle(color: AppColors.ink),
            ),
          )),
        ],
      ),
    );
  }

  void _logout() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Logout?'),
        content: const Text('Are you sure you want to logout?'),
        actions: [
          MotionPress(child: TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.primary),
            child: const Text('Cancel'),
          )),
          MotionPress(child: ElevatedButton(
            onPressed: () async {
              try {
                if (!widget.reviewMode) await ConsultationNotifications.unregister(Firebase.app());
                await FirebaseAuth.instance.signOut();
                final prefs = await SharedPreferences.getInstance();
                await clearPatientPreferences(prefs);
              } catch (e) {
                debugPrint('[ProfileScreen] logout failed: $e');
                if (!context.mounted) return;
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Logout failed. Please try again.'),
                  ),
                );
                return;
              }
              if (!context.mounted) return;
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const PhoneScreen()),
                (route) => false,
              );
            },
            style: ElevatedButton.styleFrom(backgroundColor: _kDangerText),
            child: const Text(
              'Logout',
              style: TextStyle(color: Colors.white),
            ),
          )),
        ],
      ),
    );
  }

  void _openStaffLogin() {
    if (widget.reviewMode) { _reviewUnavailable(); return; }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StaffLoginScreen()),
    );
  }

  void _openAbout() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AboutScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = isDark ? theme.scaffoldBackgroundColor : _kBg;
    final cardColor = isDark ? theme.cardColor : _kSurface;
    final textColor = isDark ? theme.colorScheme.onSurface : _kText;
    final subTextColor = isDark ? Colors.grey.shade400 : _kTextSecondary;
    final iconBg = isDark ? Colors.grey.shade800 : _kTint;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : _kPrimary.withValues(alpha: 0.04);
    final deleteBorderColor = isDark ? Colors.grey.shade700 : _kBorder;
    final deleteTextColor = subTextColor;
    final dividerColor = isDark ? Colors.grey.shade800 : _kBorder;
    final logoutColor = isDark ? _kDanger : _kDangerText;

    final body = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Column(
              children: [
                Container(
                  width: 88,
                  height: 88,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: _kHeaderGradient,
                  ),
                  child:
                      const Icon(Icons.person, color: AppColors.ink, size: 44),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(
                      (_name == null || _name!.isEmpty) ? 'Patient' : _name!,
                      maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    )),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _editName,
                      child: Icon(Icons.edit, size: 18, color: Theme.of(context).colorScheme.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '+91 ${widget.phone}',
                  style: TextStyle(fontSize: 15, color: subTextColor),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          Card(elevation: 0, child: ListTile(
            leading: const Icon(Icons.medical_services_outlined),
            title: const Text('Doctor sign-in'),
            subtitle: const Text('Manage your online consultations'),
            trailing: const Icon(Icons.chevron_right),
            onTap: widget.reviewMode ? _reviewUnavailable : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DoctorChatLogin())),
          )),
          const SizedBox(height: 16),
          // ---- Account Details ----
          Container(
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
                Text(
                  'Account Details',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 16),
                _InfoRow(
                  icon: Icons.phone,
                  label: 'Phone',
                  value: '+91 ${widget.phone}',
                  textColor: textColor,
                  subTextColor: subTextColor,
                  iconBg: iconBg,
                ),
                const SizedBox(height: 14),
                _InfoRow(
                  icon: Icons.badge_outlined,
                  label: 'Name',
                  value: (_name == null || _name!.isEmpty)
                      ? 'Not set yet'
                      : _name!,
                  textColor: textColor,
                  subTextColor: subTextColor,
                  iconBg: iconBg,
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // ---- Settings ----
          Container(
            width: double.infinity,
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
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'SETTINGS',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6,
                        color: subTextColor,
                      ),
                    ),
                  ),
                ),
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: themeNotifier,
                  builder: (context, mode, _) {
                    final isDarkMode = mode == ThemeMode.dark;
                    return _SettingsTile(
                      icon: isDarkMode
                          ? Icons.dark_mode
                          : Icons.dark_mode_outlined,
                      label: 'Dark Mode',
                      textColor: textColor,
                      iconBg: iconBg,
                      trailing: Switch(
                        value: isDarkMode,
                        activeThumbColor: _kPrimary,
                        activeTrackColor: isDark ? null : _kTint,
                        onChanged: (value) => toggleDarkMode(value),
                      ),
                      onTap: () => toggleDarkMode(!isDarkMode),
                    );
                  },
                ),
                Divider(height: 1, indent: 70, color: dividerColor),
                _SettingsTile(
                  icon: Icons.admin_panel_settings_outlined,
                  label: 'Staff Login',
                  textColor: textColor,
                  iconBg: iconBg,
                  trailing: Icon(Icons.chevron_right, color: subTextColor),
                  onTap: _openStaffLogin,
                ),
                Divider(height: 1, indent: 70, color: dividerColor),
                _SettingsTile(
                  icon: Icons.info_outline,
                  label: 'About',
                  textColor: textColor,
                  iconBg: iconBg,
                  trailing: Icon(Icons.chevron_right, color: subTextColor),
                  onTap: _openAbout,
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),

          const SizedBox(height: 24),
          // Danger: red border/icon, darker red text for contrast.
          SizedBox(
            width: double.infinity,
            height: 56,
            child: MotionPress(child: OutlinedButton.icon(
              onPressed: _logout,
              icon: Icon(Icons.logout, color: logoutColor),
              label: Text(
                'Logout',
                style: TextStyle(
                  color: logoutColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: logoutColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            )),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: MotionPress(child: OutlinedButton.icon(
              onPressed: _requestDeletion,
              icon: Icon(Icons.delete_outline, color: deleteTextColor),
              label: Text(
                'Request Account Deletion',
                style: TextStyle(
                  color: deleteTextColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: deleteBorderColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            )),
          ),
        ],
      ),
    );

    if (widget.embedded) {
      return Container(
        color: scaffoldBg,
        child: SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                decoration: const BoxDecoration(
                  gradient: _kHeaderGradient,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(24),
                    bottomRight: Radius.circular(24),
                  ),
                ),
                child: const Text(
                  'My Profile',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: Container(
          decoration: const BoxDecoration(gradient: _kHeaderGradient),
        ),
        leading: MotionPress(child: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        )),
        title: const Text(
          'My Profile',
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(child: body),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color textColor;
  final Color subTextColor;
  final Color iconBg;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.textColor,
    required this.subTextColor,
    required this.iconBg,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: subTextColor)),
              Text(
                value,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color textColor;
  final Color iconBg;
  final Widget trailing;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.label,
    required this.textColor,
    required this.iconBg,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}