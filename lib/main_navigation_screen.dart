import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'home_screen.dart';
import 'history_screen.dart';
import 'profile_screen.dart';
import 'docque_bottom_nav.dart';

/// Tabs stay mounted. Switching never animates across an intermediate page.
class MainNavigationScreen extends StatefulWidget {
  final String phone;
  const MainNavigationScreen({super.key, required this.phone});
  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen>
    with SingleTickerProviderStateMixin {
  int _currentIndex = 0;
  late final List<Widget?> _pages;
  late final AnimationController _settle;
  late final Animation<double> _opacity = _settle.drive(
    Tween<double>(begin: .94, end: 1).chain(CurveTween(curve: Curves.easeOut)));

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 140), value: 1);
    _pages = List<Widget?>.filled(3, null);
    _pages[0] = HomeScreen(key: const PageStorageKey('home'), phone: widget.phone, onProfileTap: () => _onNavTap(2));
  }

  void _onNavTap(int index) {
    if (index == _currentIndex || index < 0 || index >= _pages.length) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _pages[index] ??= index == 1
      ? HistoryScreen(key: const PageStorageKey('appointments'), phone: widget.phone, embedded: true)
      : ProfileScreen(key: const PageStorageKey('profile'), phone: widget.phone, embedded: true);
    setState(() => _currentIndex = index);
    if (motionReduced(context)) { _settle.value = 1; }
    else { _settle.forward(from: 0); }
  }

  @override
  void dispose() { _settle.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final reduced = motionReduced(context);
    return Scaffold(
      body: GestureDetector(
        // Preserve horizontal fling navigation while leaving horizontal child
        // controls (such as specialty filters) to their own gesture recognizers.
        onHorizontalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity.abs() > 250) _onNavTap(_currentIndex + (velocity < 0 ? 1 : -1));
        },
        child: FadeTransition(opacity: reduced ? const AlwaysStoppedAnimation<double>(1) : _opacity,
          child: IndexedStack(index: _currentIndex, children: [
            for (var i = 0; i < _pages.length; i++)
              TickerMode(enabled: i == _currentIndex,
                child: ExcludeFocus(excluding: i != _currentIndex,
                  child: RepaintBoundary(child: _pages[i] ?? const SizedBox.shrink()))),
          ])),
      ),
      bottomNavigationBar: DocQueBottomNavigationBar(currentIndex: _currentIndex, onTap: _onNavTap),
    );
  }
}
