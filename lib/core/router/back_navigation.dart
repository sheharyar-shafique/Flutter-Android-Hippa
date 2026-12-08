import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/auth_controller.dart';
import 'back_history.dart';

/// Pages where the system back button leaves the app: the two home pages, plus
/// the screens a user cannot navigate away from.
const Set<String> kBackExitPaths = <String>{
  '/',
  '/dashboard',
  '/subscription-locked',
  '/splash',
};

/// The trail of visited pages that "back" walks. One per app.
final backHistoryProvider = Provider<BackHistory>((ref) => BackHistory());

/// Where "back" lands when there is no previous page to return to.
final backHomeLocationProvider = Provider<String>((ref) {
  return ref.watch(authControllerProvider).isAuthenticated ? '/dashboard' : '/';
});

/// Keep [history] in step with [router]: every page the router shows is
/// recorded. Returns a function that stops recording.
VoidCallback attachBackHistory(GoRouter router, BackHistory history) {
  void record() {
    history.visit(router.routerDelegate.currentConfiguration.uri.toString());
  }

  router.routerDelegate.addListener(record);
  return () => router.routerDelegate.removeListener(record);
}

/// Makes the Android back button / back gesture behave on the page it wraps.
///
/// It MUST be inside the page's own route (see `_page` in app_router.dart).
/// An earlier version wrapped the whole app from `MaterialApp.builder`, which
/// is above the Navigator: a [PopScope] there is attached to no route, so it
/// was never consulted and every back press simply closed the app.
///
/// On back, in this order:
///   1. close anything open on the page itself (the navigation drawer);
///   2. if this page was pushed on top of another, return to that one;
///   3. on a home page, leave the app;
///   4. otherwise return to the page the user came from;
///   5. if there is none, go to the home page.
class SystemBackScope extends ConsumerWidget {
  const SystemBackScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // iOS has no system back button, and blocking pops there would disable
    // the swipe-back gesture on pushed pages.
    if (defaultTargetPlatform != TargetPlatform.android) return child;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack(context, ref);
      },
      child: child,
    );
  }

  void _handleBack(BuildContext context, WidgetRef ref) {
    // 1. Something open on this page itself (the navigation drawer).
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && route.willHandlePopInternally) {
      Navigator.of(context).pop();
      return;
    }

    final GoRouter router = GoRouter.of(context);

    // 2. A page that was pushed on top of another one.
    if (router.canPop()) {
      router.pop();
      return;
    }

    final Uri here = router.routerDelegate.currentConfiguration.uri;

    // 3. Home pages: leave the app.
    if (kBackExitPaths.contains(here.path)) {
      SystemNavigator.pop();
      return;
    }

    // 4. The page the user came from.
    final String? previous =
        ref.read(backHistoryProvider).previousOf(here.toString());
    if (previous != null) {
      router.go(previous);
      return;
    }

    // 5. Nothing to return to.
    router.go(ref.read(backHomeLocationProvider));
  }
}
