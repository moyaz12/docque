import 'package:docqueue/checkout_guard.dart';
import 'package:docqueue/chat_widgets.dart';
import 'package:docqueue/clinic_hours.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Payment retries require an explicit backend decision', () {
    expect(canResumeOrder({'status': 'pending'}), isFalse);
    expect(
      canResumeOrder({'status': 'pending', 'retryAllowed': false}),
      isFalse,
    );
    expect(
      canResumeOrder({'status': 'confirmed', 'retryAllowed': true}),
      isFalse,
    );
    expect(canResumeOrder({'status': 'pending', 'retryAllowed': true}), isTrue);
  });
  test(
    'Chat checkout rejects different fees, stale IDs, test and paid chats',
    () {
      final room = {
        'status': 'accepted',
        'paymentStatus': 'unpaid',
        'feePaise': 2500,
        'orderId': 'a',
      };
      final order = {'orderId': 'a', 'amount': 2500, 'keyId': 'test'};
      expect(matchesChatOrder(order, room), isTrue);
      expect(matchesChatOrder({...order, 'amount': 1900}, room), isFalse);
      expect(matchesChatOrder({...order, 'orderId': 'b'}, room), isFalse);
      expect(matchesChatOrder(order, {...room, 'isFreeTest': true}), isFalse);
      expect(
        matchesChatOrder(order, {...room, 'paymentStatus': 'paid'}),
        isFalse,
      );
    },
  );
  test('Doctor initials handle titles, blank names and single names', () {
    expect(chatInitials(' Dr. Nila Shah '), 'NS');
    expect(chatInitials('Dr Yash'), 'Y');
    expect(chatInitials('  '), '?');
  });
  test('Inbox filters respect roles, case and closed status', () {
    final row = {
      'doctorName': 'Dr Asha',
      'doctorSpecialty': 'Skin',
      'doctorUnread': 1,
      'status': 'completed',
    };
    expect(matchesChat(row, InboxFilter.closed, ' SKin '), isTrue);
    expect(matchesChat(row, InboxFilter.unread, 'Asha'), isFalse);
    expect(matchesChat(row, InboxFilter.unread, 'asha', doctor: true), isTrue);
    expect(matchesChat(row, InboxFilter.all, 'Dentist'), isFalse);
    expect(
      matchesChat({...row, 'status': 'active'}, InboxFilter.closed, ''),
      isFalse,
    );
  });
  test('Clinic hours cover overnight and normal shifts', () {
    expect(clinicIsOpen(22, 21, 6), isTrue);
    expect(clinicIsOpen(5, 21, 6), isTrue);
    expect(clinicIsOpen(6, 21, 6), isFalse);
    expect(clinicIsOpen(9, 9, 18), isTrue);
    expect(clinicIsOpen(18, 9, 18), isFalse);
    expect(clinicIsOpen(23, 0, 24), isTrue);
  });
  testWidgets('Receipts are explicit and only appear on outgoing messages', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ChatBubble(
                mine: true,
                time: '09:30',
                receipt: ChatReceipt.sent,
                child: Text('First'),
              ),
              ChatBubble(
                mine: true,
                time: '09:31',
                receipt: ChatReceipt.delivered,
                child: Text('Second'),
              ),
              ChatBubble(
                mine: true,
                time: '09:32',
                receipt: ChatReceipt.read,
                child: Text('Third'),
              ),
              ChatBubble(mine: false, time: '09:33', child: Text('Reply')),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.done_rounded), findsOneWidget);
    expect(find.byIcon(Icons.done_all_rounded), findsNWidgets(2));
    expect(find.text('Read'), findsOneWidget);
  });
  testWidgets('Inbox handles large text, long names and unread counts', (
    tester,
  ) async {
    bool tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: ChatRow(
                title: 'Dr. Long sample name',
                specialty: 'General medicine',
                preview: 'Voice note',
                time: '11:45',
                unread: 120,
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Voice note'));
    expect(tapped, isTrue);
    expect(find.text('99+'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
