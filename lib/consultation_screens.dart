import 'doctor_wallet.dart';
import 'doctor_availability.dart';
import 'notification_inbox.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'app_theme.dart';
import 'app_layout.dart';
import 'patient_tools.dart';
import 'chat_images.dart';
import 'chat_voice.dart';
import 'doctor_session.dart';
import 'app_route_observer.dart';
import 'consultation_notifications.dart';

String _money(num paise) => '₹${(paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2)}';
bool _freeTest(Map<String, dynamic> c) => c['isFreeTest'] == true && c['feePaise'] == 0 && c['paymentStatus'] == 'not_required';
num _profileFee(Map<String, dynamic> d) => d['freeChatTest'] == true ? 0 : d['feePaise'] as num;
String _status(Map<String, dynamic> c) {
  final raw = c['status'] as String? ?? 'requested';
  if (raw == 'requested' && c['requestExpiresAt'] is Timestamp && (c['requestExpiresAt'] as Timestamp).toDate().isBefore(DateTime.now())) return 'Request expired · no charge';
  if (raw == 'active') {
    final first = c['firstReplyBy'] as Timestamp?;
    final end = c['expiresAt'] as Timestamp?;
    if (!_freeTest(c) && c['firstDoctorReplyAt'] == null && first != null && first.toDate().isBefore(DateTime.now())) return 'Reply overdue · support available';
    if (end != null && end.toDate().isBefore(DateTime.now())) return 'Consultation window ended';
  }
  if (_freeTest(c) && raw == 'active') return 'Free test chat · ₹0';
  return const {'requested':'Awaiting doctor', 'accepted':'Accepted · payment required',
    'active':'Chat open', 'completed':'Completed', 'declined':'Declined · no charge',
    'cancelled':'Cancelled', 'expired':'Expired', 'refund_requested':'Refund review requested'}[raw] ?? raw;
}
String _date(Timestamp? value) {
  if (value == null) return 'Updating…';
  final d = value.toDate().toLocal();
  return '${d.day}/${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
String _messageTime(Timestamp? stamp) {
  if (stamp == null) return 'Sending…';
  final d = stamp.toDate().toLocal();
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
String _messageDay(Timestamp? stamp) {
  if (stamp == null) return 'Today';
  final d = stamp.toDate().toLocal(), now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'Today';
  return '${d.day}/${d.month}/${d.year}';
}
class _ChatApi {
  final FirebaseApp app;
  _ChatApi(this.app);
  FirebaseFirestore get db => FirebaseFirestore.instanceFor(app: app);
  String get uid => FirebaseAuth.instanceFor(app: app).currentUser!.uid;
  Future<dynamic> call(String name, Map<String, dynamic> data) async =>
      (await FirebaseFunctions.instanceFor(app: app, region: 'asia-south1').httpsCallable(name).call(data).timeout(const Duration(seconds: 20))).data;
}
void _error(BuildContext context, Object error) {
  final message = error is StateError ? error.message : error is TimeoutException ? 'Confirmation is delayed. Reopen the conversation to check its status, or retry the same message draft.' : error is FirebaseFunctionsException ? error.message : 'Could not complete the action. Check your connection and try again.';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message ?? 'Please try again.')));
}

/// Diagnostics read only the same authorized query; no broader collection reads.
class _ChatQueryStatus extends StatelessWidget {
  final _ChatApi api;
  final Query<Map<String, dynamic>> query;
  final String title;
  final Object? error;
  final bool? fromCache;
  const _ChatQueryStatus({required this.api, required this.query,
    required this.title, this.error, this.fromCache});

  String get connection => 'Project: ${api.app.options.projectId}\n'
      'App: ${api.app.name}\n'
      'Signed in: ${FirebaseAuth.instanceFor(app: api.app).currentUser != null}\n'
      'Database: (default)';
  String describe(Object e) => e is FirebaseException
      ? '${e.code}: ${e.message ?? "No additional detail"}' : e.toString();

  Future<void> checkServer(BuildContext context) async {
    final result = query.get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 15));
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Server connection check'),
      content: FutureBuilder<QuerySnapshot<Map<String, dynamic>>>(
        future: result,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
          }
          final details = snapshot.hasError
              ? 'Server query failed.\n${describe(snapshot.error!)}'
              : 'Server query succeeded.\nMatching documents: ${snapshot.data!.docs.length}';
          if (kDebugMode) debugPrint('[DocQue chat] $connection\n$details');
          return SingleChildScrollView(child: SelectableText(kDebugMode
              ? '$connection\n\n$details'
              : snapshot.hasError ? 'Could not connect. Please try again.'
                  : 'Connected. Matches: ${snapshot.data!.docs.length}'));
        },
      ),
      actions: [MotionPress(child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (kDebugMode && error != null) debugPrint('[DocQue chat] $connection\n${describe(error!)}');
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(error != null ? Icons.cloud_off_outlined : Icons.person_search_outlined,
          color: Theme.of(context).colorScheme.primary, size: 38),
        const SizedBox(height: 14), Text(title, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        MotionPress(child: OutlinedButton(onPressed: () => checkServer(context), child: const Text('Check server'))),
        if (kDebugMode) ...[
          const SizedBox(height: 20),
          SelectableText('Debug details\n$connection\n'
            '${fromCache == null ? "" : fromCache! ? "Snapshot: local cache (not server-confirmed)" : "Snapshot: server-confirmed"}'
            '${error == null ? "" : "\n${describe(error!)}"}',
            style: Theme.of(context).textTheme.bodySmall),
        ],
      ])));
  }
}

