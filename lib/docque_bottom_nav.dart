import 'dart:io' show Platform;
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

const _kPrimary = Color(0xFF008B8B);

class _NavItemData {
  final IconData icon;
  final String label;
  const _NavItemData(this.icon, this.label);
}

const List<_NavItemData> _kNavItems = [
  _NavItemData(Icons.home_rounded, 'Home'),
  _NavItemData(Icons.calendar_month_rounded, 'Appointments'),
  _NavItemData(Icons.person_rounded, 'Profile'),
];

bool get _isIOS => !kIsWeb && Platform.isIOS;

/// Bottom nav that tracks the PageView's live scroll position (via
/// [pageController]) so the active color, underline, and pill all glide
/// continuously while dragging, instead of snapping only on tap.
///
/// - On iOS the bar surface uses a frosted "liquid glass" blur (translucent,
///   BackdropFilter), matching Apple's current design language.
/// - On every other platform the bar is a plain flat surface — no blur.
/// - The active tab indicator is a soft pill fading in behind the icon,
///   plus a single underline that slides between tabs.
class DocQueBottomNavigationBar extends StatelessWidget {
  final PageController pageController;
  final int currentIndex;
  final ValueChanged<int> onTap;

  final double topCornerRadius;
  final double minTouchTargetHeight;
  final double barHeight;

  const DocQueBottomNavigationBar({
    super.key,
    required this.pageController,
    required this.currentIndex,
    required this.onTap,
    this.topCornerRadius = 26,
    this.minTouchTargetHeight = 48,
    this.barHeight = 64,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    final inactiveColor =
        isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.5)
        : Colors.black.withValues(alpha: 0.08);

    final radius = BorderRadius.only(
      topLeft: Radius.circular(topCornerRadius),
      topRight: Radius.circular(topCornerRadius),
    );

    Widget bar = Container(
      decoration: BoxDecoration(
        color: _isIOS
            ? (isDark ? const Color(0xFF15201F) : Colors.white)
                .withValues(alpha: isDark ? 0.55 : 0.72)
            : (isDark ? const Color(0xFF121212) : Colors.white),
        border: Border(top: BorderSide(color: borderColor, width: 1)),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: barHeight,
          child: AnimatedBuilder(
            animation: pageController,
            builder: (context, _) {
              double page = currentIndex.toDouble();
              if (pageController.hasClients &&
                  pageController.position.haveDimensions) {
                page = pageController.page ?? page;
              }

              return LayoutBuilder(
                builder: (context, constraints) {
                  final itemWidth = constraints.maxWidth / _kNavItems.length;
                  const underlineWidth = 18.0;

                  return Stack(
                    children: [
                      Positioned(
                        left:
                            page * itemWidth + (itemWidth - underlineWidth) / 2,
                        bottom: 8,
                        width: underlineWidth,
                        height: 2,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: _kPrimary,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      Row(
                        children: List.generate(_kNavItems.length, (index) {
                          final data = _kNavItems[index];
                          final t = (page - index).abs().clamp(0.0, 1.0);
                          return Expanded(
                            child: _NavButton(
                              icon: data.icon,
                              label: data.label,
                              t: t,
                              inactiveColor: inactiveColor,
                              minTouchTargetHeight: minTouchTargetHeight,
                              onTap: () => onTap(index),
                            ),
                          );
                        }),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );

    if (_isIOS) {
      bar = RepaintBoundary(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: bar,
        ),
      );
    }

    return ClipRRect(borderRadius: radius, child: bar);
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final double t; // 0 = active, 1 = inactive, continuous during drag
  final Color inactiveColor;
  final double minTouchTargetHeight;
  final VoidCallback onTap;

  const _NavButton({
    required this.icon,
    required this.label,
    required this.t,
    required this.inactiveColor,
    required this.minTouchTargetHeight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(_kPrimary, inactiveColor, t)!;
    final activeAmount = (1 - t).clamp(0.0, 1.0);

    return Semantics(
      button: true,
      selected: activeAmount > 0.5,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minTouchTargetHeight),
          child: SizedBox.expand(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _kPrimary.withValues(alpha: activeAmount * 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: t < 0.5 ? FontWeight.w600 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}