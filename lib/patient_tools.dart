import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_layout.dart';
import 'token_screen.dart';
import 'history_screen.dart';

String _amount(num paise) => '₹${(paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2)}';
String _when(dynamic timestamp) {
  final DateTime? d = timestamp is Timestamp ? timestamp.toDate().toLocal()
    : timestamp is num ? DateTime.fromMillisecondsSinceEpoch(timestamp.toInt()).toLocal() : null;
  return d == null ? 'Not recorded' : '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
Future<dynamic> _call(FirebaseApp app, String name, Map<String, dynamic> data) async =>
  (await FirebaseFunctions.instanceFor(app: app, region: 'asia-south1').httpsCallable(name)
    .call(data).timeout(const Duration(seconds: 20))).data;
String _friendly(Object e) {
  if (e is TimeoutException) return 'The server took too long to respond. Please retry.';
  if (e is FirebaseFunctionsException) {
    switch (e.code) {
      case 'not-found':
      case 'unimplemented': return 'This service is not available yet. Please try again later.';
      case 'unauthenticated': return 'Your session expired. Please sign in again.';
      case 'unavailable':
      case 'deadline-exceeded': return 'Could not reach the server. Check your connection and retry.';
      case 'permission-denied': return 'This account cannot access this record. Check which account you signed in with.';
      case 'internal':
      case 'unknown': return 'The service could not complete this request. Please retry shortly.';
      default: return e.message ?? 'Please try again.';
    }
  }
  return 'Could not complete the request. Please try again.';
}

class CurrentAppointmentCard extends StatefulWidget {
  const CurrentAppointmentCard({super.key});
  @override
  State<CurrentAppointmentCard> createState() => _CurrentAppointmentCardState();
}
class _CurrentAppointmentCardState extends State<CurrentAppointmentCard> with WidgetsBindingObserver {
  Map<String, dynamic>? appointment;
  String? error;
  bool busy = false, started = false, foreground = true;
  Timer? timer;
  StreamSubscription<User?>? authChanges;
  String? accountUid, errorCode;
  int accountRevision = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    accountUid = FirebaseAuth.instance.currentUser?.uid;
    authChanges = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (!mounted || user?.uid == accountUid) return;
      accountRevision++;
      setState(() { accountUid = user?.uid; appointment = null; error = null; errorCode = null; busy = false; });
      if (user != null) refresh();
    });
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies(); timer?.cancel();
    if (TickerMode.valuesOf(context).enabled && foreground) {
      if (!started) { started = true; Future.microtask(refresh); }
      else Future.microtask(refresh);
      timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (foreground && mounted && TickerMode.valuesOf(context).enabled) {
      refresh(); timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    }
  }
  Future<void> refresh() async {
    if (!mounted || busy || !foreground || !TickerMode.valuesOf(context).enabled || FirebaseAuth.instance.currentUser == null) return;
    final revision = accountRevision;
    setState(() => busy = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final result = await _call(Firebase.app(), 'getCurrentAppointment', {
        'clinicId': prefs.getString('myClinicId'), 'bookingId': prefs.getString('myBookingId'),
      }).timeout(const Duration(seconds: 15));
      if (mounted && revision == accountRevision) setState(() { appointment = result['appointment'] == null ? null : Map<String, dynamic>.from(result['appointment'] as Map); error = null; errorCode = null; });
    } catch (e) {
      if (mounted && revision == accountRevision) {
        final code = e is FirebaseFunctionsException ? e.code : e is TimeoutException ? 'timeout' : 'client-error';
        if (kDebugMode) debugPrint('[DocQue appointment] getCurrentAppointment: $code');
        setState(() { error = _friendly(e); errorCode = code; });
      }
    } finally { if (mounted && revision == accountRevision) setState(() => busy = false); }
  }
  @override
  void dispose() { timer?.cancel(); authChanges?.cancel(); WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final a = appointment;
    if (a == null && error == null) return const SizedBox.shrink();
    if (a == null) return Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 0), child: AppSectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Appointment update unavailable', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8), Text(error!),
        if (kDebugMode && errorCode != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: SelectableText('Developer: getCurrentAppointment · $errorCode', style: Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height: 8), TextButton(onPressed: busy ? null : refresh, child: Text(busy ? 'Checking…' : 'Retry'))])));
    return Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 0), child: AppSectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(Icons.confirmation_number_outlined, color: Theme.of(context).colorScheme.primary), const SizedBox(width: 8),
        const Expanded(child: Text('Your appointment today', style: TextStyle(fontWeight: FontWeight.w700))),
        IconButton(onPressed: busy ? null : refresh, tooltip: 'Refresh appointment', icon: const Icon(Icons.refresh_rounded, size: 20))]),
      Text('${a['clinicName']}', style: Theme.of(context).textTheme.titleLarge),
      if ((a['doctorName'] as String? ?? '').isNotEmpty) Text('${a['doctorName']}'),
      if ((a['name'] as String? ?? '').isNotEmpty) Text('Patient: ${a['name']}', style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 16),
      Wrap(spacing: 22, runSpacing: 12, children: [
        _stat(context, 'Your token', '#${a['token']}'),
        _stat(context, 'Patients ahead', '${a['patientsAhead']}'),
        _stat(context, 'Estimated wait', '~${a['estimatedMinutes']} min'),
      ]),
      const SizedBox(height: 12),
      if ((a['delayMinutes'] as num? ?? 0) > 0) Text('Includes a reported ${a['delayMinutes']}-minute delay.'),
      Text(error != null ? 'Showing an earlier update. $error' : 'Estimate only · refreshes every 30 seconds', style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 14),
      SizedBox(width: double.infinity, child: ElevatedButton(onPressed: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => TokenScreen(yourToken: a['token'] as int, clinicId: a['clinicId'] as String, bookingId: a['bookingId'] as String?)));
        refresh();
      }, child: const Text('Track queue'))),
      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryScreen(
        phone: (FirebaseAuth.instance.currentUser?.phoneNumber ?? '').replaceFirst('+91', '')))), child: const Text('View all appointments')),
      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PaymentRecordScreen(
        kind: 'booking', clinicId: a['clinicId'] as String, sourceId: a['bookingId'] as String))), child: const Text('Payment details & help')),
    ])));
  }
  Widget _stat(BuildContext context, String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: Theme.of(context).textTheme.titleLarge), Text(label, style: Theme.of(context).textTheme.bodySmall),
  ]);
}

