import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

/// Plays the supplied portrait asset once without cropping or resizing its art.
class LaunchIntro extends StatefulWidget {
  final VoidCallback onFinished;
  const LaunchIntro({super.key, required this.onFinished});
  @override
  State<LaunchIntro> createState() => _LaunchIntroState();
}
class _LaunchIntroState extends State<LaunchIntro> with WidgetsBindingObserver {
  final VideoPlayerController player = VideoPlayerController.asset('assets/videos/splash.mp4');
  Timer? watchdog;
  bool ready = false, finished = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    player.addListener(onVideoChanged);
    watchdog = Timer(const Duration(seconds: 8), complete);
    initialize();
  }
  Future<void> initialize() async {
    try {
      await player.initialize().timeout(const Duration(seconds: 4));
      if (!mounted || finished) return;
      await player.setLooping(false);
      await player.setVolume(0);
      if (!mounted || finished) return;
      setState(() => ready = true);
      await player.play();
      armWatchdog();
    } catch (_) { complete(); }
  }
  void armWatchdog() {
    watchdog?.cancel();
    final remaining = player.value.duration - player.value.position;
    watchdog = Timer((remaining.isNegative ? Duration.zero : remaining) + const Duration(seconds: 3), complete);
  }
  void onVideoChanged() {
    if (!mounted || finished) return;
    final v = player.value;
    if (v.hasError || (v.isInitialized && v.duration > Duration.zero && v.position >= v.duration)) complete();
  }
  void complete() {
    if (finished || !mounted) return;
    finished = true;
    watchdog?.cancel();
    // Keep the last frame visible while the existing login/update checks finish.
    player.pause().catchError((_) {});
    Future.microtask(() { if (mounted) widget.onFinished(); });
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!ready || finished) return;
    if (state == AppLifecycleState.resumed) {
      player.play().catchError((_) => complete());
      armWatchdog();
    } else {
      watchdog?.cancel();
      player.pause().catchError((_) {});
    }
  }
  @override
  void dispose() {
    watchdog?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    player.removeListener(onVideoChanged);
    player.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: const SystemUiOverlayStyle(statusBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light, statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.black, systemNavigationBarIconBrightness: Brightness.light),
    child: Scaffold(backgroundColor: Colors.black,
      body: SafeArea(child: Center(child: ready
        ? AspectRatio(aspectRatio: player.value.aspectRatio, child: VideoPlayer(player))
        : const SizedBox.shrink()))),
  );
}
