import 'chat_reports.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _maxImageBytes = 5 * 1024 * 1024;
String _imageError(Object e) {
  if (e is TimeoutException) return 'Confirmation is delayed. Retry this photo to check the same message.';
  if (e is FirebaseException) {
    if (e.code == 'unauthorized' || e.code == 'permission-denied') return 'Photo access is unavailable. Check your account, chat status and Storage setup.';
    if (e.code == 'canceled') return 'Upload cancelled. You can retry.';
    return e.message ?? 'Could not send this photo. Please retry.';
  }
  return 'Could not open or send this photo. Try a smaller image and check camera/photo permissions.';
}

/// Recovers a picker result only in the same signed-in account and room.
class ChatAttachmentButton extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  final bool enabled;
  const ChatAttachmentButton({super.key, required this.app, required this.consultationId, required this.enabled});
  @override
  State<ChatAttachmentButton> createState() => ChatAttachmentButtonState();
}
class ChatAttachmentButtonState extends State<ChatAttachmentButton> {
  bool picking = false;
  String get identity => '${widget.app.name}|${FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid}|${widget.consultationId}';
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => recover()); }
  Future<void> recover() async {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('pendingChatPhoto') != identity) return;
      final result = await ImagePicker().retrieveLostData();
      await prefs.remove('pendingChatPhoto');
      if (result.files?.isNotEmpty == true && mounted) await preview(result.files!.first);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_imageError(e)))); }
  }
  Future<void> preview(XFile file) async {
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _PhotoPreview(app: widget.app, consultationId: widget.consultationId, file: file)));
  }
  void camera()=>choose(ImageSource.camera);
  Future<void> choose([ImageSource? direct]) async {
    if (picking || !widget.enabled) return;
    final originalIdentity = identity;
    final source = direct ?? await showModalBottomSheet<Object>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(leading: const Icon(Icons.picture_as_pdf_outlined), title: const Text('PDF report or prescription'), subtitle: const Text('Up to 5 MB'), onTap: () => Navigator.pop(context, 'pdf')),
      ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(context, ImageSource.camera)),
      ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(context, ImageSource.gallery)),
    ])));
    if (source == null || !mounted) return;
    setState(() => picking = true);
    try {
      if (identity != originalIdentity) return;
      if (source == 'pdf') {
        await chooseReport(context,widget.app,widget.consultationId);
        return;
      }
      if (source is! ImageSource) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pendingChatPhoto', originalIdentity);
      final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85, requestFullMetadata: false);
      await prefs.remove('pendingChatPhoto');
      if (file != null && mounted && identity == originalIdentity) await preview(file);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        source == 'pdf' ? 'Could not open this PDF. Choose a file up to 5 MB.' : _imageError(e))));
    }
    finally { if (mounted) setState(() => picking = false); }
  }
  @override
  Widget build(BuildContext context) => IconButton(tooltip: 'Attach photo or PDF', onPressed: widget.enabled && !picking ? choose : null,
    icon: const Icon(Icons.add_rounded));
}