class PaymentRecordScreen extends StatefulWidget {
  final String kind, sourceId;
  final String? clinicId;
  final FirebaseApp? app;
  const PaymentRecordScreen({super.key, required this.kind, required this.sourceId, this.clinicId, this.app});
  @override
  State<PaymentRecordScreen> createState() => _PaymentRecordScreenState();
}
class _PaymentRecordScreenState extends State<PaymentRecordScreen> {
  late final FirebaseApp app = widget.app ?? Firebase.app();
  Map<String, dynamic> get refs => {'kind': widget.kind, 'sourceId': widget.sourceId, if (widget.clinicId != null) 'clinicId': widget.clinicId};
  late Future<dynamic> cases = _call(app, 'getPaymentHelp', refs);
  DocumentReference<Map<String, dynamic>> get record => widget.kind == 'consultation'
    ? FirebaseFirestore.instanceFor(app: app).collection('consultations').doc(widget.sourceId)
    : FirebaseFirestore.instanceFor(app: app).collection('clinic').doc(widget.clinicId!).collection('bookings').doc(widget.sourceId);
  Future<void> help(bool paid) async {
    final sent = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _PaymentHelpForm(app: app, refs: refs, paid: paid)));
    if (sent == true && mounted) setState(() => cases = _call(app, 'getPaymentHelp', refs));
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Payment details'), actions: [
    IconButton(tooltip: 'Refresh support status', onPressed: () => setState(() => cases = _call(app, 'getPaymentHelp', refs)), icon: const Icon(Icons.refresh_rounded)),
  ]), body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(stream: record.snapshots(), builder: (context, snap) {
    if (snap.hasError) return const AppEmptyState(icon: Icons.lock_outline, title: 'Record unavailable', message: 'Please reconnect or sign in to the account used for this payment.');
    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
    final d = snap.data!.data();
    if (d == null) return const AppEmptyState(icon: Icons.receipt_long_outlined, title: 'No payment record', message: 'This record is not available.');
    final paid = d['paymentStatus'] == 'paid';
    final num? paise = widget.kind == 'consultation' ? (d['feePaise'] is num ? d['feePaise'] as num : null) : d['bookingFee'] is num ? (d['bookingFee'] as num) * 100 : null;
    final paymentId = d['paymentId'] ?? d['razorpayPaymentId'];
    final orderId = d['orderId'] ?? d['razorpayOrderId'];
    final summary = 'DocQue payment record\nReference: ${widget.sourceId}\nStatus: ${d['paymentStatus'] ?? 'not recorded'}\nAmount: ${paise == null ? 'not recorded' : _amount(paise)}\nPayment ID: ${paymentId ?? 'not recorded'}\nOrder ID: ${orderId ?? 'not recorded'}';
    return AppPageBody(child: ListView(padding: const EdgeInsets.all(20), children: [
      AppSectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(paid ? Icons.check_circle_outline : Icons.receipt_long_outlined, color: Theme.of(context).colorScheme.primary, size: 30),
        const SizedBox(height: 14), Text(paise == null ? 'Amount not recorded' : _amount(paise), style: Theme.of(context).textTheme.headlineMedium),
        Text(paid ? 'Payment confirmed' : 'Payment status: ${d['paymentStatus'] ?? 'not recorded'}'),
        if (widget.kind == 'booking' && d['refundStatus'] != null) Text('Refund: ${d['refundStatus']}'.replaceAll('_', ' ')),
        if (widget.kind == 'booking' && d['refundedPaise'] is num && d['refundedPaise'] > 0) Text('Refunded: ${_amount(d['refundedPaise'] as num)}'),
        const SizedBox(height: 14),
        AppInfoRow(icon: Icons.medical_services_outlined, title: 'Service', value: widget.kind == 'consultation' ? '${d['doctorName'] ?? 'Doctor'} · text consultation' : 'Clinic booking fee'),
        AppInfoRow(icon: Icons.schedule, title: 'Paid at', value: _when(d['paidAt'])),
        AppInfoRow(icon: Icons.tag, title: 'Booking / consultation reference', value: widget.sourceId),
        if (paymentId != null) SelectableText('Payment ID: $paymentId'),
        if (orderId != null) SelectableText('Order ID: $orderId'),
        const SizedBox(height: 10), OutlinedButton.icon(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: summary));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment references copied.')));
        }, icon: const Icon(Icons.copy_outlined), label: const Text('Copy payment references')),
      ])),
      const SizedBox(height: 14),
      const AppNotice(text: 'This is a payment record, not a tax invoice. A refund request does not mean a refund has been processed.'),
      if (widget.kind == 'booking' && d['consultationFee'] is num) Padding(padding: const EdgeInsets.only(top: 14),
        child: AppNotice(text: 'Consultation fee listed separately: ${_amount((d['consultationFee'] as num) * 100)}. This is not included in the online booking-fee record.')),
      const SizedBox(height: 20), Text('Help & refund review', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8), const Text('Report a payment problem or ask for a refund review. Support handles requests manually.'),
      const SizedBox(height: 14), SizedBox(width: double.infinity, child: ElevatedButton(onPressed: () => help(paid), child: const Text('Get payment help'))),
      const SizedBox(height: 14),
      FutureBuilder<dynamic>(future: cases, builder: (context, result) {
        if (result.hasError) return AppNotice(text: '${_friendly(result.error!)} Tap refresh to retry.');
        if (!result.hasData) return const LinearProgressIndicator();
        final list = (result.data['cases'] as List? ?? []).whereType<Map>().toList();
        if (list.isEmpty) return const Text('No payment-help requests for this record yet.');
        return Column(children: list.map((c) => Padding(padding: const EdgeInsets.only(bottom: 12), child: AppSectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(c['category'] == 'refund' ? 'Refund review' : 'Payment support', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6), Text('${c['status']}'.replaceAll('_', ' ')),
          Text('Requested: ${_when(c['createdAtMillis'])}', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6), SelectableText('Case: ${c['caseId']}'),
          if (c['reason'] is String) Padding(padding: const EdgeInsets.only(top: 8), child: Text(c['reason'] as String)),
          if (c['response'] is String) Padding(padding: const EdgeInsets.only(top: 10), child: Text(c['response'] as String)),
          if (c['refundReference'] is String) SelectableText('Refund reference: ${c['refundReference']}'),
        ])))).toList());
      }),
    ]));
  }));
}

