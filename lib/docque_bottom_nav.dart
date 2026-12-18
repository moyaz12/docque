import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_theme.dart';
import 'app_motion.dart';

/// Framework navigation indicator replaces the per-frame PageController rebuild.
class DocQueBottomNavigationBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final Set<int> dotIndexes;
  const DocQueBottomNavigationBar({super.key, required this.currentIndex,
    required this.onTap, this.dotIndexes = const {}});

  Widget icon(IconData data, int index) => Stack(clipBehavior: Clip.none, children: [
    Icon(data, size: 23),
    if (dotIndexes.contains(index)) const Positioned(right: -3, top: -3,
      child: DecoratedBox(decoration: BoxDecoration(color: AppColors.brand, shape: BoxShape.circle),
        child: SizedBox(width: 6, height: 6))),
  ]);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant))),
      child: NavigationBarTheme(data: NavigationBarThemeData(
        backgroundColor: theme.colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: theme.brightness == Brightness.dark
          ? AppColors.brand.withValues(alpha: .2) : AppColors.tint,
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontSize: 11.5, fontWeight: states.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant)),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant)),
      ), child: NavigationBar(
        height: 64, elevation: 0, selectedIndex: currentIndex,
        animationDuration: motionReduced(context) ? Duration.zero : const Duration(milliseconds: 180),
        onDestinationSelected: (index) {
          if (index == currentIndex) return;
          HapticFeedback.selectionClick();
          onTap(index);
        },
        destinations: [
          NavigationDestination(icon: icon(Icons.home_outlined, 0), selectedIcon: icon(Icons.home_rounded, 0), label: 'Home'),
          NavigationDestination(icon: icon(Icons.calendar_month_outlined, 1), selectedIcon: icon(Icons.calendar_month_rounded, 1), label: 'Appointments'),
          NavigationDestination(icon: icon(Icons.person_outline_rounded, 2), selectedIcon: icon(Icons.person_rounded, 2), label: 'Profile'),
        ],
      )),
    );
  }
}