/// Patient inbox and approved doctor directory. Queries always constrain ownership.
class ConsultationHub extends StatefulWidget {
  final FirebaseApp? app;
  final bool doctor;
  const ConsultationHub({super.key, this.app, this.doctor = false});
  @override
  State<ConsultationHub> createState() => _ConsultationHubState();
}
class _ConsultationHubState extends State<ConsultationHub> {
  bool get doctor => widget.doctor;
  FirebaseApp? get app => widget.app;
  late final _ChatApi api = _ChatApi(app ?? Firebase.app());
  DoctorPresenceSession? presence;
  @override
  void initState() {
    super.initState();
    ConsultationNotifications.watch(api.app);
    if (doctor) { presence = DoctorPresenceSession(api.app)..start(); }
  }
  @override
  void dispose() { presence?.dispose(); super.dispose(); }
  late final Stream<QuerySnapshot<Map<String, dynamic>>> inbox = api.db.collection('consultations')
    .where(doctor ? 'doctorUid' : 'patientUid', isEqualTo: api.uid).orderBy('updatedAt', descending: true).limit(100).snapshots();
  Future<void> notificationSettings() async {
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: const Text('Chat notifications'),
      content: ValueListenableBuilder<String>(valueListenable: ConsultationNotifications.status(api.app), builder: (_, value, __) => Text(value)),
      actions: [TextButton(onPressed: () => ConsultationNotifications.sync(api.app, requestPermission: true), child: const Text('Enable / retry')),
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))]));
  }
  @override
  Widget build(BuildContext context) {
    final signedIn = FirebaseAuth.instanceFor(app: api.app).currentUser != null;
    return DefaultTabController(length: doctor ? 1 : 2, animationDuration: motionReduced(context) ? Duration.zero : const Duration(milliseconds: 220), child: Scaffold(
      appBar: AppBar(title: Text(doctor ? 'Doctor consultations' : 'Doctor chat'), actions: [
        if (doctor) IconButton(tooltip: 'Wallet & earnings', icon: const Icon(Icons.account_balance_wallet_outlined), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorWalletScreen(app: api.app)))),
        NotificationInboxButton(app: api.app),
        IconButton(tooltip: 'Notification settings', onPressed: notificationSettings, icon: const Icon(Icons.notifications_active_outlined)),
        if (doctor) IconButton(tooltip: 'Sign out doctor', icon: const Icon(Icons.logout), onPressed: () async {
          final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Sign out doctor?'), content: const Text('This removes doctor notifications from this phone. Your patient account stays signed in.'), actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep signed in')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out'))]));
          if (yes != true) return;
          await DoctorSession.signOut(api.app);
          if (context.mounted) Navigator.pop(context);
        }),
      ],
        bottom: TabBar(labelColor: AppColors.ink, unselectedLabelColor: AppColors.ink.withValues(alpha: .72), indicatorColor: AppColors.brandInk, dividerColor: Colors.transparent, indicatorSize: TabBarIndicatorSize.tab, labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), tabs: [const Tab(text: 'Conversations'), if (!doctor) const Tab(text: 'Find a doctor')])),
      body: !signedIn ? const Center(child: Text('Please sign in to continue.')) : Column(children: [
        if (doctor) DoctorAvailability(app: api.app, doctorId: api.uid, controls: true),
        Expanded(child: TabBarView(children: [
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: inbox,
          builder: (context, snap) {
            if (snap.hasError) return _ChatQueryStatus(api: api,
              query: api.db.collection('consultations').where(doctor ? 'doctorUid' : 'patientUid', isEqualTo: api.uid)
                .orderBy('updatedAt', descending: true).limit(100),
              title: 'Could not load conversations.', error: snap.error);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            if (snap.data!.docs.isEmpty) return AppEmptyState(icon: Icons.forum_outlined,
              title: doctor ? 'Your consultation inbox' : 'No conversations yet',
              message: doctor ? 'New patient requests will appear here.' : 'Choose Find a doctor to request your first consultation.');
            return ListView.builder(padding: const EdgeInsets.all(16), itemCount: snap.data!.docs.length,
              itemBuilder: (context, i) {
                final doc = snap.data!.docs[i], c = doc.data();
                final unread = (c[doctor ? 'doctorUnread' : 'patientUnread'] as num? ?? 0).toInt();
                return MotionEntrance(key: ValueKey(doc.id), child: Card(elevation: 0, margin: const EdgeInsets.only(bottom: 10), child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  leading: const CircleAvatar(backgroundColor: AppColors.tint, child: Icon(Icons.chat_bubble_outline_rounded, color: AppColors.brandInk)),
                  title: Text(doctor ? 'Patient request' : '${c['doctorName']}', maxLines: 2),
                  subtitle: Text('${_status(c)}\n${_date(c['updatedAt'] as Timestamp?)}'),
                  trailing: unread > 0 ? CircleAvatar(radius: 13, backgroundColor: AppColors.brand, child: Text('$unread', style: const TextStyle(fontSize: 11, color: AppColors.ink))) : const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ConsultationRoom(app: api.app, consultationId: doc.id))),
                )));
              });
          }),
        if (!doctor) _DoctorDirectory(api: api),
      ])),
      ]),
    ));
  }
}
String _profileText(Map<String, dynamic> d, String key) => (d[key] is String ? d[key] as String : '').trim();
bool _completeDoctor(Map<String, dynamic> d) =>
    ['name', 'specialty', 'qualification', 'registrationNumber', 'systemOfMedicine']
      .every((key) => _profileText(d, key).isNotEmpty) &&
    d['feePaise'] is int && (d['feePaise'] as int) >= 100 && (d['feePaise'] as int) <= 1000000;
List<String> _languages(Map<String, dynamic> d) =>
    d['languages'] is List ? (d['languages'] as List).whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).toList() : [];
String _initials(String name) => name.split(RegExp(r'\s+')).where((v) => v.isNotEmpty).take(2).map((v) => v[0].toUpperCase()).join();

