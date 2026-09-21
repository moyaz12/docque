import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'main.dart';
import 'staff_login_screen.dart';
import 'about_screen.dart';

const _kPrimary = Color(0xFF008B8B);

class ProfileScreen extends StatefulWidget {
  final String phone;

  /// When true, ProfileScreen renders without its own Scaffold/AppBar so
  /// it can sit as a page inside MainNavigationScreen's PageView (used as
  /// the Profile tab). When false (default), it behaves as a standalone
  /// pushed screen with a back arrow.
  final bool embedded;

  const ProfileScreen({
    super.key,
    required this.phone,
    this.embedded = false,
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final newName = controller.text.trim();
              if (newName.isEmpty || newName.length < 2) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Please enter a valid name')),
                );
                return;
              }
              try {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('myName', newName);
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
            style: ElevatedButton.styleFrom(backgroundColor: _kPrimary),
            child: const Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  void _requestDeletion() {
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          ElevatedButton(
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
            style: ElevatedButton.styleFrom(backgroundColor: _kPrimary),
            child: const Text(
              'Copy Email',
              style: TextStyle(color: Colors.white),
            ),
          ),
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              try {
                await FirebaseAuth.instance.signOut();
                final prefs = await SharedPreferences.getInstance();
                // Preserve dark-mode preference across logout.
                final wasDarkMode = prefs.getBool('isDarkMode');
                await prefs.clear();
                if (wasDarkMode != null) {
                  await prefs.setBool('isDarkMode', wasDarkMode);
                }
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
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text(
              'Logout',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  void _openStaffLogin() {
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
    final scaffoldBg =
        isDark ? theme.scaffoldBackgroundColor : const Color(0xFFF5F7FF);
    final cardColor = theme.cardColor;
    final textColor = theme.colorScheme.onSurface;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.06);
    final deleteBorderColor =
        isDark ? Colors.grey.shade700 : Colors.grey.shade400;
    final deleteTextColor = isDark ? Colors.grey.shade400 : Colors.grey;
    final dividerColor = isDark ? Colors.grey.shade800 : Colors.grey.shade200;

    final body = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Column(
              children: [
                const CircleAvatar(
                  radius: 44,
                  backgroundColor: _kPrimary,
                  child: Icon(Icons.person, color: Colors.white, size: 44),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      (_name == null || _name!.isEmpty) ? 'Patient' : _name!,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _editName,
                      child: const Icon(Icons.edit, size: 18, color: _kPrimary),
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
                ),
                const SizedBox(height: 12),
                _InfoRow(
                  icon: Icons.badge_outlined,
                  label: 'Name',
                  value: (_name == null || _name!.isEmpty)
                      ? 'Not set yet'
                      : _name!,
                  textColor: textColor,
                  subTextColor: subTextColor,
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
                      trailing: Switch(
                        value: isDarkMode,
                        activeThumbColor: _kPrimary,
                        onChanged: (value) => toggleDarkMode(value),
                      ),
                      onTap: () => toggleDarkMode(!isDarkMode),
                    );
                  },
                ),
                Divider(height: 1, indent: 56, color: dividerColor),
                _SettingsTile(
                  icon: Icons.admin_panel_settings_outlined,
                  label: 'Staff Login',
                  textColor: textColor,
                  trailing: Icon(Icons.chevron_right, color: subTextColor),
                  onTap: _openStaffLogin,
                ),
                Divider(height: 1, indent: 56, color: dividerColor),
                _SettingsTile(
                  icon: Icons.info_outline,
                  label: 'About',
                  textColor: textColor,
                  trailing: Icon(Icons.chevron_right, color: subTextColor),
                  onTap: _openAbout,
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),

          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: OutlinedButton.icon(
              onPressed: _logout,
              icon: const Icon(Icons.logout, color: Colors.red),
              label: const Text(
                'Logout',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.red),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: OutlinedButton.icon(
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
            ),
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
                  color: _kPrimary,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(28),
                    bottomRight: Radius.circular(28),
                  ),
                ),
                child: const Text(
                  'My Profile',
                  style: TextStyle(
                    color: Colors.white,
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
        backgroundColor: _kPrimary,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'My Profile',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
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

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.textColor,
    required this.subTextColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: _kPrimary, size: 20),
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
  final Widget trailing;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.label,
    required this.textColor,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: _kPrimary, size: 22),
            const SizedBox(width: 16),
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