import 'dart:async';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

const _limit = 5 * 1024 * 1024;

Future<void> chooseReport(
  BuildContext context,
  FirebaseApp app,
  String room,
) async {
  final auth = FirebaseAuth.instanceFor(app: app);
  final uid = auth.currentUser?.uid;
  if (uid == null) return;
  final picked = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['pdf'],
    allowMultiple: false,
    withData: false,
  );
  if (picked == null || !context.mounted || auth.currentUser?.uid != uid)
    return;
  final file = picked.files.single;
  if (file.size > _limit || file.path == null || file.size < 12) {
    throw StateError('Choose a PDF up to 5 MB.');
  }
  final data = await File(file.path!).readAsBytes();
  if (data.length > _limit ||
      data.length < 12 ||
      String.fromCharCodes(data.take(5)) != '%PDF-') {
    throw StateError('Choose a PDF up to 5 MB.');
  }
  if (!context.mounted || auth.currentUser?.uid != uid) return;
  final id = FirebaseFirestore.instanceFor(
    app: app,
  ).collection('consultations').doc().id;
  final ref = FirebaseStorage.instanceFor(
    app: app,
  ).ref('consultationReports/$room/$uid/$id');
  bool busy = false, failed = false, uploaded = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: const Text('Send PDF?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(file.name),
                const SizedBox(height: 12),
                Text(
                  failed
                      ? 'Delivery unconfirmed. Retry the same file or check the chat.'
                      : 'Check that this report belongs in this conversation.',
                ),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      update(() => busy = true);
                      try {
                        if (auth.currentUser?.uid != uid)
                          throw StateError('Account changed');
                        if (!uploaded) {
                          try {
                            await ref.getMetadata().timeout(
                              const Duration(seconds: 15),
                            );
                          } on FirebaseException catch (e) {
                            if (e.code != 'object-not-found') rethrow;
                            final upload = ref.putData(
                              data,
                              SettableMetadata(
                                contentType: 'application/pdf',
                                cacheControl: 'private, no-store',
                              ),
                            );
                            try {
                              await upload.timeout(const Duration(seconds: 45));
                            } on TimeoutException {
                              await upload.cancel();
                              rethrow;
                            }
                          }
                          uploaded = true;
                        }
                        if (!dialog.mounted) return;
                        if (auth.currentUser?.uid != uid)
                          throw StateError('Account changed');
                        await FirebaseFunctions.instanceFor(
                              app: app,
                              region: 'asia-south1',
                            )
                            .httpsCallable('sendConsultationMessage')
                            .call({
                              'consultationId': room,
                              'messageId': id,
                              'reportPath': ref.fullPath,
                            })
                            .timeout(const Duration(seconds: 25));
                        if (dialog.mounted) Navigator.pop(dialog);
                      } catch (_) {
                        if (dialog.mounted)
                          update(() {
                            busy = false;
                            failed = true;
                          });
                      }
                    },
              child: Text(failed ? 'Retry' : 'Send'),
            ),
          ],
        ),
      ),
    ),
  );
}

class ChatReport extends StatefulWidget {
  final FirebaseApp app;
  final String path;
  final int? bytes;
  const ChatReport({
    super.key,
    this.bytes,
    required this.app,
    required this.path,
  });
  @override
  State<ChatReport> createState() => _ChatReportState();
}

class _ChatReportState extends State<ChatReport> {
  bool saving = false;
  Future<void> save() async {
    setState(() => saving = true);
    try {
      final auth = FirebaseAuth.instanceFor(app: widget.app);
      final uid = auth.currentUser?.uid;
      if (uid == null) return;
      final data = await FirebaseStorage.instanceFor(
        app: widget.app,
      ).ref(widget.path).getData(_limit);
      if (data == null) throw StateError('Missing PDF');
      if (!mounted || auth.currentUser?.uid != uid) return;
      await FilePicker.platform.saveFile(
        dialogTitle: 'Save a private copy',
        fileName: 'DocQue-report.pdf',
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        bytes: data,
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save this PDF. Try again.')),
        );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      foregroundColor: DefaultTextStyle.of(context).style.color,
    ),
    onPressed: saving ? null : save,
    icon: const Icon(Icons.picture_as_pdf_outlined),
    label: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(saving ? 'Loading…' : 'Save PDF report'),
        if (widget.bytes != null)
          Text(
            '${(widget.bytes! / 1024).ceil()} KB',
            style: const TextStyle(fontSize: 12),
          ),
      ],
    ),
  );
}