class _DoctorPortrait extends StatelessWidget {
  final Map<String, dynamic> data;
  final double radius;
  const _DoctorPortrait({required this.data, this.radius = 28});
  @override
  Widget build(BuildContext context) {
    final url = Uri.tryParse(_profileText(data, 'photoUrl'));
    final initials = _initials(_profileText(data, 'name'));
    final fallback = Center(child: Text(initials.isEmpty ? 'Dr' : initials,
      style: TextStyle(color: AppColors.brandInk, fontSize: radius * .65, fontWeight: FontWeight.w700)));
    return ClipOval(child: SizedBox(width: radius * 2, height: radius * 2,
      child: ColoredBox(color: AppColors.tint, child: url?.scheme == 'https'
        ? Image.network(url.toString(), fit: BoxFit.cover, errorBuilder: (_, error, stack) => fallback)
        : fallback)));
  }
}

class _DoctorDirectory extends StatefulWidget {
  final _ChatApi api;
  const _DoctorDirectory({required this.api});
  @override
  State<_DoctorDirectory> createState() => _DoctorDirectoryState();
}
class _DoctorDirectoryState extends State<_DoctorDirectory> {
  String search = '', category = 'All';
  _ChatApi get api => widget.api;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> profiles = api.db.collection('chatDoctors')
    .where('enabled', isEqualTo: true).where('verified', isEqualTo: true).limit(100).snapshots(includeMetadataChanges: true);
  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: profiles,
    builder: (context, snap) {
      final query = api.db.collection('chatDoctors').where('enabled', isEqualTo: true).where('verified', isEqualTo: true).limit(100);
      if (snap.hasError) return _ChatQueryStatus(api: api, query: query,
        title: 'Could not load the doctor directory.', error: snap.error);
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      if (snap.data!.docs.isEmpty) return _ChatQueryStatus(api: api, query: query,
        title: snap.data!.metadata.isFromCache ? 'Connecting to the doctor directory…' : 'No doctors are available for online consultation yet.',
        fromCache: snap.data!.metadata.isFromCache);
      final docs = snap.data!.docs.where((doc) {
        final d = doc.data();
        final words = '${_profileText(d, 'name')} ${_profileText(d, 'specialty')} ${_profileText(d, 'systemOfMedicine')} ${_languages(d).join(' ')}'.toLowerCase();
        final categoryMatch = category == 'All' || (category == 'Homeopathy'
          ? ['homeo', 'homoeo'].any(words.contains)
          : category == 'Ayurveda' ? words.contains('ayurved')
          : category == 'Dermatology' ? words.contains('dermat') || words.contains('skin')
          : words.contains('general'));
        return words.contains(search.trim().toLowerCase()) && categoryMatch;
      }).toList();
      return AppPageBody(child: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Find the right doctor', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6), const Text('Read their profile, request a consultation, then pay after acceptance.'),
        const SizedBox(height: 16),
        TextField(onChanged: (v) => setState(() => search = v), decoration: const InputDecoration(
          hintText: 'Name, specialty or language', prefixIcon: Icon(Icons.search_rounded))),
        const SizedBox(height: 12),
        Wrap(spacing: 7, runSpacing: 4, children: ['All', 'General', 'Dermatology', 'Homeopathy', 'Ayurveda'].map((label) =>
          ChoiceChip(label: Text(label), selected: category == label, onSelected: (_) => setState(() => category = label))).toList()),
        const SizedBox(height: 16),
        Text('${docs.length} ${docs.length == 1 ? 'doctor' : 'doctors'}', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 12),
        if (docs.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No matches. Try another specialty or search.', textAlign: TextAlign.center)),
        ...docs.map((doc) {
          final d = doc.data(); final complete = _completeDoctor(d);
          void open() => Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorProfileScreen(app: api.app, doctorId: doc.id)));
          return MotionEntrance(key: ValueKey(doc.id), child: Card(elevation: 0, margin: const EdgeInsets.only(bottom: 14), clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
            child: InkWell(onTap: open, child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _DoctorPortrait(data: d), const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_profileText(d, 'name'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  DoctorAvailability(app: api.app, doctorId: doc.id),
                  if (_profileText(d, 'specialty').isNotEmpty) Text(_profileText(d, 'specialty')),
                  if (_profileText(d, 'qualification').isNotEmpty) Text(_profileText(d, 'qualification'), style: Theme.of(context).textTheme.bodySmall),
                ])),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                if (_profileText(d, 'systemOfMedicine').isNotEmpty) Chip(label: Text(_profileText(d, 'systemOfMedicine'))),
                ..._languages(d).map((v) => Chip(label: Text(v))),
              ]),
              const SizedBox(height: 10),
              Text(complete ? '${_money(_profileFee(d))} · one text consultation' : 'Not accepting requests · profile incomplete', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              SizedBox(width: double.infinity, child: MotionPress(child: OutlinedButton(onPressed: open, child: const Text('View doctor profile')))),
            ])))));
        }),
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Text consultations are not for emergencies. No payment is taken when you send a request.', style: TextStyle(fontSize: 12))),
      ]));
    });
}

