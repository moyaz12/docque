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
import 'app_theme.dart';

const _maxVoiceBytes = 4 * 1024 * 1024;

enum _Hold { recording, cancelled, released }

class VoiceNoteButton extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  final bool enabled;
  const VoiceNoteButton({super.key,required this.app,required this.consultationId,required this.enabled});
  @override
  State<VoiceNoteButton> createState() => _VoiceNoteButtonState();
}

class _VoiceNoteButtonState extends State<VoiceNoteButton> {
  final _overlay = OverlayPortalController();
  final _hold = ValueNotifier<_Hold>(_Hold.released);
  bool _manual = false;
  void _show(bool manual) {
    if (_overlay.isShowing || !widget.enabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _manual = manual;
    _hold.value = manual ? _Hold.released : _Hold.recording;
    _overlay.show();
    setState(() {});
  }
  void _close() {
    if (!mounted) return;
    _overlay.hide();
    setState(() {});
  }
  void _finish(_Hold result) {
    if (_hold.value == _Hold.recording) _hold.value = result;
  }
  @override
  void dispose() { _hold.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _overlay,
    overlayChildBuilder: (context) => Positioned.fill(child: Stack(children: [
      const ModalBarrier(dismissible: false, color: Colors.black38),
      Align(alignment: Alignment.bottomCenter,child: Material(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: _VoiceRecorder(app:widget.app,consultationId:widget.consultationId,
          hold:_manual ? null : _hold,close:_close),
      )),
    ])),
    child: PopScope(canPop: !_overlay.isShowing, child: GestureDetector(
      onLongPressStart: widget.enabled ? (_) => _show(false) : null,
      onLongPressMoveUpdate: (details) {
        if (details.offsetFromOrigin.dx < -72) _finish(_Hold.cancelled);
      },
      onLongPressEnd: (_) => _finish(_Hold.released),
      onLongPressCancel: () => _finish(_Hold.cancelled),
      child: IconButton.filled(
        style:IconButton.styleFrom(backgroundColor:AppColors.brand,foregroundColor:AppColors.ink,minimumSize:const Size.square(48)),
        tooltip: 'Hold to record or tap for voice controls',
        icon: const Icon(Icons.mic_rounded),
        onPressed: widget.enabled ? () => _show(true) : null,
      ),
    )),
  );
}

class _VoiceRecorder extends StatefulWidget {
  final FirebaseApp app;
  final String consultationId;
  final ValueNotifier<_Hold>? hold;
  final VoidCallback close;
  const _VoiceRecorder({required this.app, required this.consultationId, required this.hold,required this.close});

