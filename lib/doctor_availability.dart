import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

/// A bounded heartbeat lease: closing the app never leaves an indefinite online badge.
class DoctorPresenceSession with WidgetsBindingObserver {
  final FirebaseApp app;
  Timer? timer;
  bool active = true, sending = false;
  DoctorPresenceSession(this.app);
  void start() { WidgetsBinding.instance.addObserver(this); beat(); timer = Timer.periodic(const Duration(seconds: 35), (_) => beat()); }
  Future<void> beat() async {
    if (!active || sending || FirebaseAuth.instanceFor(app: app).currentUser == null) return;
    sending = true;
    try { await FirebaseFunctions.instanceFor(app: app, region: 'asia-south1').httpsCallable('doctorHeartbeat').call(<String, dynamic>{}); }
    catch (_) { /* The lease expires automatically; never claim online after a failed heartbeat. */ }
    finally { sending = false; }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { active = state == AppLifecycleState.resumed; if (active) beat(); }
  void dispose() { timer?.cancel(); WidgetsBinding.instance.removeObserver(this); active = false; }
}
class DoctorAvailability extends StatefulWidget {
  final FirebaseApp app;
  final String doctorId;
  final bool controls;
  const DoctorAvailability({super.key, required this.app, required this.doctorId, this.controls = false});
  @override
  State<DoctorAvailability> createState() => _DoctorAvailabilityState();
}
class _DoctorAvailabilityState extends State<DoctorAvailability> {
  Timer? timer;
  bool busy = false;
  late Stream<DocumentSnapshot<Map<String, dynamic>>> availability;
  void bindAvailability() {
    availability = FirebaseFirestore.instanceFor(app: widget.app).collection('chatDoctors')
      .doc(widget.doctorId).snapshots(includeMetadataChanges: true);
  }
  @override
  void initState() { super.initState(); bindAvailability(); timer = Timer.periodic(const Duration(seconds: 15), (_) { if (mounted) setState(() {}); }); }
  @override
  void didUpdateWidget(covariant DoctorAvailability oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app || oldWidget.doctorId != widget.doctorId) bindAvailability();
  }
  @override
  void dispose() { timer?.cancel(); super.dispose(); }
  Future<void> toggle(bool value) async {
    if (busy) return;
    setState(() => busy = true);
    try { await FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1').httpsCallable('setDoctorAvailability').call({'accepting': value}); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is FirebaseFunctionsException ? e.message ?? 'Could not update availability.' : 'Could not update availability.'))); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: availability,
    builder: (context, snapshot) {
      final d = snapshot.data?.data();
      if (d == null || snapshot.hasError) return const Text('Availability unavailable', style: TextStyle(fontSize: 12));
      final until = d['onlineUntil'] as Timestamp?, seen = d['lastSeenAt'] as Timestamp?;
      final online = !snapshot.data!.metadata.isFromCache && until != null && until.toDate().isAfter(DateTime.now());
      final accepting = d['acceptingRequests'] == true && d['enabled'] == true && d['verified'] == true;
      final title = snapshot.data!.metadata.isFromCache ? 'Checking availability…' : online ? accepting ? 'Online · Accepting requests' : 'Online · Busy' : 'Offline';
      String lastSeen = '';
      if (!snapshot.data!.metadata.isFromCache && !online && seen != null) { final date = seen.toDate().toLocal(); lastSeen = ' · last seen ${date.day}/${date.month} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'; }
      if (widget.controls) return SwitchListTile.adaptive(title: Text(title), subtitle: const Text('Pause new requests anytime. Accepted consultations remain your responsibility.'), value: accepting, onChanged: busy || snapshot.data!.metadata.isFromCache ? null : toggle);
      return Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.circle, size: 8, color: online ? Colors.green.shade700 : Colors.grey), const SizedBox(width: 6), Flexible(child: Text('$title$lastSeen', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))]);
    });
}
