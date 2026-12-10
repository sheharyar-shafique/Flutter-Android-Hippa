import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/admin_screen.dart';
import '../../features/analytics/analytics_screen.dart';
import '../../features/auth/auth_controller.dart';
import '../../features/auth/forgot_password_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/signup_screen.dart';
import '../../features/capture/capture_screen.dart';
import '../../features/dashboard/dashboard_screen.dart';
import '../../features/dictation/dictation_screen.dart';
import '../../features/enterprise/enterprise_screen.dart';
import '../../features/help/help_center_screen.dart';
import '../../features/landing/landing_screen.dart';
import '../../features/legal/delete_account_info_screen.dart';
import '../../features/legal/hipaa_baa_screen.dart';
import '../../features/legal/privacy_screen.dart';
import '../../features/legal/terms_screen.dart';
import '../../features/notes/note_editor_screen.dart';
import '../../features/notes/notes_list_screen.dart';
import '../../features/patients/patient_detail_screen.dart';
import '../../features/patients/patients_list_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/splash/splash_screen.dart';
import '../../features/subscription/plans_screen.dart';
import '../../features/subscription/subscription_locked_screen.dart';
import '../../features/team/team_screen.dart';
import '../../features/text_to_note/text_to_note_screen.dart';
import '../../features/templates/template_editor_screen.dart';
import '../../features/templates/templates_screen.dart';
import '../../features/upload/upload_screen.dart';
import '../platform/store_rules.dart';
import 'back_navigation.dart';

const _kPublicPaths = {
  '/',
  '/login',
  '/signup',
  '/forgot-password',
  '/privacy',
  '/terms',
  '/hipaa-baa',
  '/enterprise',
  '/delete-account',
  '/plans',
};

bool _isPublic(String loc) {
  if (_kPublicPaths.contains(loc)) return true;
  return loc == '/help'; // help center reachable without login too
}

final routerProvider = Provider<GoRouter>((ref) {
  // IMPORTANT: do NOT `ref.watch(authControllerProvider)` here. Watching
  // would rebuild the entire GoRouter every time the auth state changes
  // (e.g. on login), and a fresh GoRouter resets to `initialLocation: '/'`
  // — which is exactly the "logs in then briefly bounces to landing"
  // glitch users hit on the APK.
  //
  // Instead, the router is built ONCE. We hand it a `refreshListenable`
  // that fires whenever auth changes, and the redirect callback reads
  // the latest auth state via `ref.read` each time it runs. Result: same
  // GoRouter instance, fresh auth check on every navigation, no flash
  // back to the landing page.
  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: _AuthListenable(ref),
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      if (auth.initialising) return '/splash';

      final loc = state.matchedLocation;

      // iOS: the landing page (pricing, "start free trial") and the plans
      // page are never shown — see store_rules.dart.
      if (hidePlansAndPricing && (loc == '/' || loc == '/plans')) {
        if (!auth.isAuthenticated) return '/login';
        return auth.subscriptionLocked ? '/subscription-locked' : '/dashboard';
      }
      final isAuthRoute = loc == '/login' || loc == '/signup' || loc == '/forgot-password';
      final isLockedRoute = loc == '/subscription-locked';

      if (auth.isAuthenticated) {
        // Account locked → only the locked screen + sign-out flow are reachable.
        if (auth.subscriptionLocked) {
          if (!isLockedRoute) return '/subscription-locked';
          return null;
        }

        // Already signed in: bounce them out of guest-only routes.
        if (loc == '/splash' || isAuthRoute || isLockedRoute) {
          return '/dashboard';
        }
        // / (landing) is fine — they can browse it logged-in if they want.
        return null;
      }

      // Unauthenticated — block app surfaces, allow public ones.
      if (_isPublic(loc)) return null;
      if (loc == '/splash') return '/';
      return '/login';
    },
    routes: [
      // Public surfaces
      _page('/', (_) => const LandingScreen()),
      _page('/splash', (_) => const SplashScreen()),
      _page('/login', (_) => const LoginScreen()),
      _page('/signup', (_) => const SignupScreen()),
      _page('/forgot-password', (_) => const ForgotPasswordScreen()),
      _page('/subscription-locked', (_) => const SubscriptionLockedScreen()),

      // Legal / info (reachable from landing footer + settings links)
      _page('/privacy', (_) => const PrivacyScreen()),
      _page('/terms', (_) => const TermsScreen()),
      _page('/hipaa-baa', (_) => const HipaaBaaScreen()),
      _page('/delete-account', (_) => const DeleteAccountInfoScreen()),
      _page('/enterprise', (_) => const EnterpriseScreen()),
      _page('/help', (_) => const HelpCenterScreen()),
      _page('/plans', (_) => const PlansScreen()),

      // Authenticated app surfaces
      _page('/dashboard', (_) => const DashboardScreen()),
      _page('/capture', (_) => const CaptureScreen()),
      _page('/dictation', (_) => const DictationScreen()),
      _page('/text-to-note', (_) => const TextToNoteScreen()),
      _page('/upload', (_) => const UploadScreen()),
      _page('/notes', (_) => const NotesListScreen()),
      _page(
        '/notes/:id',
        (state) => NoteEditorScreen(noteId: state.pathParameters['id']!),
      ),
      _page('/patients', (_) => const PatientsListScreen()),
      _page(
        '/patients/:id',
        (state) => PatientDetailScreen(patientId: state.pathParameters['id']!),
      ),
      _page('/templates', (_) => const TemplatesScreen()),
      _page('/templates/new', (_) => const TemplateEditorScreen()),
      _page(
        '/templates/:id/edit',
        (state) => TemplateEditorScreen(templateId: state.pathParameters['id']!),
      ),
      _page('/analytics', (_) => const AnalyticsScreen()),
      _page('/team', (_) => const TeamScreen()),
      _page('/admin', (_) => const AdminScreen()),
      _page('/settings', (_) => const SettingsScreen()),
    ],
    errorBuilder: (context, state) => SystemBackScope(
      child: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Page not found:\n${state.uri}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ),
      ),
    ),
  );

  // Record every page the router shows, so the system back button can return
  // to the previous one (see back_navigation.dart).
  final history = ref.read(backHistoryProvider);
  ref.onDispose(attachBackHistory(router, history));

  // Signing in or out changes which pages are reachable: start a fresh trail.
  ref.listen(authControllerProvider, (previous, next) {
    if (previous?.isAuthenticated != next.isAuthenticated) history.clear();
  });

  return router;
});

/// A page of the app. Every page is wrapped in [SystemBackScope], which has to
/// sit INSIDE the page's own route for the Android back button to reach it.
GoRoute _page(String path, Widget Function(GoRouterState state) build) {
  return GoRoute(
    path: path,
    builder: (context, state) => SystemBackScope(child: build(state)),
  );
}

class _AuthListenable extends ChangeNotifier {
  _AuthListenable(this._ref) {
    _ref.listen(authControllerProvider, (_, __) => notifyListeners());
  }
  final Ref _ref;
}
