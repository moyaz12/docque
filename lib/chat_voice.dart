import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'app_route_observer.dart';

const _maxVoiceBytes = 4 * 1024 * 1024;

class VoiceNoteButton extends StatelessWidget {
  final FirebaseApp app;
  final String consultationId;
  final bool enabled;

  const VoiceNoteButton({
    super.key,
    required this.app,
    required this.consultationId,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Record voice note',
    icon: const Icon(Icons.mic_none_rounded),
    onPressed: enabled ? () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (_) => _VoiceRecorder(app: app, consultationId: consultationId),
    ) : null,
  );
}

class _VoiceRecorder extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  const _VoiceRecorder({required this.app, required this.consultationId});

  @override
  State<_VoiceRecorder> createState() => _VoiceRecorderState();
}

class _VoiceRecorderState extends State<_VoiceRecorder> with WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  final _clock = Stopwatch();
  Directory? _directory;
  Timer? _timer;
  String? _path;
  String? _messageId;
  String? _error;
  bool _recording = false;
  bool _busy = false;
  bool _attempted = false;
  double? _progress;
  late final String? _uid;

  @override
  void initState() {
    super.initState();
    _uid = FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid;
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _start() async {
    setState(() { _busy = true; _error = null; });
    try {
      await _VoiceNotePlayerState.pauseActive();
      if (!await _recorder.hasPermission()) {
        if (mounted) setState(() => _error = 'Allow microphone access to record a voice note.');
        return;
      }
      final cache = await getTemporaryDirectory();
      _directory ??= await cache.createTemp('docque-recording-');
      if (!mounted) return;
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1),
        path: '${_directory!.path}/note.m4a',
      );
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
        await _recorder.stop();
        return;
      }
      _clock..reset()..start();
      setState(() => _recording = true);
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || !_recording) return;
        if (_clock.elapsed.inSeconds >= 60) { unawaited(_stop()); }
        else { setState(() {}); }
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start the microphone. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (!_recording || _busy) return;
    _timer?.cancel();
    _clock.stop();
    setState(() { _recording = false; _busy = true; });
    try {
      final path = await _recorder.stop();
      if (path == null || _clock.elapsedMilliseconds < 500 || await File(path).length() < 16) {
        if (mounted) setState(() => _error = 'Record for a little longer, then try again.');
      } else if (mounted) {
        setState(() => _path = path);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the recording. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused || state == AppLifecycleState.hidden) && _recording) unawaited(_stop());
  }

  Future<void> _send() async {
    final path = _path;
    final uid = _uid;
    if (path == null || _busy || uid == null) return;
    setState(() { _busy = true; _attempted = true; _error = null; _progress = 0; });
    StreamSubscription<TaskSnapshot>? progress;
    try {
      await _VoiceNotePlayerState.pauseActive();
      if (FirebaseAuth.instanceFor(app: widget.app).currentUser?.uid != uid) {
        throw StateError('Account changed');
      }
      final file = File(path);
      if (await file.length() > _maxVoiceBytes) throw StateError('Recording too large');
      _messageId ??= FirebaseFirestore.instanceFor(app: widget.app).collection('consultations').doc().id;
      final object = FirebaseStorage.instanceFor(app: widget.app)
          .ref('consultationVoice/${widget.consultationId}/$uid/$_messageId');
      var uploaded = false;
      try {
        await object.getMetadata().timeout(const Duration(seconds: 15));
        uploaded = true;
      } on FirebaseException catch (error) {
        if (error.code != 'object-not-found') rethrow;
      }
      if (!uploaded) {
        final task = object.putFile(file, SettableMetadata(contentType: 'audio/mp4', cacheControl: 'private, no-store'));
        progress = task.snapshotEvents.listen((event) {
          if (mounted && event.totalBytes > 0) setState(() => _progress = event.bytesTransferred / event.totalBytes);
        }, onError: (Object _) {});
        try {
          await task.timeout(const Duration(seconds: 45));
        } on TimeoutException {
          await task.cancel();
          rethrow;
        }
      }
      if (mounted) setState(() => _progress = null);
      await FirebaseFunctions.instanceFor(app: widget.app, region: 'asia-south1')
          .httpsCallable('sendConsultationMessage')
          .call({'consultationId': widget.consultationId, 'messageId': _messageId, 'voicePath': object.fullPath})
          .timeout(const Duration(seconds: 25));
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not confirm delivery. Retry this same note or check the chat.');
    } finally {
      await progress?.cancel();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    final directory = _directory;
    unawaited(_recorder.dispose().whenComplete(() async {
      if (directory != null && await directory.exists()) await directory.delete(recursive: true);
    }).catchError((_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final seconds = _clock.elapsed.inSeconds.clamp(0, 60).toInt();
    return PopScope(
      canPop: !_busy && !_recording,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Voice note', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (path == null)
              Text(_recording ? 'Recording · ${_time(Duration(seconds: seconds))} / 1:00' : 'Record up to one minute. Listen before you send.'),
            if (path != null)
              VoiceNotePlayer(key: ValueKey(path), loadPath: () async => path),
            if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!)),
            if (_busy) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator(value: _progress)),
            if (path == null)
              FilledButton.icon(
                onPressed: _busy ? null : _recording ? _stop : _start,
                icon: Icon(_recording ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_recording ? 'Stop recording' : 'Start recording'),
              )
            else
              FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send_rounded), label: Text(_attempted ? 'Retry same note' : 'Send voice note')),
            TextButton(
              onPressed: _busy || _recording ? null : () => Navigator.pop(context),
              child: Text(path == null ? 'Close' : _attempted ? 'Back to chat' : 'Discard recording'),
            ),
          ]),
        ),
      ),
    );
  }
}

