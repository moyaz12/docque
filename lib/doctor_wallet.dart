import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_functions/cloud_functions.dart';

class DoctorWalletScreen extends StatefulWidget {
  final FirebaseApp app;
  const DoctorWalletScreen({super.key, required this.app});
  @override
  State<DoctorWalletScreen> createState() => _DoctorWalletScreenState();
}
class _DoctorWalletScreenState extends State<DoctorWalletScreen> {
  final List<Map<String, dynamic>> entries = [];
  bool busy = false;
  String? cursor, error;
  String money(num? p) => p == null ? 'Not assigned' : '₹${(p / 100).toStringAsFixed(2)}';
  String date(dynamic ms) {
    if (ms is! num) return 'After consultation completion';
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt()).toLocal();
    return '${d.day}/${d.month}/${d.year}';
  }
  String label(String? value) => const <String, String>{
    'pending': 'Locked · 7-day hold', 'available': 'Available for payout',
    'processing': 'Payout in progress', 'paid': 'Paid out', 'on_hold': 'Under review',
    'refunded': 'Refunded', 'needs_policy': 'Commission review pending',
  }[value] ?? 'Pending';
  @override
  void initState() { super.initState(); load(); }
  Future<void> load({bool more = false}) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      final result = await FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1')
        .httpsCallable('getDoctorWallet').call(<String, dynamic>{if (more && cursor != null) 'cursor': cursor});
      final data = Map<String, dynamic>.from(result.data as Map);
      final list = (data['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (!mounted) return;
      setState(() { if (!more) entries.clear(); entries.addAll(list); cursor = data['nextCursor'] as String?; });
    } catch (e) {
      if (mounted) setState(() => error = e is FirebaseFunctionsException ? e.message ?? 'Could not load earnings.' : 'Could not load earnings. Try again.');
    } finally { if (mounted) setState(() => busy = false); }
  }
  void details(Map<String, dynamic> e) {
    showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (context) => SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Consultation earnings', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 20), Text('Reference: ${e['consultationId']}'),
        const SizedBox(height: 12), Text('Patient paid: ${money(e['grossPaise'] as num?)}'),
        Text('DocQue commission: ${money(e['platformPaise'] as num?)}'),
        const Divider(height: 28), Text('Your share: ${money(e['doctorPaise'] as num?)}', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12), Text(label(e['state'] as String?)), Text('Unlocks: ${date(e['unlockAt'])}'),
        if (e['batchId'] != null) Text('Payout: ${e['batchId']}'),
        if (e['settlementId'] != null) Text('Bank settlement: ${e['settlementId']}'),
        const SizedBox(height: 20), const Text('Bank payouts are processed after review. An unlock date is not a guaranteed bank credit date.'),
      ]))));
  }
  @override
  Widget build(BuildContext context) {
    num sum(List<String> states) => entries.where((e) => states.contains(e['state'])).fold<num>(0, (v,e) => v + (e['doctorPaise'] as num? ?? 0));
    final theme = Theme.of(context);
    return Scaffold(appBar: AppBar(title: const Text('Wallet & earnings'), actions: [IconButton(tooltip: 'Refresh earnings', onPressed: busy ? null : () => load(), icon: const Icon(Icons.refresh))]),
      body: RefreshIndicator(onRefresh: () => load(), child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
        Text('Your care. Your earnings.', style: theme.textTheme.headlineSmall), const SizedBox(height: 8),
        const Text('Earnings appear after verified payment. Each consultation stays locked for 7 days after completion and the service window.'),
        const SizedBox(height: 20),
        LayoutBuilder(builder: (context, box) => Wrap(spacing: 12, runSpacing: 12, children: [
          for (final item in <String, num>{'Available': sum(['available']), 'Locked / held': sum(['pending','on_hold']), 'Processing': sum(['processing']), 'Paid out': sum(['paid'])}.entries)
            SizedBox(width: (box.maxWidth - 12) / 2, child: Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.key, style: theme.textTheme.bodySmall), const SizedBox(height: 8), FittedBox(fit: BoxFit.scaleDown, child: Text(money(item.value), style: theme.textTheme.titleLarge)),
            ])))),
        ])),
        const SizedBox(height: 12), Text(cursor != null ? 'Totals cover loaded records only. Load more to include earlier earnings.' : 'Totals cover all loaded earnings. Payouts require approval.', style: theme.textTheme.bodySmall),
        if (entries.any((e) => e['state'] == 'needs_policy')) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Some earnings await an agreed commission rate. Their share is not included in the totals yet.')),
        const SizedBox(height: 24), Text('Earnings history', style: theme.textTheme.titleMedium), const SizedBox(height: 10),
        if (error != null) Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [Text(error!), TextButton(onPressed: () => load(), child: const Text('Try again'))]))),
        if (!busy && error == null && entries.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Text('No paid consultations yet. Free test chats do not create earnings.', textAlign: TextAlign.center)),
        for (final e in entries) Card(child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          title: Text(money(e['doctorPaise'] as num?)), subtitle: Text('${label(e['state'] as String?)}\nUnlocks: ${date(e['unlockAt'])}'),
          trailing: const Icon(Icons.chevron_right), onTap: () => details(e))),
        if (busy) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (cursor != null && !busy) OutlinedButton(onPressed: () => load(more: true), child: const Text('Load more earnings')),
      ])));
  }
}