class _PhotoPreview extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  final XFile file;
  const _PhotoPreview({required this.app, required this.consultationId, required this.file});
  @override
  State<_PhotoPreview> createState() => _PhotoPreviewState();
}
class _PhotoPreviewState extends State<_PhotoPreview> {
  final caption = TextEditingController();
  Uint8List? bytes;
  String? error;
  bool sending = false, uploaded = false, committing = false, attempted = false;
  double progress = 0;
  UploadTask? task;
  StreamSubscription<TaskSnapshot>? progressEvents;
  late final String messageId = FirebaseFirestore.instanceFor(app: widget.app).collection('consultations').doc().id;
  late final String owner = FirebaseAuth.instanceFor(app: widget.app).currentUser!.uid;
  late final String path = 'consultationImages/${widget.consultationId}/$owner/$messageId';
  @override
  void initState() { super.initState(); prepare(); }
  Future<void> prepare() async {
    try {
      if (await widget.file.length() > 20 * 1024 * 1024) throw StateError('Image too large');
      final raw = await widget.file.readAsBytes();
      final codec = await ui.instantiateImageCodec(raw);
      try {
        final frame = await codec.getNextFrame();
        try {
          if (frame.image.width > 4096 || frame.image.height > 4096) throw StateError('Image too large');
          // Re-encode raster pixels so camera location/EXIF metadata is not uploaded.
          final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null || png.lengthInBytes > _maxImageBytes) throw StateError('Image too large');
          if (mounted) setState(() => bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        } finally { frame.image.dispose(); }
      } finally { codec.dispose(); }
    } catch (_) { if (mounted) setState(() => error = 'Could not prepare this image. Choose a smaller JPEG, PNG or WebP photo (up to 5 MB after resizing).'); }
  }
  Future<void> send() async {
    if (sending || bytes == null) return;
    setState(() { sending = true; error = null; attempted = true; });
    try {
      if (FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid != owner) throw StateError('Account changed');
      final ref = FirebaseStorage.instanceFor(app: widget.app).ref(path);
      if (!uploaded) {
        try { await ref.getMetadata(); uploaded = true; }
        on FirebaseException catch (e) { if (e.code != 'object-not-found') rethrow; }
      }
      if (!uploaded) {
        task = ref.putData(bytes!, SettableMetadata(contentType: 'image/png', cacheControl: 'private, no-store'));
        progressEvents = task!.snapshotEvents.listen((s) { if (mounted && s.totalBytes > 0) setState(() => progress = s.bytesTransferred / s.totalBytes); });
        await task!;
        uploaded = true;
        await progressEvents?.cancel();
      }
      if (mounted) setState(() => committing = true);
      await FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1').httpsCallable('sendConsultationMessage').call({
        'consultationId': widget.consultationId, 'messageId': messageId, 'text': caption.text.trim(), 'imagePath': path,
      }).timeout(const Duration(seconds: 25));
      if (mounted) Navigator.pop(context);
    } catch (e) { if (mounted) setState(() => error = _imageError(e)); }
    finally { await progressEvents?.cancel(); if (mounted) setState(() { sending = false; committing = false; }); }
  }
  @override
  void dispose() { progressEvents?.cancel(); caption.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => PopScope(canPop: !sending, child: Scaffold(
    appBar: AppBar(title: const Text('Preview photo')),
    body: SafeArea(child: Column(children: [
      Expanded(child: bytes == null ? Center(child: error == null ? const CircularProgressIndicator() : const Icon(Icons.broken_image_outlined, size: 48))
        : InteractiveViewer(child: Center(child: Image.memory(bytes!, fit: BoxFit.contain)))),
      if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: TextField(controller: caption, enabled: !attempted, minLines: 1, maxLines: 3, maxLength: 1500,
        decoration: const InputDecoration(hintText: 'Add a caption (optional)'))),
      const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('Only this consultation’s participants can open the photo in DocQue. Share only what is needed.', style: TextStyle(fontSize: 12))),
      if (sending) Padding(padding: const EdgeInsets.all(16), child: Column(children: [LinearProgressIndicator(value: committing ? null : progress),
        Text(committing ? 'Confirming message…' : 'Uploading ${(progress * 100).round()}%'),
        if (!committing && task != null) TextButton(onPressed: () async { await task?.cancel(); }, child: const Text('Cancel upload'))])),
      Padding(padding: const EdgeInsets.all(16), child: Row(children: [
        TextButton(onPressed: sending ? null : () => Navigator.pop(context), child: Text(attempted ? 'Back to chat' : 'Remove photo')),
        const Spacer(), FilledButton.icon(onPressed: sending || bytes == null ? null : send, icon: const Icon(Icons.send_rounded), label: Text(attempted ? 'Retry same photo' : 'Send photo')),
      ])),
    ])),
  ));
}

/// Authenticated reads, never a saved tokenized public download URL.
class PrivateChatImage extends StatefulWidget {
  final FirebaseApp app;
  final String path;
  const PrivateChatImage({super.key, required this.app, required this.path});
  @override
  State<PrivateChatImage> createState() => _PrivateChatImageState();
}
class _PrivateChatImageState extends State<PrivateChatImage> {
  late Future<Uint8List?> data = load();
  Future<Uint8List?> load() => FirebaseStorage.instanceFor(app: widget.app).ref(widget.path).getData(_maxImageBytes);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(future: data, builder: (context, snap) {
    if (snap.hasError) return TextButton.icon(onPressed: () => setState(() => data = load()), icon: const Icon(Icons.refresh), label: const Text('Retry photo'));
    if (!snap.hasData) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
    final bytes = snap.data!;
    return Semantics(label: 'Photo attachment. Tap to enlarge.', button: true, child: InkWell(onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('Photo')), body: SafeArea(child: InteractiveViewer(minScale: .5, maxScale: 5, child: Center(child: Image.memory(bytes, fit: BoxFit.contain))))))),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(bytes, height: 190, width: 240, fit: BoxFit.cover, cacheWidth: 640,
        errorBuilder: (_, __, ___) => const SizedBox(height: 100, child: Center(child: Text('Photo could not be displayed')))))));
  });
}