class DoctorProfileScreen extends StatelessWidget {
  final FirebaseApp app;
  final String doctorId;
  const DoctorProfileScreen({super.key, required this.app, required this.doctorId});
  Future<void> _request(BuildContext context, Map<String, dynamic> d) async {
    final api = _ChatApi(app);
    final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => _RequestPage(api: api, doctorId: doctorId, data: d)));
    if (id != null && context.mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => ConsultationRoom(app: app, consultationId: id)));
  }
  Widget section(BuildContext context, String title, String body) => Padding(
    padding: const EdgeInsets.only(bottom: 14), child: AppSectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10), Text(body),
      ])));
  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instanceFor(app: app).collection('chatDoctors').doc(doctorId).snapshots(),
    builder: (context, snap) {
      if (snap.hasError) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('This profile is no longer available. Return to the directory and choose another doctor.'))));
      if (!snap.hasData) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: CircularProgressIndicator()));
      final d = snap.data!.data();
      if (d == null) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: Text('Doctor profile not found.')));
      final ready = _completeDoctor(d) && d['enabled'] == true && d['verified'] == true;
      final experience = d['experienceYears'];
      return Scaffold(appBar: AppBar(title: const Text('Doctor profile')),
        bottomNavigationBar: AppActionBar(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(ready ? '${_money(_profileFee(d))} per consultation' : 'Consultation unavailable',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3), Text(d['freeChatTest'] == true ? 'Temporary free test · no payment required' : 'No payment until the doctor accepts', style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 12), SizedBox(width: double.infinity,
            child: MotionPress(child: ElevatedButton(onPressed: ready ? () => _request(context, d) : null,
              child: const Text('Request consultation')))),
        ])),
        body: AppPageBody(child: ListView(padding: const EdgeInsets.all(20), children: [
          AppSectionCard(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _DoctorPortrait(data: d, radius: 38), const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_profileText(d, 'name'), style: Theme.of(context).textTheme.headlineSmall),
              Text(_profileText(d, 'specialty')), Text(_profileText(d, 'systemOfMedicine')),
              DoctorAvailability(app: app, doctorId: doctorId),
            ])),
          ])),
          const SizedBox(height: 22),
          section(context, 'Qualifications & registration', '${_profileText(d, 'qualification').isEmpty ? 'Qualifications not provided' : _profileText(d, 'qualification')}\nRegistration: ${_profileText(d, 'registrationNumber').isEmpty ? 'Not provided' : _profileText(d, 'registrationNumber')}'),
          if (experience is num && experience >= 0) section(context, 'Experience', '$experience years (profile information)'),
          section(context, 'Languages', _languages(d).isEmpty ? 'Not provided' : _languages(d).join(', ')),
          section(context, 'About the doctor', _profileText(d, 'bio').isEmpty ? 'This doctor has not added an introduction yet.' : _profileText(d, 'bio')),
          if (_profileText(d, 'clinicName').isNotEmpty) section(context, 'Practice', _profileText(d, 'clinicName')),
          section(context, 'How your consultation works', d['freeChatTest'] == true ? 'Temporary ₹0 test: send a request, then chat opens when the doctor accepts. No payment is collected. The test lasts up to 24 hours and either participant can end it.' : '1. Describe your concern and send a request.\n2. The doctor accepts or declines within 24 hours.\n3. If accepted, start payment within 15 minutes.\n4. Once payment is verified, chat for up to 24 hours.'),
          section(context, 'Response & refund terms', d['freeChatTest'] == true ? 'This is a free test conversation. No payment or refund applies. Use test concerns to try the interface.' : 'The first doctor reply is due within 2 hours of payment activation. If there is no reply by then, you can request a refund review. Refunds require support processing and are not automatic. After a first reply, the patient can confirm early completion. The doctor cannot end a paid consultation before its service window ends.'),
          section(context, 'Privacy & limits', 'Your concern and conversation are available to you and the assigned doctor, with access for authorized service administrators. This is a text and photo messaging service, not an emergency service. It does not guarantee a diagnosis, prescription or treatment outcome.'),
          if (!ready) section(context, 'Consultation unavailable', 'Required profile details are missing or online requests are disabled. No payment can be started here.'),
        ])));
    });
}

class _RequestPage extends StatelessWidget {
  final _ChatApi api;
  final String doctorId;
  final Map<String, dynamic> data;
  const _RequestPage({required this.api, required this.doctorId, required this.data});
  @override
  Widget build(BuildContext context) => _ConsultationRequest(api: api, doctorId: doctorId, data: data);
}

