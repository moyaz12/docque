import 'package:flutter/material.dart';

import 'chat_widgets.dart';
import 'docque_bottom_nav.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

/// Local review data, using the regular patient screens where available.
/// No booking, payment or chat request is sent to production.
class ReviewDemoScreen extends StatefulWidget {
  const ReviewDemoScreen({super.key});

  @override
  State<ReviewDemoScreen> createState() => _ReviewDemoScreenState();
}

class _ReviewDemoScreenState extends State<ReviewDemoScreen> {
  // Internal page order: Home, appointments, sample chat, account.
  int tab = 0;
  DateTime? booking;
  String bookingName = '';
  final messages = <String>[];
  final messageController = TextEditingController();

  @override
  void dispose() {
    messageController.dispose();
    super.dispose();
  }

  void sendSample() {
    final message = messageController.text.trim();
    if (message.isEmpty) return;
    setState(() {
      messages.add(message);
      messageController.clear();
    });
  }

  Widget _messageBubble(String text, bool mine) => ChatBubble(
    mine: mine, time: 'Sample', child: SelectableText(text),
  );

  List<Map<String, dynamic>> get sampleBookings {
    final date = booking;
    if (date == null) return [];
    return [{
      'name': bookingName,
      'date': date.toIso8601String().substring(0, 10),
      'status': 'waiting',
      'token': 1,
      'clinicName': 'Sample Clinic',
      'doctorName': 'Dr. Alex Demo',
      'specialty': 'General Physician',
    }];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: tab == 2 ? AppBar(
        title: const Text('Dr. Alex Demo'),
        leading: BackButton(onPressed: () => setState(() => tab = 0)),
      ) : null,
      body: IndexedStack(index: tab, children: [
        HomeScreen(
          phone: '0000000000',
          reviewMode: true,
          onReviewChat: () => setState(() => tab = 2),
          onReviewBooked: (name) => setState(() {
            booking = DateTime.now();
            bookingName = name;
            tab = 1;
          }),
        ),
        HistoryScreen(phone: '0000000000', embedded: true, reviewBookings: sampleBookings),
        SafeArea(
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(8),child: OutlinedButton.icon(
              onPressed: () => Navigator.push(context,MaterialPageRoute(builder: (_) =>
                reviewBookingDirectory((name) => setState(() {
                  booking=DateTime.now();bookingName=name;tab=1;
                })))),
              icon:const Icon(Icons.calendar_month_outlined),label:const Text('Book Appointment'))),
            const Text('Sample chat · No payments'),
            Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [
              _messageBubble('Hello, welcome to the sample consultation.', false),
              for (final message in messages) _messageBubble(message, true),
            ])),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(child: TextField(controller: messageController,
                  minLines: 1, maxLines: 4, maxLength: 3000,
                  decoration: const InputDecoration(hintText: 'Message…', counterText: ''))),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: sendSample, tooltip: 'Send sample message',
                  icon: const Icon(Icons.send_rounded)),
              ]),
            ),
          ]),
        ),
        const ProfileScreen(phone: '0000000000', embedded: true, reviewMode: true),
      ]),
      bottomNavigationBar: DocQueBottomNavigationBar(
        currentIndex: tab == 1 ? 2 : tab == 2 ? 1 : tab,
        onTap: (index) => setState(() => tab = index == 1 ? 2 : index == 2 ? 1 : index),
      ),
    );
  }
}
