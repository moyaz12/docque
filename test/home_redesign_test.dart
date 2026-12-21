import 'package:docqueue/docque_bottom_nav.dart';
import 'package:docqueue/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _home({VoidCallback? onReviewChat}) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: HomeScreen(
    phone: '0000000000',
    reviewMode: true,
    onReviewChat: onReviewChat,
  ),
);

void main() {
  testWidgets('Reduced motion stops the rail without blocking manual swipes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            disableAnimations: true,
          ),
          child: const HomeScreen(phone: '0000000000', reviewMode: true),
        ),
      ),
    );
    final tile = find.text('Dentist');
    final pos = tester.getCenter(tile);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(tile), pos);
    expect(find.text('Pause scrolling'), findsNothing);
    await tester.drag(tile, const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(tile).dx, lessThan(pos.dx));
  });

  testWidgets('Home shows the two actions and the speciality rail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var openedChat = false;
    await tester.pumpWidget(_home(onReviewChat: () => openedChat = true));
    expect(find.text('Chat with a Doctor'), findsOneWidget);
    expect(find.text('Book Clinic Visit'), findsOneWidget);
    expect(find.text('Find doctors by speciality'), findsOneWidget);
    expect(find.text('See All'), findsOneWidget);
    final tile = find.text('Dentist');
    final origin = tester.getCenter(tile).dx;
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.getCenter(tile).dx, lessThan(origin));
    await tester.tap(find.text('Pause scrolling'));
    await tester.pump();
    final stopped = tester.getCenter(tile);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(tile), stopped);
    await tester.drag(tile, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(tile).dx, lessThan(stopped.dx));
    await tester.tap(find.text('Chat with a Doctor'));
    expect(openedChat, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Clinic card opens the existing sample directory', (
    tester,
  ) async {
    await tester.pumpWidget(_home());
    await tester.tap(find.text('Book Clinic Visit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Find a clinic'), findsOneWidget);
    expect(find.text('Sample Clinic'), findsOneWidget);
    await tester.tap(find.text('Book appointment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Sample Clinic'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Speciality filtering uses sample listings without a backend', (
    tester,
  ) async {
    await tester.pumpWidget(_home());
    await tester.ensureVisible(find.text('Dentist'));
    await tester.pump();
    await tester.tap(find.text('Dentist'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('No matching clinics'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Sample Clinic'), findsOneWidget);
  });

  testWidgets('Location selector uses actual available clinic locations', (
    tester,
  ) async {
    await tester.pumpWidget(_home());
    await tester.tap(find.text('All locations'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Sample location'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Sample location'), findsOneWidget);
    await tester.tap(find.text('Book Clinic Visit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Sample Clinic'), findsOneWidget);
  });

  testWidgets('Home supports narrow screens and large accessibility text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.7)),
          child: child!,
        ),
        theme: ThemeData.dark(useMaterial3: true),
        home: const HomeScreen(phone: '0000000000', reviewMode: true),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('See All'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('See All'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Navigation has four tabs and a real-data badge input', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: DocQueBottomNavigationBar(
            currentIndex: 0,
            unreadChatCount: 3,
            onTap: (index) => selected = index,
          ),
        ),
      ),
    );
    for (final name in ['Home', 'Chat', 'Appointments', 'Account']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.byType(Badge), findsWidgets);
    await tester.tap(find.text('Chat'));
    expect(selected, 1);
  });
}