class _ConsultationRequest extends StatefulWidget {
  final _ChatApi api;
  final String doctorId;
  final Map<String, dynamic> data;
  const _ConsultationRequest({required this.api, required this.doctorId, required this.data});
  @override
  State<_ConsultationRequest> createState() => _ConsultationRequestState();
}
class _ConsultationRequestState extends State<_ConsultationRequest> {
  final concern = TextEditingController();
  bool consent = false, busy = false;
  String? issue;
  final formKey = GlobalKey<FormState>();
  late final String requestId = widget.api.db.collection('consultations').doc().id;
  @override
  void dispose() { concern.dispose(); super.dispose(); }
  Future<void> submit() async {
    if (busy) return;
    if (!(formKey.currentState?.validate() ?? false) || !consent) {
      setState(() => issue = !consent ? 'Please accept the consultation terms to continue.' : 'Please describe your concern in at least 10 characters.');
      return;
    }
    setState(() { busy = true; issue = null; });
    try {
      final r = await widget.api.call('requestConsultation', {'doctorUid': widget.doctorId, 'requestId': requestId, 'concern': concern.text.trim(), 'consent': true}).timeout(const Duration(seconds: 25));
      if (r is! Map || r['consultationId'] is! String) throw StateError('Invalid response');
      if (mounted) Navigator.pop(context, r['consultationId'] as String);
    } catch (e) {
      if (kDebugMode) debugPrint('[DocQue request] $e');
      if (mounted) setState(() => issue = e is TimeoutException
          ? 'The server is taking longer than expected. Check Conversations, or retry here; this request uses the same reference.'
          : e is FirebaseFunctionsException
            ? (e.code == 'not-found' || e.code == 'unimplemented'
              ? 'Online requests are not enabled on the server yet. Please contact support.'
              : e.message ?? 'Request failed (${e.code}). Please try again.')
            : 'Could not send your request. Please check your connection and try again.');
    }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Request consultation')),
    bottomNavigationBar: AppActionBar(child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: LinearProgressIndicator()),
      SizedBox(width: double.infinity, child: MotionPress(child: ElevatedButton(
        onPressed: busy ? null : submit,
        child: Text(busy ? 'Sending request…' : 'Send request · no payment yet')))),
    ])),
    body: AppPageBody(child: Form(key: formKey, child: ListView(
      padding: const EdgeInsets.all(20), keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        AppSectionCard(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _DoctorPortrait(data: widget.data, radius: 24), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_profileText(widget.data, 'name'), style: Theme.of(context).textTheme.titleMedium),
            Text(_profileText(widget.data, 'specialty')),
            const SizedBox(height: 6), Text('${_money(_profileFee(widget.data))} · 24-hour text consultation',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          ])),
        ])),
        const SizedBox(height: 20),
        Text('How can the doctor help?', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6), const Text('Describe your concern briefly. Your request goes only to this doctor.'),
        const SizedBox(height: 14),
        TextFormField(controller: concern, enabled: !busy, minLines: 4, maxLines: 7, maxLength: 1500,
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          validator: (v) => (v ?? '').trim().length < 10 ? 'Enter at least 10 characters.' : null,
          decoration: const InputDecoration(labelText: 'Your concern', hintText: 'What would you like to discuss?')),
        const SizedBox(height: 10),
        AppNotice(text: widget.data['freeChatTest'] == true ? 'Temporary ₹0 test. Chat opens after the doctor accepts; no payment is collected.' : 'Request first. Pay after acceptance. The first doctor reply is due within 2 hours of verified payment.'),
        const SizedBox(height: 14),
        AppSectionCard(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: ExpansionTile(
          tilePadding: EdgeInsets.zero, title: const Text('Consultation terms'),
          subtitle: Text(widget.data['freeChatTest'] == true ? 'Free test access and duration' : 'Response time, payment and refund review'),
          children: [Padding(padding: const EdgeInsets.only(bottom: 16), child: Text(
            widget.data['freeChatTest'] == true ? 'Temporary free test: requests expire after 24 hours. Doctor acceptance opens a 24-hour chat. Either participant can end the test. No payment or refund applies. Not for emergencies.' : 'Requests expire after 24 hours. If accepted, start payment within 15 minutes. '
            'Verified payment opens a 24-hour text chat. If the doctor misses the 2-hour first-reply deadline, '
            'you can request refund review. Refunds require support processing and are not automatic. '
            'After a first reply, the patient can confirm early completion. The doctor cannot end a paid consultation before its service window ends. '
            'This is not an emergency service. Seek local urgent care when needed.'))],
        )),
        const SizedBox(height: 12),
        CheckboxListTile(contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
          value: consent, onChanged: busy ? null : (v) => setState(() => consent = v ?? false),
          title: const Text('I agree to the consultation terms and to share my concern with this doctor.', style: TextStyle(fontSize: 13))),
        if (issue != null) Padding(padding: const EdgeInsets.only(top: 10), child: AppNotice(text: issue!, error: true)),
        const SizedBox(height: 16),
      ]))),
  );
}