String _time(Duration duration) =>
    '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';

class VoiceNotePlayer extends StatefulWidget {
  final Future<String> Function() loadPath;
  final bool temporary;
  const VoiceNotePlayer({super.key, required this.loadPath, this.temporary = false});

  factory VoiceNotePlayer.private({Key? key, required FirebaseApp app, required String path}) {
    return VoiceNotePlayer(key: key, temporary: true, loadPath: () async {
      final data = await FirebaseStorage.instanceFor(app: app).ref(path)
          .getData(_maxVoiceBytes).timeout(const Duration(seconds: 25));
      if (data == null || data.isEmpty) throw StateError('Voice note unavailable');
      final cache = await getTemporaryDirectory();
      final folder = await cache.createTemp('docque-voice-');
      try {
        final file = await File('${folder.path}/note.m4a').writeAsBytes(data);
        return file.path;
      } catch (_) {
        await folder.delete(recursive: true);
        rethrow;
      }
    });
  }

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> with WidgetsBindingObserver, RouteAware {
  static AudioPlayer? _active;
  ModalRoute<dynamic>? _route;
  int _playRequest = 0;

  static Future<void> pauseActive() async {
    try { await _active?.pause(); } catch (_) {}
  }

  void _pause() {
    _playRequest++;
    unawaited(_player.pause().catchError((_) {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      appRouteObserver.unsubscribe(this);
      _route = route;
      if (route != null) appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() => _pause();

  @override
  void didPop() => _pause();
  final AudioPlayer _player = AudioPlayer();
  String? _loadedPath;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _toggle() async {
    if (_loading) return;
    if (_player.playing && _player.processingState != ProcessingState.completed) {
      _pause();
      return;
    }
    final request = ++_playRequest;
    setState(() { _loading = true; _failed = false; });
    try {
      if (_loadedPath == null) {
        final path = await widget.loadPath();
        if (!mounted) {
          if (widget.temporary) await File(path).parent.delete(recursive: true);
          return;
        }
        try {
          _loadedPath = path;
          await _player.setFilePath(path);
        } catch (_) {
          _loadedPath = null;
          final directory = File(path).parent;
          if (widget.temporary && await directory.exists()) await directory.delete(recursive: true);
          rethrow;
        }
      }
      if (!mounted || request != _playRequest || _route?.isCurrent == false) return;
      if (_active != _player) await pauseActive();
      if (!mounted || request != _playRequest || _route?.isCurrent == false) return;
      _active = _player;
      if (_player.processingState == ProcessingState.completed) await _player.seek(Duration.zero);
      if (!mounted || request != _playRequest || _route?.isCurrent == false ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      unawaited(_player.play().catchError((_) { if (mounted) setState(() => _failed = true); }));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appRouteObserver.unsubscribe(this);
    _playRequest++;
    if (_active == _player) _active = null;
    final path = _loadedPath;
    final temporary = widget.temporary;
    unawaited(_player.dispose().whenComplete(() async {
      if (temporary && path != null) await File(path).parent.delete(recursive: true);
    }).catchError((_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 240,
    child: StreamBuilder<PlayerState>(
      stream: _player.playerStateStream,
      builder: (context, state) {
        final playing = state.data?.playing == true && state.data?.processingState != ProcessingState.completed;
        return Row(children: [
          IconButton(
            tooltip: playing ? 'Pause voice note' : 'Play voice note',
            onPressed: _loading ? null : _toggle,
            icon: _loading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(playing ? Icons.pause_circle_filled : Icons.play_circle_fill, size: 34),
          ),
          Expanded(child: StreamBuilder<Duration>(
            stream: _player.positionStream,
            builder: (context, position) {
              final total = _player.duration ?? Duration.zero;
              final elapsed = position.data ?? Duration.zero;
              final fraction = total.inMilliseconds == 0 ? 0.0 : (elapsed.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0).toDouble();
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_failed ? 'Tap to retry' : 'Voice note', style: const TextStyle(fontSize: 13)),
                SizedBox(height: 25, child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  ),
                  child: Slider(
                    value: fraction,
                    semanticFormatterCallback: (value) => _time(Duration(milliseconds: (total.inMilliseconds * value).round())),
                    onChanged: total == Duration.zero ? null : (value) {
                      unawaited(_player.seek(Duration(milliseconds: (total.inMilliseconds * value).round())).catchError((_) {
                        if (mounted) setState(() => _failed = true);
                      }));
                    },
                  ),
                )),
                if (total > Duration.zero) Text('${_time(elapsed)} / ${_time(total)}', style: const TextStyle(fontSize: 11)),
              ]);
            },
          )),
        ]);
      },
    ),
  );
}
