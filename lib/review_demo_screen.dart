import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session_preferences.dart';

/// Local sample content for signed-in email-only accounts.
/// This screen never reads or writes patient records or processes payments.
class ReviewDemoScreen extends StatefulWidget {
  const ReviewDemoScreen({super.key});

  @override
  State<ReviewDemoScreen> createState() => _ReviewDemoScreenState();
}

class _ReviewDemoScreenState extends State<ReviewDemoScreen> {
  int tab = 0;
  DateTime? booking;
  bool consultationOpened = false;
  final messages = <String>[];
  final messageController = TextEditingController();

  @override
  void dispose() {
    messageController.dispose();
    super.dispose();
  }

  Future<void> signOut() async {
    await FirebaseAuth.instance.signOut();
    final prefs = await SharedPreferences.getInstance();
    await clearPatientPreferences(prefs);
    if (mounted) Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  Future<void> bookSample() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 90)),
      initialDate: now,
      helpText: 'Choose a sample appointment date',
    );
    if (date == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm sample booking'),
        content: Text('Dr. Alex Demo, ${MaterialLocalizations.of(context).formatMediumDate(date)}. No payment will be taken.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirmed == true && mounted) setState(() { booking = date; tab = 1; });
  }

  void sendSample() {
    final message = messageController.text.trim();
    if (message.isEmpty) return;
    setState(() { messages.add(message); messageController.clear(); });
  }

  @override
  Widget build(BuildContext context) {
    final date = booking;
    final pages = <Widget>[
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Discover doctors', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        const Text('Sample clinic and doctor profiles for App Review.'),
        const SizedBox(height: 16),
        Card(child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.medical_services_outlined)),
          title: const Text('Dr. Alex Demo'),
          subtitle: const Text('General physician · Sample clinic'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Dr. Alex Demo'),
              content: const Text('General physician at Sample Clinic. This is a fictional profile.'),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
            ),
          ),
        )),
        FilledButton(onPressed: bookSample, child: const Text('Book sample appointment')),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: () => setState(() { consultationOpened = true; tab = 2; }),
          child: const Text('Open sample consultation')),
      ]),
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Appointments', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        if (date == null) const Text('No sample appointments yet.')
        else Card(child: ListTile(
          title: const Text('Dr. Alex Demo'),
          subtitle: Text(MaterialLocalizations.of(context).formatMediumDate(date)),
          trailing: TextButton(onPressed: () => setState(() => booking = null), child: const Text('Cancel')),
        )),
      ]),
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Consultations', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        if (!consultationOpened)
          FilledButton(onPressed: () => setState(() => consultationOpened = true), child: const Text('Open sample chat'))
        else ...[
          const Text('Sample chat with Dr. Alex Demo'),
          const ListTile(title: Text('Hello, welcome to the sample consultation.')),
          for (final message in messages) ListTile(title: Text(message), subtitle: const Text('Sample message')),
          TextField(controller: messageController, decoration: const InputDecoration(labelText: 'Type a sample message')),
          TextButton(onPressed: sendSample, child: const Text('Send sample message')),
        ],
      ]),
      ListView(padding: const EdgeInsets.all(20), children: [
        Text('Profile', style: Theme.of(context).textTheme.headlineSmall),
        const ListTile(leading: CircleAvatar(child: Icon(Icons.person_outline)), title: Text('Review patient'),
          subtitle: Text('Sample account')),
        OutlinedButton(onPressed: signOut, child: const Text('Sign out')),
      ]),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('DocQue · Demo')),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (index) => setState(() => tab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.event_outlined), label: 'Bookings'),
          NavigationDestination(icon: Icon(Icons.chat_outlined), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
      ),
    );
  }
}