class ConsultationRoom extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  const ConsultationRoom({super.key, required this.app, required this.consultationId});
  @override
  State<ConsultationRoom> createState() => _ConsultationRoomState();
}
class _ConsultationRoomState extends State<ConsultationRoom> with WidgetsBindingObserver, RouteAware {
  late final _ChatApi api = _ChatApi(widget.app);
  late final Razorpay checkout;
  final input = TextEditingController();
  bool busy = false, sending = false;
  String? pendingId, pendingText;
  int messageLimit = 50;
  Timer? timer;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? reads;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> room = api.db.collection('consultations').doc(widget.consultationId).snapshots(includeMetadataChanges: true);
  late Stream<QuerySnapshot<Map<String, dynamic>>> messages = messageStream();
  bool markingRead = false, checkedPayment = false, roomLoaded = false;
  Object? roomError;
  Map<String, dynamic>? latest;
  ModalRoute<dynamic>? observedRoute;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != observedRoute) {
      appRouteObserver.unsubscribe(this);
      observedRoute = route;
      if (route != null) appRouteObserver.subscribe(this, route);
    }
  }
  @override
  void didPopNext() { markVisibleRead(); }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { if (state == AppLifecycleState.resumed) { markVisibleRead(); if (mounted) setState(() {}); } }
  void markVisibleRead() {
    final c = latest;
    if (c == null || !mounted || ModalRoute.of(context)?.isCurrent != true || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final uid = FirebaseAuth.instanceFor(app: api.app).currentUser?.uid;
    if (uid == null || (uid != c['doctorUid'] && uid != c['patientUid'])) return;
    final unread = c[c['doctorUid'] == uid ? 'doctorUnread' : 'patientUnread'];
    if (unread is num && unread > 0 && !markingRead) {
      markingRead = true;
      api.call('updateConsultation', {...refs, 'action': 'read'}).catchError((_) => null).whenComplete(() => markingRead = false);
    }
  }
  Stream<QuerySnapshot<Map<String, dynamic>>> messageStream() => api.db.collection('consultations').doc(widget.consultationId).collection('messages').orderBy('createdAt', descending: true).limit(messageLimit).snapshots();
  Map<String, dynamic> get refs => {'consultationId': widget.consultationId};
  @override
  void initState() {
    super.initState(); WidgetsBinding.instance.addObserver(this); checkout = Razorpay();
    checkout.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) => checkPayment({'orderId': r.orderId, 'paymentId': r.paymentId, 'signature': r.signature}));
    checkout.on(Razorpay.EVENT_PAYMENT_ERROR, (_) { if (mounted) { setState(() => busy = false); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Checkout closed. Check payment status before trying again if money was deducted.'))); }});
    checkout.on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {});
    timer = Timer.periodic(const Duration(seconds: 30), (_) { if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) setState(() {}); });
    reads = room.listen((snap) {
      if (!mounted) return;
      setState(() { latest = snap.data(); roomLoaded = true; roomError = null; });
      markVisibleRead();
      final c = latest;
      final uid = FirebaseAuth.instanceFor(app: api.app).currentUser?.uid;
      // Reconcile only for the patient and only for an accepted request with an order.
      if (!checkedPayment && !snap.metadata.isFromCache && uid != null && c?['patientUid'] == uid && c?['status'] == 'accepted' && c?['orderId'] != null) {
        checkedPayment = true;
        api.call('checkConsultationPayment', refs).catchError((_) => null);
      }
    }, onError: (Object e) { if (mounted) setState(() => roomError = e); });
  }
  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); appRouteObserver.unsubscribe(this); timer?.cancel(); reads?.cancel(); checkout.clear(); input.dispose(); super.dispose(); }
  Future<void> action(String value) async {
    if (value == 'close' || value == 'cancel') {
      final confirmed = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
        title: Text(value == 'close' ? 'End this consultation?' : 'Cancel this request?'),
        content: Text(value == 'close' ? 'The conversation stays available to read, but no further messages can be sent.' : 'You can request another consultation later.'),
        actions: [MotionPress(child: TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it'))),
          MotionPress(child: TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')))],
      ));
      if (confirmed != true || !mounted) return;
    }
    setState(() => busy = true);
    try { await api.call(value == 'accept' || value == 'decline' ? 'respondConsultation' : 'updateConsultation', {...refs, 'action': value}); }
    catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> checkPayment([Map<String, dynamic> extra = const {}]) async {
    if (!mounted) return;
    setState(() => busy = true);
    try {
      final r = await api.call('checkConsultationPayment', {...refs, ...extra});
      if (mounted && r['status'] == 'pending') ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment confirmation pending. Check again shortly; do not pay again if money was deducted.')));
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> pay() async {
    setState(() => busy = true);
    try {
      // Reconcile before presenting checkout so captured orders are never reopened.
      final recovered = await api.call('checkConsultationPayment', refs);
      if (recovered['status'] == 'active' || recovered['status'] == 'completed') return;
      final order = await api.call('createConsultationOrder', refs);
      if (!mounted || order['orderId'] == null) return;
      checkout.open({'key': order['keyId'], 'order_id': order['orderId'], 'amount': order['amount'], 'currency': 'INR', 'name': 'DocQue', 'description': 'Text consultation', 'theme': {'color': '#78CDE2'}});
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> send() async {
    if (sending || input.text.trim().isEmpty) return;
    setState(() => sending = true);
    final body = input.text.trim();
    if (pendingText != body) { pendingText = body; pendingId = api.db.collection('consultations').doc().id; }
    try {
      await api.call('sendConsultationMessage', {...refs, 'messageId': pendingId, 'text': body});
      if (mounted) { input.clear(); pendingId = null; pendingText = null; }
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => sending = false); }
  }
  Future<void> _details(Map<String, dynamic> c) async {
    await showModalBottomSheet<void>(context: context, isScrollControlled: true,
      showDragHandle: true, builder: (sheetContext) => FractionallySizedBox(heightFactor: .74,
        child: SafeArea(top: false, child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Consultation details', style: Theme.of(sheetContext).textTheme.titleLarge),
            const SizedBox(height: 16),
            AppInfoRow(icon: Icons.medical_services_outlined, title: 'Doctor & service', value: '${c['doctorName']} · ${c['systemOfMedicine']}'),
            AppInfoRow(icon: Icons.receipt_long_outlined, title: 'Consultation fee', value: '${_money(c['feePaise'] as num)} · 24-hour text consultation'),
            AppInfoRow(icon: Icons.info_outline, title: 'Status', value: _status(c)),
            if (c['status'] == 'accepted' && c['payBy'] != null) AppInfoRow(icon: Icons.schedule, title: 'Start payment by', value: _date(c['payBy'] as Timestamp?)),
            if (c['firstReplyBy'] != null) AppInfoRow(icon: Icons.reply_rounded, title: 'First reply due', value: _date(c['firstReplyBy'] as Timestamp?)),
            if (c['expiresAt'] != null) AppInfoRow(icon: Icons.timer_outlined, title: 'Chat window ends', value: _date(c['expiresAt'] as Timestamp?)),
            if (c['patientUid'] == api.uid && !_freeTest(c)) ListTile(
              contentPadding: EdgeInsets.zero, leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Payment details & help'), trailing: const Icon(Icons.chevron_right),
              onTap: () { Navigator.pop(sheetContext); Navigator.push(context, MaterialPageRoute(builder: (_) =>
                PaymentRecordScreen(kind: 'consultation', sourceId: widget.consultationId, app: api.app))); }),
            const Divider(height: 28),
            Text('Original concern', style: Theme.of(sheetContext).textTheme.titleMedium),
            const SizedBox(height: 8), SelectableText('${c['concern']}'),
            const SizedBox(height: 20),
            const AppNotice(text: 'Not for emergencies. Only participants and authorized service administrators can access this conversation.'),
          ])))));
  }

  Widget _waitingCard(Map<String, dynamic> c, bool doctor) {
    final requested = c['status'] == 'requested';
    final title = requested
      ? (doctor ? 'A patient would like to consult you' : 'Your request has been sent')
      : (doctor ? 'Waiting for the patient to pay' : 'Your doctor has accepted');
    final description = requested
      ? (doctor ? 'Review the concern before accepting this consultation.' : 'The doctor will review your request. There is no charge at this stage.')
      : (doctor ? 'The conversation opens after payment is verified.' : 'Complete the consultation payment to open your private chat.');
    return AppPageBody(child: SingleChildScrollView(padding: const EdgeInsets.all(20),
      child: AppSectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(radius: 26, backgroundColor: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .3),
          child: Icon(requested ? Icons.mark_chat_unread_outlined : Icons.check_circle_outline_rounded,
            color: Theme.of(context).colorScheme.primary, size: 26)),
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8), Text(description),
        if (!requested && c['payBy'] != null) ...[
          const SizedBox(height: 16), AppNotice(text: 'Start payment by ${_date(c['payBy'] as Timestamp?)}.'),
        ],
        const Divider(height: 32),
        Text(doctor ? 'Patient concern' : 'Your concern', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6), Text('${c['concern']}', maxLines: 3, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8), TextButton(onPressed: () => _details(c), child: const Text('View full details')),
      ]))));
  }

  Widget? _footer(Map<String, dynamic> c, bool doctor, bool overdue) {
    final state = c['status'];
    final accepted = state == 'accepted' && !doctor;
    final requested = state == 'requested';
    final refund = state == 'active' && overdue && !doctor && !_freeTest(c);
    if (!accepted && !requested && !refund) return null;
    return AppActionBar(child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: LinearProgressIndicator()),
      if (accepted) ...[
        Row(children: [Expanded(child: Text('One text consultation', style: Theme.of(context).textTheme.bodySmall)),
          Text(_money(c['feePaise'] as num), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))]),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: MotionPress(child: ElevatedButton(
          onPressed: busy ? null : pay, child: const Text('Pay & open chat')))),
        const SizedBox(height: 4),
        MotionPress(child: TextButton(onPressed: busy ? null : () => checkPayment(), child: const Text('Already paid? Check status'))),
        if (c['orderId'] == null && c['orderPreparing'] != true)
          TextButton(onPressed: busy ? null : () => action('cancel'), child: const Text('Cancel request')),
      ],
      if (requested && doctor) ...[
        SizedBox(width: double.infinity, child: MotionPress(child: ElevatedButton(onPressed: busy ? null : () => action('accept'), child: const Text('Accept consultation')))),
        TextButton(onPressed: busy ? null : () => action('decline'), child: const Text('Decline request')),
      ],
      if (requested && !doctor) SizedBox(width: double.infinity, child: OutlinedButton(onPressed: busy ? null : () => action('cancel'), child: const Text('Cancel request'))),
      if (refund) SizedBox(width: double.infinity, child: ElevatedButton(onPressed: busy ? null : () => action('refund'), child: const Text('Request refund review'))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
      final c = latest;
      final uid = FirebaseAuth.instanceFor(app: api.app).currentUser?.uid;
      if (uid == null || roomError != null || (roomLoaded && (c == null || (c['doctorUid'] != uid && c['patientUid'] != uid)))) {
        return Scaffold(appBar: AppBar(title: const Text('Consultation')),
          body: const AppEmptyState(icon: Icons.cloud_off_outlined, title: 'Conversation unavailable', message: 'Check that you are signed in to the right account, then reopen the conversation.'));
      }
      if (c == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
      final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
      final doctor = c['doctorUid'] == api.uid;
      final state = c['status'];
      final deadline = c['firstReplyBy'] as Timestamp?;
      final expiry = c['expiresAt'] as Timestamp?;
      final overdue = !_freeTest(c) && c['firstDoctorReplyAt'] == null && deadline != null && deadline.toDate().isBefore(DateTime.now());
      final open = state == 'active' && !overdue && expiry != null && expiry.toDate().isAfter(DateTime.now());
      final waiting = state == 'requested' || state == 'accepted';
      return Scaffold(
        appBar: AppBar(title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(doctor ? 'Patient consultation' : '${c['doctorName']}'), if (!doctor) DoctorAvailability(app: api.app, doctorId: c['doctorUid'] as String)]), actions: [
          if (!doctor) IconButton(tooltip: 'Doctor profile', icon: const Icon(Icons.person_outline_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorProfileScreen(app: api.app, doctorId: c['doctorUid'] as String)))),
          if (state == 'active' && (c['firstDoctorReplyAt'] != null || _freeTest(c)) &&
              (!doctor || _freeTest(c) || (expiry != null && !expiry.toDate().isAfter(DateTime.now()))))
            IconButton(tooltip: 'End consultation', icon: const Icon(Icons.task_alt_rounded), onPressed: busy ? null : () => action('close')),
        ]),
        bottomNavigationBar: _footer(c, doctor, overdue),
        body: SafeArea(bottom: false, child: Column(children: [
          if (!typing) Material(color: Theme.of(context).colorScheme.surface,
            child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
              title: MotionSwap(child: Text(_status(c), key: ValueKey(_status(c)), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
              subtitle: state == 'active' && expiry != null ? Text('Chat ends ${_date(expiry)}', style: const TextStyle(fontSize: 11)) : null,
              trailing: const Icon(Icons.chevron_right, size: 20), onTap: () => _details(c))),
          if (_freeTest(c) && !typing) const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: AppNotice(text: '₹0 test conversation · no payment collected')),
          if (busy && !waiting && !overdue) const LinearProgressIndicator(),
          if (waiting) Expanded(child: _waitingCard(c, doctor))
          else
          Expanded(child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: messages,
            builder: (context, messages) {
              if (messages.hasError) return const Center(child: Text('Messages could not load. Please reconnect.'));
              final docs = messages.data?.docs ?? [];
              if (docs.isEmpty) return AppEmptyState(icon: Icons.chat_bubble_outline_rounded,
                title: open ? 'Start your conversation' : overdue ? 'Doctor reply overdue' : 'Consultation closed',
                message: open ? 'Your consultation is open. Send a message below.' : overdue ? 'The first-reply deadline has passed. You can request a refund review below.' : 'There are no messages in this conversation. View the consultation details for its status.');
              return ListView.builder(reverse: true, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<String>) return null;
                  final index = docs.indexWhere((doc) => doc.id == key.value);
                  return index < 0 ? null : index;
                }, padding: const EdgeInsets.all(16), itemCount: docs.length + 1,
                itemBuilder: (context, i) {
                  if (i == docs.length) return docs.length < messageLimit ? const SizedBox.shrink() : MotionPress(child: TextButton(onPressed: () => setState(() { messageLimit += 50; this.messages = messageStream(); }), child: const Text('Load earlier messages')));
                  final m = docs[i].data(); final mine = m['senderUid'] == api.uid;
                  final day = _messageDay(m['createdAt'] as Timestamp?);
                  final previousDay = i + 1 < docs.length ? _messageDay(docs[i + 1].data()['createdAt'] as Timestamp?) : null;
                  return Column(key: ValueKey(docs[i].id), children: [
                    if (day != previousDay) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(day, style: Theme.of(context).textTheme.labelSmall)),
                    Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
                    margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: mine ? AppColors.brand : Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (m['voice'] is Map && m['voice']['path'] is String)
                        VoiceNotePlayer.private(key: ValueKey(m['voice']['path']), app: api.app, path: m['voice']['path'] as String),
                      if (m['image'] is Map && m['image']['path'] is String) ...[
                        PrivateChatImage(key: ValueKey(m['image']['path']), app: api.app, path: m['image']['path'] as String),
                        const SizedBox(height: 8),
                      ],
                      if ((m['text'] as String? ?? '').isNotEmpty) SelectableText('${m['text']}', style: TextStyle(color: mine ? AppColors.ink : Theme.of(context).colorScheme.onSurface)),
                      const SizedBox(height: 4), Text(_messageTime(m['createdAt'] as Timestamp?), style: TextStyle(fontSize: 10, color: mine ? AppColors.ink : Theme.of(context).colorScheme.onSurfaceVariant)),
                    ]))),
                  ]);
                });
            })),

          if (open) DecoratedBox(
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
            child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                ChatAttachmentButton(app: api.app, consultationId: widget.consultationId, enabled: !sending),
                VoiceNoteButton(app: api.app, consultationId: widget.consultationId, enabled: !sending),
                Expanded(child: TextField(controller: input, enabled: !sending, minLines: 1, maxLines: 4, maxLength: 3000,
                  decoration: const InputDecoration(hintText: 'Message…', counterText: ''))),
                const SizedBox(width: 8), ValueListenableBuilder<TextEditingValue>(valueListenable: input, builder: (context, value, _) =>
                  IconButton.filled(onPressed: sending || value.text.trim().isEmpty ? null : send, tooltip: 'Send message',
                    icon: sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded))),
              ])))),
        ])),
      );
  }
}

