import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'checkout_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chat_widgets.dart';
import 'chat_reports.dart';
import 'home_screen.dart' show chatBookingDirectory;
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
  String? get uid => FirebaseAuth.instanceFor(app: app).currentUser?.uid;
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
  final bool embedded;
  final int initialTabIndex;
  const ConsultationHub({super.key, this.app, this.doctor = false,
    this.embedded = false, this.initialTabIndex = 0});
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
  late final auth=FirebaseAuth.instanceFor(app:api.app).authStateChanges();
  Future<void> notificationSettings() async {
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: const Text('Chat notifications'),
      content: ValueListenableBuilder<String>(valueListenable: ConsultationNotifications.status(api.app), builder: (_, value, __) => Text(value)),
      actions: [TextButton(onPressed: () => ConsultationNotifications.sync(api.app, requestPermission: true), child: const Text('Enable / retry')),
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))]));
  }
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(stream:auth,builder:(context,user){
      final uid=user.data?.uid;
      if(uid==null||user.hasError)return Scaffold(appBar:widget.embedded?null:AppBar(),body:Center(child:user.connectionState==ConnectionState.waiting?const CircularProgressIndicator():const Text('Please sign in to continue.')));
      return Scaffold(key:ValueKey(uid),appBar: AppBar(automaticallyImplyLeading: !widget.embedded,
        centerTitle:false,backgroundColor:Theme.of(context).colorScheme.surface,foregroundColor:Theme.of(context).colorScheme.onSurface,
        title: Text(doctor ? 'Consultations' : 'Chats',style:TextStyle(fontSize:doctor?18:25,fontWeight:FontWeight.bold,color:Theme.of(context).colorScheme.onSurface)), actions: [
        if (doctor) IconButton(tooltip: 'Wallet & earnings', icon: const Icon(Icons.account_balance_wallet_outlined), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorWalletScreen(app: api.app)))),
        NotificationInboxButton(app: api.app),
        IconButton(tooltip: 'Notification settings', onPressed: notificationSettings, icon: const Icon(Icons.settings_outlined)),
        if (doctor) IconButton(tooltip: 'Sign out doctor', icon: const Icon(Icons.logout), onPressed: () async {
          final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Sign out doctor?'), content: const Text('This removes doctor notifications from this phone. Your patient account stays signed in.'), actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep signed in')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out'))]));
          if (yes != true) return;
          await DoctorSession.signOut(api.app);
          if (context.mounted) Navigator.pop(context);
        }),
      ]),body:_ChatInbox(api:api,uid:uid,doctor:doctor,showDirectory:!doctor&&widget.initialTabIndex==1));
    });
  }
}

