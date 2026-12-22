import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/api/api_client.dart';
import '../../core/api/auth_api.dart';
import '../../core/api/session_token.dart';
import '../../core/models/user.dart';

/// Web client ID from the Google Cloud Console — same one the web frontend uses
/// via VITE_GOOGLE_CLIENT_ID. The *server* client ID is needed for the Android
/// SDK to request an idToken that the backend can verify.
const _kGoogleClientId =
    '990890302928-okavabrhnjvkv49028nqk53vsbhbj8si.apps.googleusercontent.com';

/// All app state lives behind this provider so screens can `ref.watch` it
/// and `go_router` redirects can decide where to send the user.
class AuthState {
  final User? user;
  final bool initialising;
  final bool busy;
  final String? error;

  const AuthState({
    this.user,
    this.initialising = true,
    this.busy = false,
    this.error,
  });

  bool get isAuthenticated => user != null;
  bool get subscriptionLocked => user?.isInactive ?? false;

  AuthState copyWith({
    User? user,
    bool? initialising,
    bool? busy,
    String? error,
    bool clearUser = false,
    bool clearError = false,
  }) {
    return AuthState(
      user: clearUser ? null : (user ?? this.user),
      initialising: initialising ?? this.initialising,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(ref);
});

class AuthController extends StateNotifier<AuthState> {
  final Ref _ref;

  /// Renews the session token while the app stays open for a long time
  /// (see [_renewTokenIfDue]).
  Timer? _renewTimer;
  bool _renewing = false;
  bool _restoring = false;

  AuthController(this._ref) : super(const AuthState()) {
    // The server rejected the session token on some request: sign out here
    // too, so the router sends the user to the login page.
    _ref.listen<int>(sessionExpiredProvider, (_, __) => _onSessionExpired());
    _renewTimer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => _renewTokenIfDue(),
    );
    _bootstrap();
  }

  @override
  void dispose() {
    _renewTimer?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await _restoreSession();
    if (mounted && state.initialising) {
      state = state.copyWith(initialising: false);
    }
  }

  /// Signs the user back in from the token saved on the device, if there is
  /// one and the server still accepts it.
  Future<void> _restoreSession() async {
    if (_restoring) return;
    _restoring = true;
    try {
      final storage = _ref.read(secureStorageProvider);
      final token = await storage.read(key: kTokenStorageKey);
      if (token == null || token.isEmpty) return;

      try {
        final user = await _ref.read(authApiProvider).me();
        if (!mounted) return;
        state = state.copyWith(user: user, initialising: false);
        unawaited(_renewTokenIfDue());
      } on ApiException catch (e) {
        // Only forget the token when the server says it is no longer good.
        // With no internet, or during a server restart, keep it: the session
        // is restored the next time the app opens or comes to the foreground.
        // (Deleting it on every failure used to sign people out whenever the
        // app was opened without a connection.)
        if (e.statusCode == 401 || e.statusCode == 404) {
          await storage.delete(key: kTokenStorageKey);
          if (mounted) state = state.copyWith(clearUser: true);
        }
      } catch (_) {
        // Unexpected failure: keep the token and try again later.
      }
    } finally {
      _restoring = false;
    }
  }

  /// Exchanges the session token for a fresh one once it is more than an hour
  /// old. The server's tokens last 24 hours; without this everybody was signed
  /// out one day after signing in. Runs when the app starts, when it returns
  /// to the foreground, and every 30 minutes while it is open.
  Future<void> _renewTokenIfDue() async {
    if (_renewing || state.user == null) return;
    _renewing = true;
    try {
      final storage = _ref.read(secureStorageProvider);
      final token = await storage.read(key: kTokenStorageKey);
      if (token == null || token.isEmpty || !tokenDueForRenewal(token)) return;

      final fresh = await _ref.read(authApiProvider).refreshToken();
      // The user may have signed out while the request was on its way.
      if (!mounted || state.user == null || fresh.isEmpty) return;
      await storage.write(key: kTokenStorageKey, value: fresh);
    } catch (_) {
      // Soft fail: the current token still works; try again next time.
    } finally {
      _renewing = false;
    }
  }

  void _onSessionExpired() {
    if (!mounted || state.user == null) return;
    state = const AuthState(initialising: false);
  }

  Future<bool> login(String email, String password) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final result = await _ref.read(authApiProvider).login(
            email: email,
            password: password,
          );
      await _ref
          .read(secureStorageProvider)
          .write(key: kTokenStorageKey, value: result.token);
      state = state.copyWith(user: result.user, busy: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(busy: false, error: 'Unexpected error: $e');
      return false;
    }
  }

  /// Google Sign-In flow — mirrors the web's `loginWithGoogle(idToken)`.
  /// Uses the native Google Sign-In SDK to get an idToken, then sends it
  /// to the backend `/auth/google` endpoint.
  Future<bool> loginWithGoogle() async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final googleSignIn = GoogleSignIn(
        serverClientId: _kGoogleClientId,
        scopes: ['email', 'profile'],
      );
      final account = await googleSignIn.signIn();
      if (account == null) {
        // User cancelled
        state = state.copyWith(busy: false);
        return false;
      }
      final auth = await account.authentication;
      final idToken = auth.idToken;
      if (idToken == null) {
        state = state.copyWith(
          busy: false,
          error: 'Could not get Google ID token',
        );
        return false;
      }

      final result = await _ref.read(authApiProvider).googleLogin(idToken: idToken);
      await _ref
          .read(secureStorageProvider)
          .write(key: kTokenStorageKey, value: result.token);
      state = state.copyWith(user: result.user, busy: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(busy: false, error: 'Google sign-in failed: $e');
      return false;
    }
  }

  Future<bool> signup({
    required String name,
    required String email,
    required String password,
    String? specialty,
  }) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final result = await _ref.read(authApiProvider).signup(
            name: name,
            email: email,
            password: password,
            specialty: specialty,
          );
      await _ref
          .read(secureStorageProvider)
          .write(key: kTokenStorageKey, value: result.token);
      state = state.copyWith(user: result.user, busy: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(busy: false, error: 'Unexpected error: $e');
      return false;
    }
  }

  Future<bool> forgotPassword(String email) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _ref.read(authApiProvider).forgotPassword(email);
      state = state.copyWith(busy: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, error: e.message);
      return false;
    }
  }

  Future<void> logout() async {
    await _ref.read(authApiProvider).logout();
    await _ref.read(secureStorageProvider).delete(key: kTokenStorageKey);
    state = state.copyWith(clearUser: true);
  }

  /// Pulls /auth/me again so a subscription / role change made on the web
  /// (e.g. the user just paid via Stripe checkout) is reflected here.
  Future<void> refreshUser() async {
    if (state.user == null) {
      // Not signed in on screen, but a saved token may still be good (the app
      // was opened without internet): try to restore the session.
      if (!state.initialising && !state.busy) await _restoreSession();
      return;
    }
    try {
      final user = await _ref.read(authApiProvider).me();
      if (!mounted || state.user == null) return;
      state = state.copyWith(user: user);
    } catch (_) {
      // Soft fail — don't disturb the UI if the refresh fails.
    }
    await _renewTokenIfDue();
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }
}
