import 'package:flutter/material.dart';
import 'home_screen.dart';
import 'history_screen.dart';
import 'profile_screen.dart';
import 'docque_bottom_nav.dart';

/// Primary navigation shell for logged-in users.
///
/// Replaces the old hamburger-drawer HomeScreen entry point. Hosts Home,
/// Appointments (upcoming + history) and Profile (with Settings) as
/// swipeable pages synced to [DocQueBottomNavigationBar], preserving each
/// page's state via [AutomaticKeepAliveClientMixin] so screens aren't
/// reloaded/reinitialized on every tab switch.
class MainNavigationScreen extends StatefulWidget {
  final String phone;
  const MainNavigationScreen({super.key, required this.phone});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  late final PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: 0);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _onNavTap(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOutCubic,
    );
  }

  void _onPageChanged(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: _onPageChanged,
        physics: const BouncingScrollPhysics(),
        children: [
          _KeepAlivePage(
            child: HomeScreen(
              phone: widget.phone,
              onProfileTap: () => _onNavTap(2),
            ),
          ),
          _KeepAlivePage(
            child: HistoryScreen(
              phone: widget.phone,
              embedded: true,
            ),
          ),
          _KeepAlivePage(
            child: ProfileScreen(
              phone: widget.phone,
              embedded: true,
            ),
          ),
        ],
      ),
      bottomNavigationBar: DocQueBottomNavigationBar(
  pageController: _pageController,
  currentIndex: _currentIndex,
  onTap: _onNavTap,
),
    );
  }
}

/// Keeps a tab's widget subtree alive when it scrolls off-screen in the
/// PageView, so scroll position, loaded data, and search text are not
/// lost when switching tabs.
class _KeepAlivePage extends StatefulWidget {
  final Widget child;
  const _KeepAlivePage({required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}