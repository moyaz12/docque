import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'app_motion.dart';
import 'app_theme.dart';

class SpecialityRail extends StatefulWidget {
  final List<(String, String, Widget)> items;
  final ValueChanged<String> onSelect;
  const SpecialityRail({
    super.key,
    required this.items,
    required this.onSelect,
  });
  @override
  State<SpecialityRail> createState() => _SpecialityRailState();
}

class _SpecialityRailState extends State<SpecialityRail>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker ticker = createTicker(tick);
  ScrollController? controller;
  double extent = 0;
  Duration? last;
  double wait = 0;
  final fingers = <int>{};
  bool paused = false, reduced = false, resumed = true, visible = true;
  void sync() {
    final run = visible && resumed && !paused && !reduced && fingers.isEmpty;
    if (!run && ticker.isActive) {
      ticker.stop();
      last = null;
    }
    if (run && !ticker.isActive) ticker.start();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced =
        motionReduced(context) || MediaQuery.accessibleNavigationOf(context);
    visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    resumed = state == AppLifecycleState.resumed;
    sync();
  }

  void tick(Duration elapsed) {
    final dt =
        (elapsed - (last ?? elapsed)).inMicroseconds.clamp(0, 50000) / 1000000;
    last = elapsed;
    final c = controller;
    if (c == null || !c.hasClients || !c.position.hasContentDimensions) return;
    if (c.position.isScrollingNotifier.value) {
      wait = 3.5;
      return;
    }
    wait -= dt;
    if (wait > 0 || dt == 0) return;
    final loop = extent * widget.items.length;
    var next = c.offset + dt * 22 * (-wait * 2).clamp(0, 1);
    if (next > loop * 102 || next < loop * 98) next = loop * 100 + next % loop;
    c.jumpTo(next);
  }

  void release(PointerEvent e) {
    fingers.remove(e.pointer);
    wait = 3.5;
    sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ticker.dispose();
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), scheme = t.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    final width = 114.0 * scale.clamp(1, 3);
    final accessible = MediaQuery.accessibleNavigationOf(context);
    if (controller == null || extent != width || accessible != finite) {
      final old = controller;
      extent = width;
      finite = accessible;
      controller = ScrollController(
        keepScrollOffset: false,
        initialScrollOffset: accessible
            ? 0
            : extent * widget.items.length * 100,
      );
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          old.dispose();
        });
      }
    }
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                'Find doctors by speciality',
                style: t.textTheme.titleLarge?.copyWith(fontSize: 20),
              ),
              TextButton(
                onPressed: () => widget.onSelect('All'),
                child: const Text('See All'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Listener(
          onPointerDown: (e) {
            fingers.add(e.pointer);
            sync();
          },
          onPointerUp: release,
          onPointerCancel: release,
          onPointerSignal: (_) => wait = 3.5,
          child: SizedBox(
            height: 92 + 42 * scale,
            child: ListView.builder(
              controller: controller,
              scrollDirection: Axis.horizontal,
              itemExtent: extent,
              itemCount: accessible ? widget.items.length : null,
              addSemanticIndexes: false,
              itemBuilder: (context, i) {
                final (label, filter, icon) =
                    widget.items[i % widget.items.length];
                return Padding(
                  padding: const EdgeInsets.only(right: 10, top: 2, bottom: 4),
                  child: Material(
                    color: scheme.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    child: InkWell(
                      onTap: () => widget.onSelect(filter),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: AppColors.brand.withValues(
                              alpha: .2,
                            ),
                            child: icon,
                          ),
                          const SizedBox(height: 7),
                          SizedBox(
                            height: 40 * scale,
                            child: Center(
                              child: Text(
                                label,
                                textAlign: TextAlign.center,
                                style: t.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  height: 1.16,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!reduced)
          TextButton.icon(
            icon: Icon(
              paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              size: 19,
            ),
            label: Text(paused ? 'Resume scrolling' : 'Pause scrolling'),
            onPressed: () {
              setState(() {
                paused = !paused;
                wait = 0;
              });
              sync();
            },
          ),
      ],
    );
  }

  bool finite = false;
}
