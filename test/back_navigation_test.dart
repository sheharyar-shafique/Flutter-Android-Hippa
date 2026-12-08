import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pronote/core/router/back_history.dart';
import 'package:pronote/core/router/back_navigation.dart';

void main() {
  group('BackHistory', () {
    test('returns the page visited before the current one', () {
      final h = BackHistory()
        ..visit('/dashboard')
        ..visit('/notes')
        ..visit('/notes/7');
      expect(h.previousOf('/notes/7'), '/notes');
      expect(h.trail, ['/dashboard', '/notes']);
    });

    test('arriving at a page already in the trail drops what came after it', () {
      final h = BackHistory()
        ..visit('/dashboard')
        ..visit('/notes')
        ..visit('/notes/7')
        ..visit('/notes'); // "Back to Notes" button
      expect(h.trail, ['/dashboard', '/notes']);
      expect(h.previousOf('/notes'), '/dashboard');
    });

    test('ignores the splash screen and repeated visits', () {
      final h = BackHistory()
        ..visit('/splash')
        ..visit('')
        ..visit('/dashboard')
        ..visit('/dashboard');
      expect(h.trail, ['/dashboard']);
    });

    test('has no previous page on a fresh trail, and after clear()', () {
      final h = BackHistory()..visit('/settings');
      expect(h.previousOf('/settings'), isNull);
      h
        ..visit('/dashboard')
        ..visit('/notes')
        ..clear();
      expect(h.previousOf('/notes'), isNull);
    });

    test('keeps a bounded trail', () {
      final h = BackHistory();
      for (var i = 0; i < 100; i++) {
        h.visit('/notes/$i');
      }
      expect(h.trail.length, 30);
      expect(h.trail.last, '/notes/99');
    });
  });

  group('SystemBackScope (Android back button)', () {
    late GoRouter router;
    late int appExits;

    // Mirrors app_router.dart: every page sits inside a SystemBackScope and is
    // reached with go(), which replaces the page rather than stacking it.
    Future<void> pumpApp(WidgetTester tester, {String start = '/dashboard'}) async {
      appExits = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'SystemNavigator.pop') appExits++;
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      GoRoute page(String path) => GoRoute(
            path: path,
            builder: (context, state) => SystemBackScope(
              child: Scaffold(
                appBar: AppBar(title: Text('page ${state.uri}')),
                drawer: const Drawer(child: Text('menu')),
              ),
            ),
          );

      final history = BackHistory();
      router = GoRouter(
        initialLocation: start,
        routes: [
          page('/'),
          page('/dashboard'),
          page('/capture'),
          page('/notes'),
          page('/notes/:id'),
          page('/settings'),
        ],
      );
      addTearDown(attachBackHistory(router, history));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backHistoryProvider.overrideWithValue(history),
            backHomeLocationProvider.overrideWithValue('/dashboard'),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    String location() => router.routerDelegate.currentConfiguration.uri.toString();

    Future<void> go(WidgetTester tester, String to) async {
      router.go(to);
      await tester.pumpAndSettle();
    }

    /// What Android sends when the user presses back or swipes back.
    Future<void> pressBack(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    final android = TargetPlatformVariant.only(TargetPlatform.android);

    testWidgets('returns to the previous page instead of closing the app', (tester) async {
      await pumpApp(tester);
      await go(tester, '/notes');
      await go(tester, '/notes/7');

      await pressBack(tester);
      expect(location(), '/notes');
      expect(appExits, 0);

      await pressBack(tester);
      expect(location(), '/dashboard');
      expect(appExits, 0);
    }, variant: android);

    testWidgets('leaves the app only from the home page', (tester) async {
      await pumpApp(tester);
      await pressBack(tester);
      expect(appExits, 1);
      expect(location(), '/dashboard');
    }, variant: android);

    testWidgets('from a freshly generated note, back returns to Capture', (tester) async {
      await pumpApp(tester);
      await go(tester, '/capture');
      await go(tester, '/notes/42'); // what the capture screen does after saving

      await pressBack(tester);
      expect(location(), '/capture');
      expect(find.text('page /capture'), findsOneWidget);
      expect(appExits, 0);
    }, variant: android);

    testWidgets('a pushed page returns to the page below it', (tester) async {
      await pumpApp(tester);
      await go(tester, '/notes');
      router.push('/notes/3');
      await tester.pumpAndSettle();
      expect(find.text('page /notes/3'), findsOneWidget);

      await pressBack(tester);
      expect(find.text('page /notes/3'), findsNothing);
      expect(find.text('page /notes'), findsOneWidget);
      expect(appExits, 0);
    }, variant: android);

    testWidgets('closes the open navigation drawer first', (tester) async {
      await pumpApp(tester);
      await go(tester, '/notes');
      tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();
      expect(find.text('menu'), findsOneWidget);

      await pressBack(tester);
      expect(find.text('menu'), findsNothing);
      expect(location(), '/notes');
      expect(appExits, 0);
    }, variant: android);

    testWidgets('"Back to Notes" then back does not reopen the note', (tester) async {
      await pumpApp(tester);
      await go(tester, '/notes');
      await go(tester, '/notes/7');
      await go(tester, '/notes'); // in-app "Back to Notes" link

      await pressBack(tester);
      expect(location(), '/dashboard');
    }, variant: android);

    testWidgets('with no previous page, back goes to the home page', (tester) async {
      await pumpApp(tester, start: '/settings');
      await pressBack(tester);
      expect(location(), '/dashboard');
      expect(appExits, 0);
    }, variant: android);
  });
}
