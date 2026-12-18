import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

String clinicToday() => DateTime.now().toUtc()
    .add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10);

class AppointmentAttendanceCard extends StatefulWidget {
  final String clinicId;
  final String bookingId;
  final Map<String, dynamic> booking;
  const AppointmentAttendanceCard({super.key, required this.clinicId,
    required this.bookingId, required this.booking});

  @override
  State<AppointmentAttendanceCard> createState() => _AppointmentAttendanceCardState();
}

class _AppointmentAttendanceCardState extends State<AppointmentAttendanceCard> {
  bool _busy = false;
  String? _error;

  Future<void> _act(String action) async {
    if (_busy) return;
    if (action == 'check_in' || action == 'request_rejoin') {
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(action == 'check_in' ? 'Have you arrived at the clinic?' : 'Request to rejoin?'),
        content: Text(action == 'check_in'
          ? 'Reception will confirm your arrival. Your place in the queue stays the same.'
          : 'If reception approves, you will receive a new token at the end of today’s queue.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Go back')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm'))],
      ));
      if (confirmed != true || !mounted) return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await FirebaseFunctions.instanceFor(region: 'asia-south1')
        .httpsCallable('requestAppointmentAttendance')
        .call({'clinicId': widget.clinicId, 'bookingId': widget.bookingId, 'action': action});
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? 'Could not update your appointment. Try again.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not confirm the update. Check your connection and retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final booking = widget.booking;
    if (booking['date'] != clinicToday()) return const SizedBox.shrink();
    final missed = booking['status'] == 'noshow';
    if (!missed && booking['status'] != 'waiting') return const SizedBox.shrink();
    final checkIn = booking['checkInStatus'];
    final rejoin = booking['rejoinStatus'];
    final confirmed = checkIn == 'confirmed';
    final pending = missed ? rejoin == 'requested' : checkIn == 'requested';
    final declined = missed && rejoin == 'declined';
    final title = missed ? 'Missed your token?' : confirmed ? 'You’re checked in' : 'Arriving at the clinic';
    final message = missed
      ? pending ? 'Your return request is with reception. Your new token will appear here if approved.'
        : declined ? 'Reception declined your request. Contact the clinic to arrange another visit.'
        : 'You can ask reception to add you back to today’s queue.'
      : confirmed ? 'Reception has confirmed your arrival. Watch your token for your turn.'
        : pending ? 'Arrival sent. Reception will confirm your check-in.'
        : 'Let reception know once you are at the clinic.';
    return Card(margin: const EdgeInsets.only(bottom: 16), child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Icon(missed ? Icons.event_repeat : Icons.location_on_outlined),
          const SizedBox(width: 10), Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium))]),
        const SizedBox(height: 8), Text(message),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error))),
        if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: LinearProgressIndicator()),
        if (!pending && !declined && (missed || !confirmed)) ...[
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: _busy ? null : () => _act(missed ? 'request_rejoin' : 'check_in'),
            icon: Icon(missed ? Icons.queue : Icons.check_circle_outline),
            label: Text(missed ? 'Request to rejoin' : 'I’ve arrived')),
        ],
        if (missed && pending) TextButton(onPressed: _busy ? null : () => _act('cancel_rejoin'), child: const Text('Withdraw request')),
      ]),
    ));
  }
}

class StaffAttendanceActions extends StatefulWidget {
  final FirebaseApp app;
  final String clinicId;
  final String bookingId;
  const StaffAttendanceActions({super.key, required this.app, required this.clinicId, required this.bookingId});
  @override
  State<StaffAttendanceActions> createState() => _StaffAttendanceActionsState();
}

class _StaffAttendanceActionsState extends State<StaffAttendanceActions> {
  bool _busy = false;
  String? _message;
  late final _stream = FirebaseFirestore.instanceFor(app: widget.app).collection('clinic')
    .doc(widget.clinicId).collection('bookings').doc(widget.bookingId).snapshots();

  Future<void> _act(String action, Map<String, dynamic> booking) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(action == 'approve_rejoin' ? 'Add to the end of the queue?'
        : action == 'decline_rejoin' ? 'Decline this return request?' : 'Confirm this patient is here?'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Go back')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm'))],
    ));
    if (confirmed != true || !mounted) return;
    setState(() { _busy = true; _message = null; });
    try {
      final result = await FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1')
        .httpsCallable('reviewAppointmentAttendance').call({
          'clinicId': widget.clinicId, 'bookingId': widget.bookingId, 'action': action,
          if (action != 'confirm_arrival') 'requestVersion': booking['rejoinRequestVersion'],
        });
      final data = Map<String, dynamic>.from(result.data as Map);
      if (mounted) setState(() => _message = action == 'approve_rejoin'
        ? 'Added with token #${data['token']}.' : action == 'decline_rejoin' ? 'Return request declined.' : 'Arrival confirmed.');
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _message = error.message ?? 'Could not update the appointment.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not confirm the update. Refresh and retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: _stream, builder: (context, snapshot) {
      final data = snapshot.data?.data();
      if (snapshot.hasError) return const ListTile(title: Text('Could not load attendance. Reopen this appointment to retry.'));
      if (data == null) return const LinearProgressIndicator();
      final today = data['date'] == clinicToday();
      final canConfirm = today && data['status'] == 'waiting' && data['checkInStatus'] != 'confirmed';
      final canRejoin = today && data['status'] == 'noshow' && data['rejoinStatus'] == 'requested';
      return Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (data['checkInStatus'] == 'confirmed' && data['status'] == 'waiting') const Text('Arrival confirmed'),
          if (canConfirm) FilledButton.tonalIcon(onPressed: _busy ? null : () => _act('confirm_arrival', data),
            icon: const Icon(Icons.how_to_reg), label: Text(data['checkInStatus'] == 'requested' ? 'Confirm requested check-in' : 'Confirm patient arrival')),
          if (canRejoin) ...[
            const Text('This patient has asked to return to today’s queue.'), const SizedBox(height: 10),
            FilledButton(onPressed: _busy ? null : () => _act('approve_rejoin', data), child: const Text('Approve · add to end')),
            TextButton(onPressed: _busy ? null : () => _act('decline_rejoin', data), child: const Text('Decline request')),
          ],
          if (data['status'] == 'noshow' && !canRejoin) const Text('No pending return request. The patient can request to rejoin from their appointment.'),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_message!)),
        ],
      ));
    },
  );
}
