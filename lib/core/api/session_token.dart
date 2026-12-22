import 'dart:convert';

/// Reads the issue and expiry times out of the session token (a JWT).
///
/// The token is NOT verified here; only the server can do that. These times
/// are used for one thing: deciding when to ask the server for a fresh token,
/// so that a clinician who uses the app every day is not signed out.
///
/// Background: the server issues tokens that last 24 hours. The app used to
/// keep the first token until it expired, so everybody was signed out one day
/// after signing in, however often they used the app.

/// A token older than this is exchanged for a fresh one the next time the app
/// starts, returns to the foreground, or has been open for a while.
const Duration kTokenRenewAfter = Duration(hours: 1);

Map<String, dynamic>? _payload(String token) {
  final parts = token.split('.');
  if (parts.length != 3) return null;
  try {
    final json = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    final data = jsonDecode(json);
    return data is Map<String, dynamic> ? data : null;
  } catch (_) {
    return null;
  }
}

DateTime? _fromEpochSeconds(Object? value) {
  if (value is! num) return null;
  return DateTime.fromMillisecondsSinceEpoch((value * 1000).round(), isUtc: true);
}

/// When the server issued the token, or null if it cannot be read.
DateTime? tokenIssuedAt(String token) => _fromEpochSeconds(_payload(token)?['iat']);

/// When the token stops working, or null if it cannot be read.
DateTime? tokenExpiresAt(String token) => _fromEpochSeconds(_payload(token)?['exp']);

/// Whether the app should ask the server for a fresh token now.
bool tokenDueForRenewal(String token, {DateTime? now}) {
  final time = now ?? DateTime.now();

  // Already expired: the server would refuse to renew it, so do not ask.
  final expires = tokenExpiresAt(token);
  if (expires != null && !time.isBefore(expires)) return false;

  // Age unknown (unexpected token format): renew, to stay on the safe side.
  final issued = tokenIssuedAt(token);
  if (issued == null) return true;

  return time.difference(issued) >= kTokenRenewAfter;
}
