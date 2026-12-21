import 'package:docqueue/docque_bottom_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('Pill moves on $platform and respects reduced motion', (tester) async {
      tester.view.physicalSize = const Size(530, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = 0;
      Widget app(bool reduce) => MaterialApp(
        theme: ThemeData(platform: platform),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce, padding: const EdgeInsets.only(bottom: 30)),
          child: StatefulBuilder(builder: (context, update) => Scaffold(
            bottomNavigationBar: DocQueBottomNavigationBar(
              currentIndex: selected,
              onTap: (i) => update(() => selected = i),
            ),
          )),
        ),
      );
      await tester.pumpWidget(app(false));
      final pill = find.byKey(const ValueKey('docque-nav-pill'));
      final home = tester.getCenter(pill).dx;
      expect(find.byType(Badge), findsNothing);
      await tester.tap(find.text('Account'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final during = tester.getCenter(pill).dx;
      await tester.pumpAndSettle();
      expect(during, greaterThan(home));
      expect(during, lessThan(tester.getCenter(pill).dx));
      expect(selected, 3);
      await tester.pumpWidget(app(true));
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedPositionedDirectional>(pill).duration, Duration.zero);
      expect(tester.getCenter(pill).dx, closeTo(home, 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Large text leaves all four buttons usable', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var selected = 0;
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(2)),
      child: Scaffold(bottomNavigationBar: DocQueBottomNavigationBar(
        currentIndex: 0, unreadChatCount: 125, onTap: (i) => selected = i,
      )),
    )));
    expect(find.text('99+'), findsOneWidget);
    await tester.tap(find.text('Appointments'));
    expect(selected, 2);
    expect(tester.takeException(), isNull);
  });
}
