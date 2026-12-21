import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_motion.dart';
import 'app_theme.dart';

class DocQueBottomNavigationBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final int unreadChatCount;

  const DocQueBottomNavigationBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.unreadChatCount = 0,
  }) : assert(currentIndex >= 0 && currentIndex < 4);

  static const _tabs = [
    ('Home', Icons.home_outlined, Icons.home_rounded),
    ('Chat', Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
    ('Appointments', Icons.calendar_month_outlined, Icons.calendar_month_rounded),
    ('Account', Icons.person_outline_rounded, Icons.person_rounded),
  ];

  void _select(int index) {
    if (index == currentIndex) return;
    HapticFeedback.selectionClick();
    onTap(index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = motionReduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 280);
    final style = theme.textTheme.labelMedium!.copyWith(
      fontSize: 12, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w700,
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: LayoutBuilder(builder: (context, constraints) {
            final width = constraints.maxWidth - 12;
            final scaler = MediaQuery.textScalerOf(context);
            final direction = Directionality.of(context);
            final painter = TextPainter(textDirection: direction, textScaler: scaler);
            // Reserve enough space for the longest label, even before selection.
            final widths = <double>[];
            for (final tab in _tabs) {
              painter.text = TextSpan(text: tab.$1, style: style);
              painter.layout();
              widths.add(math.max(54.0, painter.width.ceilToDouble() + 14));
            }
            painter.dispose();
            final requiredWidth = widths.reduce((a, b) => a + b);
            final large = requiredWidth > width;
            if (!large) {
              final spare = (width - requiredWidth) / 4;
              for (var i = 0; i < widths.length; i++) {
                widths[i] += spare;
              }
            }
            final shape = large
                ? BorderRadius.circular(28)
                : BorderRadius.circular(100);
            final fill = theme.brightness == Brightness.dark
                ? AppColors.brand.withValues(alpha: .24)
                : AppColors.brand.withValues(alpha: .36);
            Widget tab(int i) {
              final selected = currentIndex == i;
              final (title, outline, solid) = _tabs[i];
              final color = selected || i == 1 ? scheme.primary : scheme.onSurfaceVariant;
              final unread = i == 1 && unreadChatCount > 0;
              Widget icon = AnimatedScale(
                scale: selected ? 1.08 : 1,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: Icon(selected ? solid : outline, size: 24, color: color),
              );
              if (unread) {
                icon = Badge(
                  backgroundColor: scheme.primary,
                  textColor: scheme.onPrimary,
                  label: Text(unreadChatCount > 99 ? '99+' : '$unreadChatCount'),
                  child: icon,
                );
              }
              return Semantics(
                button: true,
                selected: selected,
                label: unread ? '$title, $unreadChatCount unread chat updates' : title,
                onTap: () => _select(i),
                excludeSemantics: true,
                child: Material(
                  color: large && selected ? fill : Colors.transparent,
                  borderRadius: BorderRadius.circular(32),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: () => _select(i),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 58),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 3),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            icon,
                            const SizedBox(height: 4),
                            Text(title, textAlign: TextAlign.center, style: style.copyWith(
                              color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            )),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            return DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: shape,
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? .28 : .09),
                    blurRadius: 18, offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                // Large accessibility text can wrap without hiding a destination.
                child: large
                    ? Column(mainAxisSize: MainAxisSize.min, children: [
                        for (final start in [0, 2])
                          Row(children: [Expanded(child: tab(start)), Expanded(child: tab(start + 1))]),
                      ])
                    : Stack(children: [
                        AnimatedPositionedDirectional(
                          key: const ValueKey('docque-nav-pill'),
                          duration: duration,
                          curve: Curves.easeOutCubic,
                          start: widths.take(currentIndex).fold<double>(0, (a, b) => a + b),
                          width: widths[currentIndex],
                          top: 0, bottom: 0,
                          child: IgnorePointer(child: DecoratedBox(
                            decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
                          )),
                        ),
                        Row(children: [
                          for (var i = 0; i < 4; i++)
                            SizedBox(width: widths[i], child: tab(i)),
                        ]),
                      ]),
              ),
            );
          }),
        ),
      ),
    );
  }
}
