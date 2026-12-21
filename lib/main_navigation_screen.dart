import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'consultation_screens.dart';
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
  late final Stream<User?> _authChanges = FirebaseAuth.instance.authStateChanges();
  late final AnimationController _settle;
  late final Animation<double> _opacity = _settle.drive(
    Tween<double>(begin: .94, end: 1).chain(CurveTween(curve: Curves.easeOut)));

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 140), value: 1);
    _pages = List<Widget?>.filled(4, null);
    _pages[0] = HomeScreen(key: const PageStorageKey('home'), phone: widget.phone);
  }

  void _onNavTap(int index) {
    if (index == _currentIndex || index < 0 || index >= _pages.length) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _pages[index] ??= switch (index) {
      1 => const ConsultationHub(key: PageStorageKey('chat'), embedded: true),
      2 => HistoryScreen(key: const PageStorageKey('appointments'), phone: widget.phone, embedded: true),
      _ => ProfileScreen(key: const PageStorageKey('profile'), phone: widget.phone, embedded: true),
    };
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
      bottomNavigationBar: StreamBuilder<User?>(
        stream: _authChanges,
        initialData: FirebaseAuth.instance.currentUser,
        builder: (context, snapshot) {
          final uid = snapshot.data?.uid;
          if (uid == null || snapshot.hasError) {
            return DocQueBottomNavigationBar(currentIndex: _currentIndex, onTap: _onNavTap);
          }
          return _PatientUnreadNavigation(
            key: ValueKey(uid), uid: uid, index: _currentIndex, onTap: _onNavTap);
        },
      ),
    );
  }
}

/// Use exactly the existing patient's authorized inbox query. Never expose a
/// clinician's or another patient's counters and never synthesize badge data.
class _PatientUnreadNavigation extends StatefulWidget {
  final String uid;
  final int index;
  final ValueChanged<int> onTap;
  const _PatientUnreadNavigation({super.key, required this.uid,
    required this.index, required this.onTap});

  @override
  State<_PatientUnreadNavigation> createState() => _PatientUnreadNavigationState();
}

class _PatientUnreadNavigationState extends State<_PatientUnreadNavigation> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _inbox =
    FirebaseFirestore.instance.collection('consultations')
      .where('patientUid', isEqualTo: widget.uid)
      .orderBy('updatedAt', descending: true).limit(100).snapshots();

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: _inbox,
    builder: (context, snapshot) {
      int unread = 0;
      if (!snapshot.hasError && FirebaseAuth.instance.currentUser?.uid == widget.uid) {
        for (final doc in snapshot.data?.docs ?? <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final count = doc.data()['patientUnread'];
          if (count is num && count > 0) unread += count.toInt();
        }
      }
      return DocQueBottomNavigationBar(
        currentIndex: widget.index, onTap: widget.onTap, unreadChatCount: unread);
    },
  );
}
