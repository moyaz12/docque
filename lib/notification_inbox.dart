import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'consultation_screens.dart';
import 'history_screen.dart';
import 'patient_tools.dart';
import 'token_screen.dart';

class NotificationInboxButton extends StatelessWidget {
  final FirebaseApp? app;
  const NotificationInboxButton({super.key, this.app});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Notification inbox', icon: const Icon(Icons.notifications_outlined),
    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NotificationInboxScreen(app: app ?? Firebase.app()))),
  );
}

class NotificationInboxScreen extends StatefulWidget {
  final FirebaseApp app;
  const NotificationInboxScreen({super.key, required this.app});
  @override
  State<NotificationInboxScreen> createState() => _NotificationInboxScreenState();
}

class _NotificationInboxScreenState extends State<NotificationInboxScreen> {
  final List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _opening = false;
  String? _cursor;
  String? _error;
  StreamSubscription<User?>? _authSubscription;
  late final _functions = FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1');
  late final String? _uid = FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid;
  bool get _sameAccount => _uid != null && FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid == _uid;

  @override
  void initState() {
    super.initState();
    _load();
    _authSubscription = FirebaseAuth.instanceFor(app: widget.app).authStateChanges().listen((user) {
      if (mounted && user?.uid != _uid) setState(() {
        _items.clear(); _cursor = null;
        _error = 'Your account changed. Close this screen and sign in again.';
      });
    });
  }

  @override
  void dispose() { _authSubscription?.cancel(); super.dispose(); }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() { _loading = true; _error = null; });
    try {
      if (!_sameAccount) throw StateError('Account changed');
      final response = await _functions.httpsCallable('getNotificationInbox')
        .call({if (more && _cursor != null) 'cursor': _cursor});
      if (!mounted || !_sameAccount) return;
      final data = Map<String, dynamic>.from(response.data as Map);
      final page = (data['items'] as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();
      setState(() {
        if (!more) _items.clear();
        final seen = _items.map((item) => item['id']).toSet();
        _items.addAll(page.where((item) => !seen.contains(item['id'])));
        _cursor = data['nextCursor'] as String?;
      });
    } catch (_) {
      if (mounted) setState(() => _error = _sameAccount ? 'Could not load updates. Pull down to retry.' : 'Your account changed. Close this screen and sign in again.');
    } finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _markRead(List<String> ids) async {
    for (var start = 0; start < ids.length; start += 30) {
      if (!_sameAccount) throw StateError('Account changed');
      final batch = ids.skip(start).take(30).toList();
      await _functions.httpsCallable('markNotificationsRead').call({'ids': batch});
      if (mounted) setState(() {
        for (final item in _items) { if (batch.contains(item['id'])) item['read'] = true; }
      });
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    if (_opening) return;
    setState(() { _opening = true; _error = null; });
    try {
      if (!_sameAccount) throw StateError('Account changed');
      final target = Map<String, dynamic>.from(item['target'] as Map);
      Widget screen;
      if (target['kind'] == 'consultation') {
        screen = ConsultationRoom(app: widget.app, consultationId: target['consultationId'] as String);
      } else if (target['kind'] == 'payment') {
        screen = PaymentRecordScreen(app: widget.app, kind: target['sourceKind'] as String,
          sourceId: target['sourceId'] as String, clinicId: target['clinicId'] as String?);
      } else {
        final snapshot = await FirebaseFirestore.instanceFor(app: widget.app).collection('clinic')
          .doc(target['clinicId'] as String).collection('bookings').doc(target['bookingId'] as String).get();
        final booking = snapshot.data();
        final user = FirebaseAuth.instanceFor(app: widget.app).currentUser;
        if (booking == null || user == null || (booking['ownerUid'] != null
            ? booking['ownerUid'] != user.uid : '+91${booking['phone']}' != user.phoneNumber)) {
          throw StateError('Appointment unavailable');
        }
        if (booking['date'] == DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10) &&
            ['waiting', 'noshow'].contains(booking['status']) && booking['token'] is int) {
          screen = TokenScreen(clinicId: target['clinicId'] as String,
            bookingId: target['bookingId'] as String, yourToken: booking['token'] as int);
        } else {
          screen = HistoryScreen(phone: booking['phone'] as String);
        }
      }
      // Navigation remains available if saving the read marker temporarily fails.
      try { await _markRead([item['id'] as String]); } catch (_) {}
      if (mounted && _sameAccount) await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    } catch (_) {
      if (mounted) setState(() => _error = 'This update could not be opened. Refresh and check your account.');
    } finally { if (mounted) setState(() => _opening = false); }
  }

  Future<void> _markLoadedRead() async {
    if (_opening) return;
    setState(() => _opening = true);
    try { await _markRead(_items.where((item) => item['read'] != true).map((item) => item['id'] as String).toList()); }
    catch (_) { if (mounted) setState(() => _error = 'Could not mark updates read. Please retry.'); }
    finally { if (mounted) setState(() => _opening = false); }
  }

  String _timeLabel(dynamic millis) {
    if (millis is! num) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(millis.toInt()).toLocal();
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(date));
    return '${MaterialLocalizations.of(context).formatShortDate(date)} · $time';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications'), actions: [
      IconButton(tooltip: 'Mark loaded updates read', onPressed: _opening || _items.isEmpty ? null : _markLoadedRead,
        icon: const Icon(Icons.done_all)),
    ]),
    body: RefreshIndicator(onRefresh: _load, child: ListView(
      physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(16), children: [
        if (_loading || _opening) const LinearProgressIndicator(),
        if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
        if (!_loading && _items.isEmpty && _error == null) Padding(
          padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
          child: Column(children: [Icon(Icons.notifications_none, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16), Text('You’re all caught up', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8), const Text('New appointment, chat and payment updates will appear here.', textAlign: TextAlign.center)])),
        for (final item in _items) Card(child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: Icon(item['target']?['kind'] == 'consultation' ? Icons.chat_bubble_outline :
            item['target']?['kind'] == 'payment' ? Icons.receipt_long_outlined : Icons.event_note_outlined),
          title: Text(item['title'] as String, style: TextStyle(fontWeight: item['read'] == true ? FontWeight.w500 : FontWeight.w700)),
          subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item['body'] as String), const SizedBox(height: 6),
              Text(_timeLabel(item['createdAtMillis']), style: Theme.of(context).textTheme.labelSmall),
            ])),
          trailing: item['read'] == true ? const Icon(Icons.chevron_right) : Icon(Icons.circle, size: 9, color: Theme.of(context).colorScheme.primary),
          onTap: _opening ? null : () => _open(item),
        )),
        if (_cursor != null) TextButton(onPressed: _loading ? null : () => _load(more: true), child: const Text('Load earlier updates')),
      ],
    )),
  );
}
