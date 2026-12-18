import 'package:flutter/material.dart';

bool motionReduced(BuildContext context) => MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);

/// Small, one-shot reveal. No timers, looping animation or data mutations.
class MotionEntrance extends StatefulWidget {
  final Widget child;
  final Duration delay;
  const MotionEntrance({super.key, required this.child, this.delay = Duration.zero});
  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}
class _MotionEntranceState extends State<MotionEntrance> with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(vsync: this);
  late Animation<double> progress;
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (motionReduced(context)) { controller.value = 1; started = true; return; }
    if (!started) {
      started = true;
      final delay = widget.delay.inMilliseconds.clamp(0, 120);
      controller.duration = Duration(milliseconds: 280 + delay);
      progress = CurvedAnimation(parent: controller,
        curve: Interval(delay / (280 + delay), 1, curve: Curves.easeOutCubic));
      controller.forward();
    }
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (motionReduced(context)) return widget.child;
    // Reduced motion may have been enabled on the initial frame.
    if (controller.value == 1) return widget.child;
    return AnimatedBuilder(animation: controller, child: widget.child, builder: (_, child) {
      final t = progress.value;
      return Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child));
    });
  }
}

/// Listener observes touches without taking over button gestures or semantics.
class MotionPress extends StatefulWidget {
  final Widget child;
  const MotionPress({super.key, required this.child});
  @override
  State<MotionPress> createState() => _MotionPressState();
}
class _MotionPressState extends State<MotionPress> {
  bool down = false;
  bool get enabled {
    final child = widget.child;
    if (child is ButtonStyleButton) return child.onPressed != null || child.onLongPress != null;
    if (child is IconButton) return child.onPressed != null;
    return true;
  }
  void press(bool value) { if (mounted && down != value) setState(() => down = value); }
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: enabled ? (_) => press(true) : null,
    onPointerUp: (_) => press(false), onPointerCancel: (_) => press(false),
    child: AnimatedScale(scale: down && enabled && !motionReduced(context) ? .98 : 1,
      duration: motionReduced(context) ? Duration.zero : const Duration(milliseconds: 100),
      curve: Curves.easeOutCubic, child: widget.child),
  );
}

/// Keys should identify a status/message, not the whole input form.
class MotionSwap extends StatelessWidget {
  final Widget child;
  const MotionSwap({super.key, required this.child});
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: motionReduced(context) ? Duration.zero : const Duration(milliseconds: 180),
    switchInCurve: Curves.easeOut, switchOutCurve: Curves.easeIn,
    child: child,
  );
}

class DocQuePageTransitions extends PageTransitionsBuilder {
  const DocQuePageTransitions();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context,
      Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (motionReduced(context)) return child;
    final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(opacity: progress, child: SlideTransition(
      position: progress.drive(Tween<Offset>(begin: const Offset(0, .025), end: Offset.zero)), child: child));
  }
}