  @override
  State<_VoiceRecorder> createState() => _VoiceRecorderState();
}

class _VoiceRecorderState extends State<_VoiceRecorder> with WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  final _clock = Stopwatch();
  final _levels=<int>[];
  StreamSubscription<Amplitude>? _amplitude;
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
    widget.hold?.addListener(_held);
    if(widget.hold!=null) WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.hold!.value == _Hold.recording) { _start(); } else { widget.close(); }
    });
  }

  bool _firstHold = true;
  void _held() {
    if(!mounted || _busy || !_firstHold) return;
    if(widget.hold?.value == _Hold.cancelled) {
      _firstHold=false;
      _timer?.cancel();
      if(_recording) unawaited(_recorder.cancel().catchError((_) {}));
      widget.close();
    } else if(widget.hold?.value == _Hold.released) {
      _firstHold=false;
      if(_recording) unawaited(_stop());
    }
  }

  Future<void> _start() async {
    if(widget.hold == null || widget.hold!.value != _Hold.recording) _firstHold=false;
    setState(() { _busy = true; _error = null; });
    try {
      await _VoiceNotePlayerState.pauseActive();
      if (!await _recorder.hasPermission()) {
        if (mounted) setState(() => _error = 'Allow microphone access to record a voice note.');
        return;
      }
      if(!mounted || (_firstHold && widget.hold?.value != _Hold.recording)) return;
      final cache = await getTemporaryDirectory();
      _directory ??= await cache.createTemp('docque-recording-');
      if (!mounted || (_firstHold && widget.hold?.value != _Hold.recording)) return;
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1),
        path: '${_directory!.path}/note.m4a',
      );
      if (!mounted) return;
      if ((_firstHold && widget.hold?.value != _Hold.recording) ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
        await _recorder.stop();
        return;
      }
      _clock..reset()..start();
      _levels.clear();
      try {
        _amplitude=_recorder.onAmplitudeChanged(const Duration(milliseconds:200)).listen((a){
          if(_clock.isRunning&&a.current.isFinite&&_levels.length<300){
            _levels.add(((a.current+60)*100/60).clamp(0,100).round());
          }
        },onError:(Object _){});
      } catch (_) { /* A recorder without level data still supports audio. */ }
      setState(() => _recording = true);
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || !_recording) return;
        if (_clock.elapsed.inSeconds >= 60) { unawaited(_stop()); }
        else { setState(() {}); }
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start the microphone. Try again.');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _held();
      }
    }
  }

  Future<void> _stop() async {
    if (!_recording || _busy) return;
    _timer?.cancel();
    _clock.stop();
    _amplitude?.cancel();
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
          .call({'consultationId': widget.consultationId, 'messageId': _messageId, 'voicePath': object.fullPath,if(_levels.isNotEmpty)'voiceLevels':_levels})
          .timeout(const Duration(seconds: 25));
      if (mounted) widget.close();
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
    _amplitude?.cancel();
    widget.hold?.removeListener(_held);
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
      canPop: false,
      onPopInvokedWithResult: (popped, _) { if (!popped && !_busy && !_recording) widget.close(); },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_firstHold && widget.hold != null)
              const Text('← Slide left to cancel · Release to review'),
            Text('Voice note', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (path == null)
              Text(_recording ? 'Recording · ${_time(Duration(seconds: seconds))} / 1:00' : 'Record up to one minute. Listen before you send.'),
            if (path != null)
              VoiceNotePlayer(key: ValueKey(path),levels:List.of(_levels), loadPath: () async => path),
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
              onPressed: _busy || _recording ? null : widget.close,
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
  final List<int> levels;
  const VoiceNotePlayer({super.key, required this.loadPath, this.levels=const [],this.temporary = false});

  factory VoiceNotePlayer.private({Key? key, required FirebaseApp app, required String path,List<int> levels=const []}) {
    return VoiceNotePlayer(key: key, levels:levels,temporary: true, loadPath: () async {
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
                SizedBox(height: 44, child: Stack(alignment:Alignment.center,children:[
                  if(widget.levels.isNotEmpty) Positioned.fill(child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:CustomPaint(painter:_Levels(widget.levels,fraction,DefaultTextStyle.of(context).style.color??Theme.of(context).colorScheme.onSurface)))),
                  SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: widget.levels.isEmpty?3:0, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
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
                )])),
                if (total > Duration.zero) Text('${_time(elapsed)} / ${_time(total)}', style: const TextStyle(fontSize: 11)),
              ]);
            },
          )),
          if(_player.duration!=null)TextButton(
            style:TextButton.styleFrom(minimumSize:const Size(48,48),padding:EdgeInsets.zero,foregroundColor:DefaultTextStyle.of(context).style.color),
            onPressed:()async{
              try{await _player.setSpeed(_player.speed==1?1.5:_player.speed==1.5?2:1);
              if(mounted)setState((){});}catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Speed unavailable')));}
            },child:Text('${_player.speed.toString().replaceFirst(RegExp(r"\.0$"),"")}×')),
        ]);
      },
    ),
  );
}

class _Levels extends CustomPainter {
  final List<int> levels;
  final double progress;
  final Color color;
  _Levels(this.levels,this.progress,this.color);
  @override
  void paint(Canvas canvas,Size size){
    final count=(size.width/4).floor().clamp(1,levels.length);
    final pen=Paint()..strokeCap=StrokeCap.round..strokeWidth=2.5;
    for(var i=0;i<count;i++){
      final begin=i*levels.length~/count,end=(i+1)*levels.length~/count;
      var peak=0;
      for(var j=begin;j<end;j++){if(levels[j]>peak)peak=levels[j];}
      final x=(i+.5)*size.width/count,h=2+peak.clamp(0,100)*.12;
      pen.color=color.withValues(alpha:i/count<progress?1:.42);
      canvas.drawLine(Offset(x,size.height/2-h),Offset(x,size.height/2+h),pen);
    }
  }
  @override
  bool shouldRepaint(_Levels old)=>old.progress!=progress||old.levels!=levels||old.color!=color;
}
