import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

class ClinicQueue extends StatefulWidget {
  final String clinicId, day;
  final Widget Function(BuildContext, Map<String, dynamic>) builder;
  const ClinicQueue(
    this.clinicId,
    this.day, {
    required this.builder,
    super.key,
  });
  @override
  State<ClinicQueue> createState() => _ClinicQueueState();
}

class _ClinicQueueState extends State<ClinicQueue> {
  late Stream<Map<String, dynamic>> stream = watch();
  Stream<Map<String, dynamic>> watch() async* {
    final ref = FirebaseFirestore.instance
        .collection('clinic')
        .doc(widget.clinicId)
        .collection('queue')
        .doc(widget.day);
    var requested = false;
    await for (final snap in ref.snapshots(includeMetadataChanges: true)) {
      if (snap.metadata.isFromCache) {
        await ref
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 15));
        continue;
      }
      if (snap.exists) {
        yield snap.data()!;
        continue;
      }
      if (requested) throw StateError('Queue unavailable');
      requested = true;
      await FirebaseFunctions.instanceFor(region: 'asia-south1')
          .httpsCallable('ensureClinicQueue')
          .call({'clinicId': widget.clinicId})
          .timeout(const Duration(seconds: 15));
      if (!(await ref.get(const GetOptions(source: Source.server))).exists)
        throw StateError('Queue unavailable');
    }
  }

  @override
  void didUpdateWidget(ClinicQueue old) {
    super.didUpdateWidget(old);
    if (old.clinicId != widget.clinicId || old.day != widget.day)
      stream = watch();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
    key: ObjectKey(stream),
    stream: stream,
    builder: (context, s) {
      if (s.hasError)
        return Center(
          child: TextButton.icon(
            icon: const Icon(Icons.refresh),
            label: const Text('Queue unavailable. Retry'),
            onPressed: () => setState(() => stream = watch()),
          ),
        );
      if (!s.hasData)
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text('Checking queue…'),
          ),
        );
      return widget.builder(context, s.data!);
    },
  );
}