class _ChatInbox extends StatefulWidget {
  final _ChatApi api;
  final String uid;
  final bool doctor;
  final bool showDirectory;
  const _ChatInbox({required this.api,required this.uid,required this.doctor,required this.showDirectory});
  @override
  State<_ChatInbox> createState()=>_ChatInboxState();
}
class _ChatInboxState extends State<_ChatInbox>{
  late final query=widget.api.db.collection('consultations').where(widget.doctor?'doctorUid':'patientUid',isEqualTo:widget.uid).orderBy('updatedAt',descending:true).limit(100);
  late var inbox=query.snapshots();
  final search=TextEditingController();
  InboxFilter filter=InboxFilter.all;
  late bool directory=widget.showDirectory;
  final directorySearch=TextEditingController();
  @override
  void dispose(){directorySearch.dispose();search.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final colors=Theme.of(context).colorScheme;
    final field=directory?directorySearch:search;
    final header=Column(mainAxisSize:MainAxisSize.min,children:[
      if(widget.doctor) DoctorAvailability(app:widget.api.app,doctorId:widget.uid,controls:true)
      else Padding(padding:const EdgeInsets.fromLTRB(16,10,16,4),child:TextField(
        key:ValueKey(directory),controller:field,onChanged:(_)=>setState((){}),textInputAction:TextInputAction.search,
        decoration:InputDecoration(hintText:'Search doctors or specialities',hintMaxLines:1,prefixIcon:const Icon(Icons.search),
        suffixIcon:field.text.isEmpty?null:IconButton(tooltip:'Clear search',icon:const Icon(Icons.close),onPressed:()=>setState(field.clear)),
        filled:true,fillColor:colors.surfaceContainerLow,enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(18),borderSide:BorderSide.none)))),
      DefaultTabController(length:widget.doctor?3:4,initialIndex:directory?0:filter.index+(widget.doctor?0:1),
        animationDuration:motionReduced(context)?Duration.zero:const Duration(milliseconds:200),
        child:TabBar(isScrollable:true,tabAlignment:TabAlignment.start,labelPadding:const EdgeInsets.symmetric(horizontal:12),
        labelColor:colors.primary,unselectedLabelColor:colors.onSurfaceVariant,indicatorColor:colors.primary,
        onTap:(i){FocusScope.of(context).unfocus();setState((){
          directory=!widget.doctor&&i==0;
          if(!directory)filter=InboxFilter.values[i-(widget.doctor?0:1)];
        });},tabs:[if(!widget.doctor)const Tab(text:'Find doctors'),const Tab(text:'All chats'),const Tab(text:'Unread'),const Tab(text:'Closed')]))
    ]);
    if(directory)return _DoctorDirectory(api:widget.api,uid:widget.uid,search:field.text,header:header);
    return Material(color:colors.surface,child:StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
      stream:inbox,builder:(context,snap){
        final docs=snap.data?.docs.where((d)=>matchesChat(d.data(),filter,search.text,doctor:widget.doctor)).toList();
        return ListView(key:PageStorageKey(widget.uid),keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.onDrag,padding:const EdgeInsets.only(bottom:24),children:[
          header,
          if(snap.hasError)...[
            TextButton.icon(onPressed:()=>setState(()=>inbox=query.snapshots()),icon:const Icon(Icons.refresh),label:const Text('Retry')),
            SizedBox(height:350,child:_ChatQueryStatus(api:widget.api,query:query,title:'Could not load conversations.',error:snap.error))]
          else if(docs==null)const LinearProgressIndicator()
          else if(docs.isEmpty)Padding(padding:const EdgeInsets.all(32),child:Text(search.text.isNotEmpty?'No matching conversations':filter==InboxFilter.unread?'You’re all caught up':filter==InboxFilter.closed?'No closed chats':widget.doctor?'New requests will appear here.':'Tap Find doctors to start a chat.',textAlign:TextAlign.center))
          else for(final doc in docs)...[
            _InboxTile(key:ValueKey(doc.id),api:widget.api,doc:doc,doctor:widget.doctor),
            Divider(key:ValueKey('line-${doc.id}'),height:1,indent:80,color:colors.outlineVariant)],
        ]);
      }));
  }
}
class _InboxTile extends StatefulWidget {
  final _ChatApi api;
  final QueryDocumentSnapshot<Map<String,dynamic>> doc;
  final bool doctor;
  const _InboxTile({super.key,required this.api,required this.doc,required this.doctor});
  @override
  State<_InboxTile> createState()=>_InboxTileState();
}
class _InboxTileState extends State<_InboxTile> {
  // Keep previews inside the participant-only message collection.
  late final last = widget.doc.reference.collection('messages')
    .orderBy('createdAt',descending:true).limit(1).snapshots();
  late final profile = widget.api.db.collection('chatDoctors')
    .doc(widget.doc.data()['doctorUid'] as String).get();
  @override
  Widget build(BuildContext context) {
    final c=widget.doc.data();
    final doctor=widget.doctor;
    final specialty=(c['doctorSpecialty']??'').toString();
    Widget row(String subtitle) => StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
      stream:last,builder:(context,snapshot){
        final docs=snapshot.data?.docs;
        final m=docs==null||docs.isEmpty?null:docs.first.data();
        final text=snapshot.hasError?'Preview unavailable':m==null?_status(c):m['voice']!=null?'Voice note':m['image']!=null?'Photo':
          m['report']!=null?'PDF report':(m['text']??'').toString().replaceAll(RegExp(r'\s+'),' ');
        final stamp=(m?['createdAt']??c['updatedAt']) as Timestamp?;
        return ChatRow(
          title:doctor?'Patient consultation':(c['doctorName']??'Doctor').toString(),
          specialty:subtitle,
          preview:m!=null&&m['senderUid']==FirebaseAuth.instanceFor(app:widget.api.app).currentUser?.uid?'You: $text':text,
          time:stamp==null?'':_messageDay(stamp)=='Today'?_messageTime(stamp):_messageDay(stamp),
          unread:(c[doctor?'doctorUnread':'patientUnread'] as num? ?? 0).toInt(),
          onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>ConsultationRoom(
            app:widget.api.app,consultationId:widget.doc.id))),
        );
      });
    if(doctor)return row(_status(c));
    if(specialty.isNotEmpty)return row(specialty);
    return FutureBuilder<DocumentSnapshot<Map<String,dynamic>>>(future:profile,
      builder:(context,snapshot)=>row((snapshot.data?.data()?['specialty']??c['systemOfMedicine']??'').toString()));
  }
}

String _profileText(Map<String, dynamic> d, String key) => (d[key] is String ? d[key] as String : '').trim();
bool _completeDoctor(Map<String, dynamic> d) =>
    ['name', 'specialty', 'qualification', 'registrationNumber', 'systemOfMedicine']
      .every((key) => _profileText(d, key).isNotEmpty) &&
    d['feePaise'] is int && (d['feePaise'] as int) >= 100 && (d['feePaise'] as int) <= 1000000;
List<String> _languages(Map<String, dynamic> d) =>
    d['languages'] is List ? (d['languages'] as List).whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).toList() : [];
