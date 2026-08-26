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

/// Instagram-style bottom nav that tracks the PageView's live scroll
/// position (via [pageController]) so the indicator and icons glide
/// continuously while dragging, instead of snapping only on tap.
class DocQueBottomNavigationBar extends StatelessWidget {
  final PageController pageController;
  final int currentIndex;
  final ValueChanged<int> onTap;

  const DocQueBottomNavigationBar({
    super.key,
    required this.pageController,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final barColor = isDark ? const Color(0xFF15201F) : Colors.white;
    final inactiveColor =
        isDark ? Colors.grey.shade600 : Colors.grey.shade400;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.5)
        : Colors.black.withValues(alpha: 0.08);

    return Container(
      decoration: BoxDecoration(
        color: barColor,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(26),
          topRight: Radius.circular(26),
        ),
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
          height: 64,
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
                  return Stack(
                    children: [
                      // Sliding pill indicator behind the active icon
                      AnimatedPositioned(
                        duration: Duration.zero, // driven by page, not timer
                        left: page * itemWidth,
                        top: 8,
                        width: itemWidth,
                        height: 40,
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _kPrimary.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: List.generate(_kNavItems.length, (index) {
                          final data = _kNavItems[index];
                          // 0 = fully active, 1 = fully inactive, continuous
                          final t = (page - index).abs().clamp(0.0, 1.0);
                          return Expanded(
                            child: _NavButton(
                              icon: data.icon,
                              label: data.label,
                              t: t,
                              inactiveColor: inactiveColor,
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
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final double t; // 0 = active, 1 = inactive, continuous during drag
  final Color inactiveColor;
  final VoidCallback onTap;

  const _NavButton({
    required this.icon,
    required this.label,
    required this.t,
    required this.inactiveColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = Color.lerp(_kPrimary, inactiveColor, t)!;
    final scale = 1.0 - (0.14 * t);
    final labelOpacity = 1.0 - (0.3 * t);
    final underlineWidth = 18.0 * (1.0 - t);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.scale(
            scale: scale,
            child: Icon(icon, color: color, size: 25),
          ),
          const SizedBox(height: 3),
          Opacity(
            opacity: labelOpacity,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: t < 0.5 ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            height: 3,
            width: underlineWidth,
            decoration: BoxDecoration(
              color: _kPrimary,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }
}