/// Separate Firebase app keeps the patient's session intact during doctor login.
class DoctorChatLogin extends StatefulWidget {
  final String? consultationId, expectedUid;
  const DoctorChatLogin({super.key, this.consultationId, this.expectedUid});
  @override
  State<DoctorChatLogin> createState() => _DoctorChatLoginState();
}
class _DoctorChatLoginState extends State<DoctorChatLogin> {
  final email = TextEditingController(), password = TextEditingController();
  bool busy = true, keep = false;
  @override
  void initState() { super.initState(); restore(); }
  Future<void> restore() async {
    try {
      final app = await DoctorSession.ensure();
      if (FirebaseAuth.instanceFor(app: app).currentUser != null && mounted && (widget.expectedUid == null || FirebaseAuth.instanceFor(app: app).currentUser?.uid == widget.expectedUid)) {
        await openInbox(app);
      }
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> openInbox(FirebaseApp app) async {
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) return;
    if (widget.expectedUid != null && widget.expectedUid != user.uid) throw StateError('Sign in to the doctor account that received this notification.');
    final profile = await FirebaseFirestore.instanceFor(app: app).collection('chatDoctors').doc(user.uid).get().timeout(const Duration(seconds: 15));
    if (profile.data()?['verified'] != true || profile.data()?['enabled'] != true) {
      await DoctorSession.signOut(app); throw StateError('Doctor access unavailable.');
    }
    ConsultationNotifications.watch(app);
    unawaited(ConsultationNotifications.sync(app));
    if (!mounted) return;
    try { await Navigator.push(context, MaterialPageRoute(builder: (_) => widget.consultationId == null ? ConsultationHub(app: app, doctor: true) : ConsultationRoom(app: app, consultationId: widget.consultationId!))); }
    finally { if (!DoctorSession.keepSignedIn) await DoctorSession.signOut(app); }
    if (mounted && DoctorSession.keepSignedIn) Navigator.pop(context);
  }
  @override
  void dispose() { email.dispose(); password.dispose(); super.dispose(); }
  Future<void> login() async {
    if (busy) return;
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter your doctor email and password.'))); return;
    }
    setState(() => busy = true);
    try {
      final app = await DoctorSession.ensure();
      final old = FirebaseAuth.instanceFor(app: app).currentUser;
      if (old != null && old.email?.toLowerCase() != email.text.trim().toLowerCase()) await DoctorSession.signOut(app);
      await FirebaseAuth.instanceFor(app: app).signInWithEmailAndPassword(email: email.text.trim(), password: password.text);
      await DoctorSession.preference(keep);
      password.clear();
      await openInbox(app);
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Doctor sign-in')), body: ListView(padding: const EdgeInsets.all(20), children: [
    const Text('For approved consulting doctors', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
    const SizedBox(height: 18), TextField(controller: email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.username], enabled: !busy, decoration: const InputDecoration(labelText: 'Email')),
    const SizedBox(height: 14), TextField(controller: password, obscureText: true, autofillHints: const [AutofillHints.password], enabled: !busy, decoration: const InputDecoration(labelText: 'Password')),
    CheckboxListTile(contentPadding: EdgeInsets.zero, value: keep, onChanged: busy ? null : (v) => setState(() => keep = v ?? false),
      title: const Text('Keep me signed in'), subtitle: const Text('Receive doctor notifications while using the patient app. Use only on a trusted phone.')),
    const SizedBox(height: 20), MotionPress(child: ElevatedButton(onPressed: busy ? null : login, child: Text(busy ? 'Opening doctor account…' : 'Open consultation inbox'))),
  ]));
}