String _initials(String name) => chatInitials(name);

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
  final String uid,search;
  final Widget header;
  const _DoctorDirectory({required this.api,required this.header,required this.uid,required this.search});
  @override
  State<_DoctorDirectory> createState() => _DoctorDirectoryState();
}
class _DoctorDirectoryState extends State<_DoctorDirectory> {
  String category='All';
  late final query=widget.api.db.collection('chatDoctors').where('enabled',isEqualTo:true).where('verified',isEqualTo:true).limit(100);
  late var profiles=query.snapshots(includeMetadataChanges:true);
  Set<String> saved={};
  String get storageKey=>'savedDoctors.${widget.api.app.name}.${widget.uid}';
  bool writing=false;
  Timer? refresh;
  @override
  void initState(){
    super.initState();load();
    refresh=Timer.periodic(const Duration(seconds:15),(_){
      if(mounted&&TickerMode.valuesOf(context).enabled)setState((){});
    });
  }
  @override
  void dispose(){refresh?.cancel();super.dispose();}
  Future<void> load()async{
    try{
      final prefs=await SharedPreferences.getInstance();
      if(mounted)setState(()=>saved=(prefs.getStringList(storageKey)??[]).toSet());
    }catch(_){if(mounted)notice();}
  }
  void notice()=>ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Saved doctors are unavailable on this device.')));
  Future<void> toggle(String id)async{
    if(writing)return;
    writing=true;
    try{
      final prefs=await SharedPreferences.getInstance();
      if(!mounted)return;
      final ids=(prefs.getStringList(storageKey)??[]).toSet();
      if(!ids.remove(id))ids.add(id);
      if(!await prefs.setStringList(storageKey,ids.toList()))throw StateError('Save failed');
      if(mounted)setState(()=>saved=ids);
    }catch(_){if(mounted)notice();}finally{writing=false;}
  }
  @override
  Widget build(BuildContext context)=>Material(color:Theme.of(context).colorScheme.surface,child:AppPageBody(
    child:StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(stream:profiles,builder:(context,snap){
    final colors=Theme.of(context).colorScheme;
    final all=snap.data?.docs??[];
    final queryText=widget.search.trim().toLowerCase();
    final categories={'All','Saved',for(final doc in all)if(_profileText(doc.data(),'specialty').isNotEmpty)_profileText(doc.data(),'specialty'),for(final doc in all)if(_profileText(doc.data(),'systemOfMedicine').isNotEmpty)_profileText(doc.data(),'systemOfMedicine')};
    final docs=all.where((doc){
      final d=doc.data();
      final words=[d['name'],d['specialty'],d['systemOfMedicine'],..._languages(d)].join(' ').toLowerCase();
      return words.contains(queryText)&&(category=='All'||(category=='Saved'?saved.contains(doc.id):[d['specialty'],d['systemOfMedicine']].contains(category)));
    }).toList();
    final fees=docs.map((e)=>e.data()).where((d)=>_completeDoctor(d)&&d['acceptingRequests']==true&&d['onlineUntil'] is Timestamp&&(d['onlineUntil'] as Timestamp).toDate().isAfter(DateTime.now())).map(_profileFee).where((fee)=>fee>0).toList()..sort();
    final price=fees.isEmpty?'':fees.first==fees.last?_money(fees.first):'From ${_money(fees.first)}';
    return ListView(key:PageStorageKey('directory.${widget.uid}'),keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.onDrag,padding:const EdgeInsets.only(bottom:20),children:[
      widget.header,
      if(snap.hasError||snap.hasData&&all.isEmpty)...[
        SizedBox(height:340,child:_ChatQueryStatus(api:widget.api,query:query,fromCache:snap.data?.metadata.isFromCache,title:snap.hasError?'Could not load doctors.':snap.data!.metadata.isFromCache?'Connecting…':'No doctors listed yet.',error:snap.error)),
        TextButton(onPressed:()=>setState(()=>profiles=query.snapshots(includeMetadataChanges:true)),child:const Text('Retry'))]
      else if(!snap.hasData)const LinearProgressIndicator()
      else ...[
        Container(margin:const EdgeInsets.fromLTRB(16,16,16,8),padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:AppColors.brand.withValues(alpha:.23),borderRadius:BorderRadius.circular(22)),
          child:Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Find a health consultant',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold,fontSize:20)),
            const SizedBox(height:4),Text([if(price.isNotEmpty&&!snap.data!.metadata.isFromCache)price,'Chat for up to 24 hours'].join(' · '),style:TextStyle(color:colors.primary,fontSize:16))
          ])),const SizedBox(width:6),Icon(Icons.mark_unread_chat_alt_outlined,color:colors.primary,size:38)])),
        if(snap.data!.metadata.isFromCache)const Padding(padding:EdgeInsets.all(12),child:Text('Checking availability and prices…')),
        SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[
          for(final name in categories)Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(label:Text(name),selected:category==name,onSelected:(_)=>setState(()=>category=name)))])),
        if(docs.isEmpty)Padding(padding:const EdgeInsets.all(24),child:Text(category=='Saved'&&saved.isEmpty?'Tap a bookmark to save a doctor on this device.':'No matches. Try another search or speciality.')),
        for(final doc in docs)Builder(builder:(context){
          final d=doc.data(),name=_profileText(d,'name'),years=d['experienceYears'];
          final complete=_completeDoctor(d);
          final online=!snap.data!.metadata.isFromCache&&d['onlineUntil'] is Timestamp&&(d['onlineUntil'] as Timestamp).toDate().isAfter(DateTime.now());
          void open()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>DoctorProfileScreen(app:widget.api.app,doctorId:doc.id)));
          return Column(children:[InkWell(onTap:open,child:Padding(padding:const EdgeInsets.fromLTRB(16,14,8,12),child:Row(children:[
            ChatAvatar(name),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:5,children:[Text(name,style:const TextStyle(fontSize:17,fontWeight:FontWeight.bold)),if(d['verified']==true)Icon(Icons.verified_rounded,color:colors.primary,size:17,semanticLabel:'Verified')]),
              Text(_profileText(d,'specialty')),if(years is num&&years>=0)Text('$years years of experience',style:TextStyle(color:colors.onSurfaceVariant,fontSize:14)),
              if(!snap.data!.metadata.isFromCache)Text(online?(d['acceptingRequests']==true?'● Available':'Busy'):'Offline',style:TextStyle(fontSize:13,color:online?colors.primary:colors.onSurfaceVariant)),
              if(!complete)const Text('Profile incomplete')else if(!snap.data!.metadata.isFromCache)Text(d['freeChatTest']==true?'Free test':'${_money(_profileFee(d))} per chat',style:TextStyle(fontWeight:FontWeight.bold,color:colors.primary))
            ])),Column(children:[
              IconButton(tooltip:saved.contains(doc.id)?'Remove saved doctor':'Save doctor on this device',onPressed:()=>toggle(doc.id),icon:Icon(saved.contains(doc.id)?Icons.bookmark:Icons.bookmark_outline_rounded)),
              TextButton(onPressed:open,child:const Text('Profile'))
            ])
          ]))),const Divider(height:1,indent:16)]);
        }),
        const Padding(padding:EdgeInsets.all(16),child:Text('For non-emergency concerns. Pay only after acceptance.'))
      ]
    ]);
  })));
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
    stream: FirebaseFirestore.instanceFor(app: app).collection('chatDoctors').doc(doctorId).snapshots(includeMetadataChanges:true),
    builder: (context, snap) {
      if (snap.hasError) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('This profile is no longer available. Return to the directory and choose another doctor.'))));
      if (!snap.hasData) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: CircularProgressIndicator()));
      final d = snap.data!.data();
      if (d == null) return Scaffold(appBar: AppBar(title: const Text('Doctor profile')), body: const Center(child: Text('Doctor profile not found.')));
      final ready = _completeDoctor(d) && d['enabled'] == true && d['verified'] == true;
      final experience=d['experienceYears'];
      final cache=snap.data!.metadata.isFromCache;
      final available=ready&&!cache&&d['acceptingRequests']==true&&d['onlineUntil'] is Timestamp&&(d['onlineUntil'] as Timestamp).toDate().isAfter(DateTime.now());
      final name=_profileText(d,'name');
      return Scaffold(appBar:AppBar(title:const Text('Doctor profile')),
        bottomNavigationBar:AppActionBar(child:Column(mainAxisSize:MainAxisSize.min,children:[
          SizedBox(width:double.infinity,child:FilledButton.icon(
            style:FilledButton.styleFrom(backgroundColor:AppColors.brand,foregroundColor:AppColors.ink,minimumSize:const Size(48,54)),
            icon:const Icon(Icons.chat_bubble_outline_rounded),onPressed:available?(){
              if((d['onlineUntil'] as Timestamp).toDate().isAfter(DateTime.now())){_request(context,d);}
              else{ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Please wait for the doctor to come online.')));}
            }:null,label:Text(cache?'Checking availability…':!available?'Chat unavailable':d['freeChatTest']==true?'Request free test chat':'Request chat · ${_money(_profileFee(d))}'))),
          const SizedBox(height:6),Text(d['freeChatTest']==true?'Temporary free test · no payment required':'Pay only after the doctor accepts.')
        ])),
        body:AppPageBody(child:ListView(padding:const EdgeInsets.all(18),children:[
          Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:AppColors.brand.withValues(alpha:.14),borderRadius:BorderRadius.circular(22)),
            child:Column(children:[
              ChatAvatar(name,radius:40),const SizedBox(height:10),
              Text(name,textAlign:TextAlign.center,style:Theme.of(context).textTheme.headlineSmall),
              Text(_profileText(d,'specialty')),Text(_profileText(d,'systemOfMedicine')),
              if(d['verified']==true)const Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.verified_rounded,size:17),SizedBox(width:6),Flexible(child:Text('Verified'))]),
              DoctorAvailability(app:app,doctorId:doctorId),
              if(ready&&!cache&&d['freeChatTest']!=true)Text('${_money(_profileFee(d))} per chat')
            ])),const SizedBox(height:16),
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
      final r = await widget.api.call('requestConsultation', {'doctorUid': widget.doctorId, 'requestId': requestId, 'expectedFeePaise':_profileFee(widget.data), 'concern': concern.text.trim(), 'consent': true}).timeout(const Duration(seconds: 25));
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
  final _attachments=GlobalKey<ChatAttachmentButtonState>();
  StreamSubscription<User?>? _identity;
  bool checkoutOpen=false, awaitingConfirmation=false;
  late final Razorpay checkout;
  final input = TextEditingController();
  bool busy = false, sending = false;
  String? pendingId, pendingText,pendingReply,replyTo,replyLabel;
  bool failed=false;
  final composerFocus=FocusNode();
  static final drafts=<(String,String,String),({DateTime time,String body,String? reply,String? label,String? id})>{};
  late final draftKey=(api.app.name,api.uid??'',widget.consultationId);
  void rememberDraft(){
    drafts.remove(draftKey);
    if(input.text.trim().isEmpty||api.uid!=draftKey.$2||latest?['status']!='active')return;
    if(drafts.length>=5)drafts.remove(drafts.keys.first);
    drafts[draftKey]=(time:DateTime.now(),body:input.text,reply:replyTo,label:replyLabel,
      id:pendingText==input.text.trim()&&pendingReply==replyTo?pendingId:null);
  }
  void selectReply(String id,Map<String,dynamic> m){
    if(sending)return;
    setState((){
      replyTo=id;
      replyLabel=m['voice']!=null?'Voice note':m['image']!=null?'Photo':m['report']!=null?'PDF report':(m['text']??'Message').toString();
      failed=false;
    });
    composerFocus.requestFocus();
  }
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
  void didChangeAppLifecycleState(AppLifecycleState state) { if(state!=AppLifecycleState.resumed)_stopTyping(); if (state == AppLifecycleState.resumed) { markVisibleRead(); if (mounted) setState(() {}); } }
  final _scroll = ScrollController();
  void _jumpToLatest(){
    if(!_scroll.hasClients)return;
    if(motionReduced(context)){_scroll.jumpTo(0);return;}
    unawaited(_scroll.animateTo(0,duration:const Duration(milliseconds:210),curve:Curves.easeOutCubic));
  }
  String? _incoming, _delivered, _read;
  Timer? _typingStop, _typingExpiry;
  DateTime? _lastTyping;
  bool _messagesReady = false;
  StreamSubscription<DocumentSnapshot<Map<String,dynamic>>>? _signals;
  Map<String,dynamic> _peer = {};
  String get _other => latest?['doctorUid']==FirebaseAuth.instanceFor(app:api.app).currentUser?.uid?'patient':'doctor';
  bool get _visible => mounted && ModalRoute.of(context)?.isCurrent == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool _signalNotice=false;
  final _retryAfter=<String,DateTime>{};
  Future<void> _signal(String action,{String? id,bool? active}) async {
    try {
      if(_retryAfter[action]?.isAfter(DateTime.now())==true)throw StateError('Retry later');
      _retryAfter.remove(action);
      await api.call('chatSignal',{...refs,'action':action,if(id!=null)'messageId':id,if(active!=null)'active':active});
    } catch (error) {
      if(error is FirebaseFunctionsException && !_signalNotice && mounted && action=='read' &&
          const {'not-found','permission-denied','unimplemented'}.contains(error.code)){
        _signalNotice=true;
        WidgetsBinding.instance.addPostFrameCallback((_){
          if(_visible)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Read receipts are unavailable. Unread counts may be delayed.')));
        });
      }
      _retryAfter.putIfAbsent(action,()=>DateTime.now().add(const Duration(seconds:25)));
      if (id!=null && mounted) {
        if(_read==id && action=='read')_read=null;
        if(_delivered==id && action=='delivered')_delivered=null;
      }
    }
  }

  void _typing(String value) {
    if(value.trim().isEmpty){_stopTyping();return;}
    final now=DateTime.now();
    if(_lastTyping==null||now.difference(_lastTyping!).inSeconds>=4){
      _lastTyping=now;
      unawaited(_signal('typing',active:true));
    }
    _typingStop?.cancel();
    _typingStop=Timer(const Duration(seconds:3),_stopTyping);
  }

  void _stopTyping(){
    _typingStop?.cancel();
    if(_lastTyping!=null){_lastTyping=null;unawaited(_signal('typing',active:false));}
  }

  bool get _isTyping {
    final until=_peer['${_other}TypingUntil'];
    return until is Timestamp && until.toDate().isAfter(DateTime.now());
  }

  ChatReceipt? _receipt(Timestamp? sent){
    if(sent==null)return null;
    bool reached(String kind){
      final mark=_peer['$_other$kind'];
      return mark is Timestamp && mark.compareTo(sent)>=0;
    }
    return reached('Read')?ChatReceipt.read:reached('Delivered')?ChatReceipt.delivered:ChatReceipt.sent;
  }

  void _loaded(List<QueryDocumentSnapshot<Map<String,dynamic>>> docs){
    final uid=FirebaseAuth.instanceFor(app:api.app).currentUser?.uid;
    if(uid==null)return;
    _messagesReady=true;
    _incoming=null;
    for(final doc in docs){
      if(doc.data()['senderUid']!=uid){_incoming=doc.id;break;}
    }
    final id=_incoming;
    if(id!=null&&_delivered!=id){
      _delivered=id;
      unawaited(_signal('delivered',id:id));
    }
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)markVisibleRead();});
  }

  void markVisibleRead() {
    final c=latest;
    if(!_visible||c==null)return;
    final uid=FirebaseAuth.instanceFor(app:api.app).currentUser?.uid;
    if(uid==null||(uid!=c['doctorUid']&&uid!=c['patientUid']))return;
    final statusOnly=c['status']=='requested'||c['status']=='accepted';
    if(!statusOnly&&!_messagesReady)return;
    if(_scroll.hasClients&&_scroll.offset>4)return;
    if(!statusOnly&&_incoming!=null&&!_scroll.hasClients)return;
    final id=_incoming;
    if(!statusOnly&&id!=null){
      if(_read!=id){_read=id;unawaited(_signal('read',id:id));}
      return;
    }
    final unread=c[uid==c['doctorUid']?'doctorUnread':'patientUnread'];
    if(unread is num&&unread>0&&!markingRead&&
        (statusOnly||c[uid==c['doctorUid']?'lastPatientMessageAt':'lastDoctorMessageAt']==null)){
      markingRead=true;
      api.call('updateConsultation',{...refs,'action':'read','expectedStatus':c['status'],'statusOnly':true})
        .catchError((_)=>null).whenComplete(()=>markingRead=false);
    }
  }
  Stream<QuerySnapshot<Map<String, dynamic>>> messageStream() => api.db.collection('consultations').doc(widget.consultationId).collection('messages').orderBy('createdAt', descending: true).limit(messageLimit).snapshots();
  Map<String, dynamic> get refs => {'consultationId': widget.consultationId};
  @override
  void initState() {
    super.initState(); WidgetsBinding.instance.addObserver(this); checkout = Razorpay();
    checkout.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
      checkoutOpen=false;awaitingConfirmation=true;
      unawaited(checkPayment({'orderId':r.orderId,'paymentId':r.paymentId,'signature':r.signature}));
    });
    checkout.on(Razorpay.EVENT_PAYMENT_ERROR, (_) { checkoutOpen=false;if (mounted&&!awaitingConfirmation) { setState(() => busy = false); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Checkout closed. Check payment status before trying again if money was deducted.'))); }});
    checkout.on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {
      checkoutOpen=false;
      if(mounted)unawaited(checkPayment());
    });
    timer = Timer.periodic(const Duration(seconds: 30), (_) { if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) setState(() {}); });
    final auth=FirebaseAuth.instanceFor(app:api.app);
    final initialUid=auth.currentUser?.uid;
    drafts.removeWhere((k,v)=>DateTime.now().difference(v.time).inMinutes>=10||k.$1==api.app.name&&k.$2!=initialUid);
    final draft=drafts.remove(draftKey);
    if(draft!=null){
      input.text=draft.body;replyTo=draft.reply;replyLabel=draft.label;
      pendingId=draft.id;pendingReply=replyTo;
      pendingText=pendingId==null?null:input.text.trim();
    }
    _identity=auth.authStateChanges().listen((user){
      if(mounted&&user?.uid!=initialUid){
        reads?.cancel();_signals?.cancel();_typingStop?.cancel();
        drafts.remove(draftKey);input.clear();replyTo=null;replyLabel=null;
        setState((){latest=null;roomLoaded=true;_peer={};});
      }
    });
    _scroll.addListener(markVisibleRead);
    _signals=api.db.collection('consultations').doc(widget.consultationId).collection('signals').doc('live').snapshots().listen((snap){
      if(!mounted)return;
      setState(()=>_peer=snap.data()??{});
      _typingExpiry?.cancel();
      _typingExpiry=Timer(const Duration(milliseconds:6600),(){if(mounted)setState((){});});
    },onError:(Object _){if(mounted)setState(()=>_peer={});});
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
  void dispose() { rememberDraft();composerFocus.dispose();WidgetsBinding.instance.removeObserver(this); appRouteObserver.unsubscribe(this); _stopTyping(); _typingExpiry?.cancel(); _identity?.cancel(); _signals?.cancel(); _scroll.dispose(); timer?.cancel(); reads?.cancel(); checkout.clear(); input.dispose(); super.dispose(); }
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
      if(mounted&&r['status']=='pending'&&r['retryAllowed']==true&&!awaitingConfirmation){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No completed payment found. If you were charged, contact support before retrying.')));
        return;
      }
      if (mounted && r['status'] == 'pending') ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment confirmation pending. Check again shortly; do not pay again if money was deducted.')));
    } catch (e) { if (mounted) _error(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> pay() async {
    if(busy||checkoutOpen||awaitingConfirmation)return;
    final initial=latest;
    if(initial==null||initial['status']!='accepted'||initial['patientUid']!=api.uid||_freeTest(initial))return;
    setState(() => busy = true);
    try {
      // Reconcile before presenting checkout so captured orders are never reopened.
      final recovered = await api.call('checkConsultationPayment', refs);
      if (!mounted||latest?['status']!='accepted'||api.uid!=initial['patientUid'])return;
      if(recovered['status']=='pending'&&!canResumeOrder(recovered as Map)){
        throw StateError('Payment is being checked. Do not pay again. Use Check status or contact support.');
      }
      if(!['accepted','pending'].contains(recovered['status']))return;
      final order = await api.call('createConsultationOrder', refs);
      if (!mounted || order['orderId'] == null || latest?['status']!='accepted'||api.uid!=initial['patientUid']||ModalRoute.of(context)?.isCurrent!=true)return;
      if(!matchesChatOrder(order as Map,latest!)){
        throw StateError('The checkout details changed. Reopen the chat to check the fee.');
      }
      checkoutOpen=true;
      checkout.open({'key': order['keyId'], 'order_id': order['orderId'], 'amount': order['amount'], 'currency': 'INR', 'name': 'DocQue', 'description': 'Text consultation', 'theme': {'color': '#78CDE2'}});
    } catch (e) { checkoutOpen=false;if (mounted) _error(context, e); }
    finally { if (mounted&&!checkoutOpen) setState(() => busy = false); }
  }
  Future<void> send() async {
    if (sending || input.text.trim().isEmpty) return;
    setState(() => sending = true);
    _stopTyping();
    final body = input.text.trim();
    if (pendingText != body||pendingReply!=replyTo) {pendingReply=replyTo; pendingText = body; pendingId = api.db.collection('consultations').doc().id; }
    try {
      await api.call('sendConsultationMessage', {...refs, 'messageId': pendingId, 'text': body,if(replyTo!=null)'replyTo':replyTo});
      if(drafts[draftKey]?.id==pendingId)drafts.remove(draftKey);
      if (mounted) { failed=false;replyTo=null;replyLabel=null;if(input.text.trim()==body)input.clear(); pendingId = null; pendingText = null; _jumpToLatest(); }
    } catch (e) { if(mounted){failed=input.text.trim()==body;_error(context,e);} }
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
          onPressed: busy||checkoutOpen||awaitingConfirmation ? null : pay, child: Text(awaitingConfirmation?'Checking payment':'Pay & open chat')))),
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
      final doctor = c['doctorUid'] == uid;
      final state = c['status'];
      final deadline = c['firstReplyBy'] as Timestamp?;
      final expiry = c['expiresAt'] as Timestamp?;
      final minutesLeft = expiry == null ? null : (expiry.toDate().difference(DateTime.now()).inSeconds / 60).ceil();
      final overdue = !_freeTest(c) && c['firstDoctorReplyAt'] == null && deadline != null && deadline.toDate().isBefore(DateTime.now());
      final open = state == 'active' && (_freeTest(c)||c['paymentStatus']=='paid') && !overdue && expiry != null && expiry.toDate().isAfter(DateTime.now());
      final waiting = state == 'requested' || state == 'accepted';
      final colors=Theme.of(context).colorScheme;
      final name=doctor?'Patient consultation':(c['doctorName']??'Doctor').toString();
      final canClose=state=='active'&&(c['firstDoctorReplyAt']!=null||_freeTest(c))&&
        (!doctor||_freeTest(c)||(expiry!=null&&!expiry.toDate().isAfter(DateTime.now())));
      return Scaffold(
        appBar: AppBar(backgroundColor:colors.surface,foregroundColor:colors.onSurface,titleSpacing:0,centerTitle:false,
          toolbarHeight:MediaQuery.textScalerOf(context).scale(16)>21?90:70,
          title:Row(children:[
            if(MediaQuery.sizeOf(context).width>340)...[ChatAvatar(name,radius:21),const SizedBox(width:10)],
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.bold,color:colors.onSurface,fontSize:17)),
              if(!doctor)DefaultTextStyle(style:TextStyle(color:colors.onSurfaceVariant),child:DoctorAvailability(app:api.app,doctorId:c['doctorUid'] as String))]))]),
          actions:[PopupMenuButton<String>(tooltip:'Chat options',onSelected:(value){
            if(value=='details')_details(c);
            if(value=='profile')Navigator.push(context,MaterialPageRoute(builder:(_)=>DoctorProfileScreen(app:api.app,doctorId:c['doctorUid'] as String)));
            if(value=='close')action('close');
          },itemBuilder:(_)=>[
            if(!doctor)const PopupMenuItem(value:'profile',child:Text('Doctor profile')),
            const PopupMenuItem(value:'details',child:Text('Consultation details')),
            if(canClose)PopupMenuItem(value:'close',enabled:!busy,child:const Text('End consultation'))])]),
        bottomNavigationBar: _footer(c, doctor, overdue),
        body: SafeArea(bottom: false, child: Column(children: [
          if(!typing)Material(color:colors.surface,child:Padding(padding:const EdgeInsets.fromLTRB(12,0,12,8),
            child:Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:10,children:[
            TextButton.icon(onPressed:()=>_details(c),icon:const Icon(Icons.schedule_rounded,size:18),
              label:Text(open?(minutesLeft!=null && minutesLeft>0 && minutesLeft<=60?'$minutesLeft min left':'Ends ${_date(expiry)}'):_status(c),style:TextStyle(fontSize:13,color:colors.onSurfaceVariant))),
            if(!doctor)FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:AppColors.brand,foregroundColor:AppColors.ink,minimumSize:const Size(48,48)),
              onPressed:(){
                final phone=FirebaseAuth.instanceFor(app:api.app).currentUser?.phoneNumber;
                if(phone==null||!RegExp(r'^\+91[0-9]{10}$').hasMatch(phone)){
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Sign in with your linked phone to book.')));
                  return;
                }
                Navigator.push(context,MaterialPageRoute(builder:(_)=>chatBookingDirectory(
                  phone.substring(3),(c['doctorName']??'').toString().replaceFirst(RegExp(r'^dr\.?\s+',caseSensitive:false),''))));
              },
              icon:const Icon(Icons.calendar_month_outlined),label:const Text('Book Appointment'),
            )]))),
          if (_freeTest(c) && !typing) const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: AppNotice(text: '₹0 test conversation · no payment collected')),
          if (busy && !waiting && !overdue) const LinearProgressIndicator(),
          if (waiting) Expanded(child: _waitingCard(c, doctor))
          else
          Expanded(child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: messages,
            builder: (context, messages) {
              if (messages.hasError) return Center(child: TextButton.icon(
                icon:const Icon(Icons.refresh), label:const Text('Retry loading messages'),
                onPressed:()=>setState((){this.messages=messageStream();})));
              if (!messages.hasData) return const Center(child:CircularProgressIndicator());
              final docs = messages.data!.docs;
              _loaded(docs);
              if (docs.isEmpty) return AppEmptyState(icon: Icons.chat_bubble_outline_rounded,
                title: open ? 'Start your conversation' : overdue ? 'Doctor reply overdue' : 'Consultation closed',
                message: open ? 'Your consultation is open. Send a message below.' : overdue ? 'The first-reply deadline has passed. You can request a refund review below.' : 'There are no messages in this conversation. View the consultation details for its status.');
              return Stack(children:[ListView.builder(controller:_scroll,reverse: true, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<String>) return null;
                  final index = docs.indexWhere((doc) => doc.id == key.value);
                  return index < 0 ? null : index;
                }, padding: const EdgeInsets.all(16), itemCount: docs.length + 1,
                itemBuilder: (context, i) {
                  if (i == docs.length) return docs.length < messageLimit ? const SizedBox.shrink() : MotionPress(child: TextButton(onPressed: () => setState(() { messageLimit += 50; this.messages = messageStream(); }), child: const Text('Load earlier messages')));
                  final m = docs[i].data(); final mine = m['senderUid'] == uid;
                  final day = _messageDay(m['createdAt'] as Timestamp?);
                  final previousDay = i + 1 < docs.length ? _messageDay(docs[i + 1].data()['createdAt'] as Timestamp?) : null;
                  return Column(key: ValueKey(docs[i].id), children: [
                    if (day != previousDay) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(day, style: Theme.of(context).textTheme.labelSmall)),
                    Semantics(customSemanticsActions:open?{const CustomSemanticsAction(label:'Reply'):()=>selectReply(docs[i].id,m)}:null,
                    child:GestureDetector(onDoubleTap:open?()=>selectReply(docs[i].id,m):null,
                      onHorizontalDragEnd:open?(d){if((d.primaryVelocity??0)>150)selectReply(docs[i].id,m);}:null,
                      child:ChatBubble(mine:mine,time:_messageTime(m['createdAt'] as Timestamp?),
                      receipt:mine?_receipt(m['createdAt'] as Timestamp?):null,
                      child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start, children:[
                      if(m['reply'] is Map)Container(margin:const EdgeInsets.only(bottom:6),padding:const EdgeInsets.all(9),
                        decoration:BoxDecoration(color:Colors.black.withValues(alpha:.07),borderRadius:BorderRadius.circular(10)),
                        child:Text('↪ ${m['reply']['preview']}',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:14,color:mine?AppColors.ink:colors.onSurface))),
                      if(m['report'] is Map && m['report']['path'] is String)
                        ChatReport(app:api.app,bytes:(m['report']['size'] as num?)?.toInt(),path:m['report']['path'] as String),
                      if (m['voice'] is Map && m['voice']['path'] is String)
                        VoiceNotePlayer.private(key: ValueKey(m['voice']['path']), app: api.app, path: m['voice']['path'] as String,levels:(m['voice']['levels'] is List)?(m['voice']['levels'] as List).whereType<int>().take(300).toList():const []),
                      if (m['image'] is Map && m['image']['path'] is String) ...[
                        PrivateChatImage(key: ValueKey(m['image']['path']), app: api.app, path: m['image']['path'] as String),
                        const SizedBox(height: 8),
                      ],
                      if ((m['text'] as String? ?? '').isNotEmpty) SelectableText('${m['text']}', style: TextStyle(color: mine ? AppColors.ink : Theme.of(context).colorScheme.onSurface)),
                    ])))),
                  ]);
                }),
                Positioned(right:12,bottom:12,child:ListenableBuilder(listenable:_scroll,builder:(context,_){
                  if(!_scroll.hasClients||_scroll.offset<180)return const SizedBox.shrink();
                  return IconButton.filledTonal(tooltip:'Latest messages',onPressed:_jumpToLatest,
                    icon:const Icon(Icons.keyboard_arrow_down_rounded));
                })),
              ]);
            })),

          if(open&&replyTo!=null)ListTile(dense:true,leading:const Icon(Icons.reply),title:Text(replyLabel??'Reply',maxLines:1,overflow:TextOverflow.ellipsis),trailing:IconButton(tooltip:'Cancel reply',icon:const Icon(Icons.close),onPressed:sending?null:()=>setState((){replyTo=null;replyLabel=null;failed=false;}))),
          if(open&&failed&&!sending)TextButton.icon(onPressed:send,icon:const Icon(Icons.refresh),label:const Text('Send unconfirmed · Retry')),
          if(open&&_isTyping)Align(alignment:Alignment.centerLeft,child:Padding(padding:const EdgeInsets.fromLTRB(18,2,12,8),
            child:Text('•••  Typing…',style:TextStyle(color:colors.primary,fontWeight:FontWeight.w600)))),
          if (open) DecoratedBox(
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
            child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                ChatAttachmentButton(key:_attachments,app: api.app, consultationId: widget.consultationId, enabled: !sending),
                Expanded(child: TextField(controller: input, focusNode:composerFocus,onChanged:(v){if(failed)setState(()=>failed=false);_typing(v);}, minLines: 1, maxLines: 4, maxLength: 3000,
                  textCapitalization:TextCapitalization.sentences,
                  decoration: InputDecoration(hintText:'Message',counterText:'',filled:true,fillColor:colors.surfaceContainerLow,
                    suffixIcon:MediaQuery.sizeOf(context).width<350?null:IconButton(onPressed:sending?null:()=>_attachments.currentState?.camera(),tooltip:'Take a photo',icon:const Icon(Icons.photo_camera_outlined)),
                    enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(26),borderSide:BorderSide.none),
                    contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:12)))),
                const SizedBox(width: 8),
                ValueListenableBuilder<TextEditingValue>(valueListenable: input, builder: (context, value, _) =>
                  value.text.trim().isEmpty&&!sending
                    ? VoiceNoteButton(app: api.app, consultationId: widget.consultationId, enabled: true)
                    : IconButton.filled(style:IconButton.styleFrom(backgroundColor:AppColors.brand,foregroundColor:AppColors.ink,minimumSize:const Size.square(48)),onPressed: sending ? null : send, tooltip: 'Send message',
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