class _PaymentHelpForm extends StatefulWidget {
  final FirebaseApp app;
  final Map<String, dynamic> refs;
  final bool paid;
  const _PaymentHelpForm({required this.app, required this.refs, required this.paid});
  @override
  State<_PaymentHelpForm> createState() => _PaymentHelpFormState();
}
class _PaymentHelpFormState extends State<_PaymentHelpForm> {
  final reason = TextEditingController();
  final keyForm = GlobalKey<FormState>();
  String category = 'payment';
  String? error;
  bool busy = false;
  @override
  void dispose() { reason.dispose(); super.dispose(); }
  Future<void> submit() async {
    if (busy || !(keyForm.currentState?.validate() ?? false)) return;
    setState(() { busy = true; error = null; });
    try {
      await _call(widget.app, 'openPaymentHelp', {...widget.refs, 'category': category, 'reason': reason.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) { if (mounted) setState(() => error = e is TimeoutException
      ? 'Confirmation is delayed. Retry the same request to check it; an existing case will be reused.' : _friendly(e)); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Payment help')),
    bottomNavigationBar: AppActionBar(child: SizedBox(width: double.infinity, child: ElevatedButton(onPressed: busy ? null : submit, child: Text(busy ? 'Sending…' : 'Send support request')))),
    body: AppPageBody(child: Form(key: keyForm, child: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('What do you need help with?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      const SizedBox(height: 14), Wrap(spacing: 8, children: [
        for (final c in ['payment', if (widget.paid) 'refund', 'other']) ChoiceChip(label: Text(c == 'refund' ? 'Refund review' : c == 'payment' ? 'Payment issue' : 'Other'),
          selected: category == c, onSelected: busy ? null : (_) => setState(() => category = c)),
      ]),
      const SizedBox(height: 16), TextFormField(controller: reason, enabled: !busy, minLines: 4, maxLines: 7, maxLength: 1500,
        validator: (v) => (v ?? '').trim().length < 10 ? 'Please enter at least 10 characters.' : null,
        decoration: const InputDecoration(labelText: 'Describe the issue', hintText: 'Do not include passwords, OTPs or card details.')),
      const AppNotice(text: 'Submitting records a support case for manual review. It does not automatically cancel a consultation, refund money or promise a response time.'),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 14), child: AppNotice(text: error!, error: true)),
    ]))),
  );
}
