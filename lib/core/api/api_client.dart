import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Backend origin — the production AWS backend, same as the website.
///
/// NOTE (Nov 2026): api.pronoteai.com currently points at an AWS load
/// balancer that no longer exists, so the website and this app can't log in
/// until that DNS record / AWS environment is fixed.
///
/// Override at build time without touching code, e.g. to test against the
/// older Render deployment:
///   flutter run --dart-define=API_BASE_URL=https://pronote-ai-medical-scribe.onrender.com/api
const String kApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://api.pronoteai.com/api',
);
const String kTokenStorageKey = 'pronote_auth_token';

/// Goes up by one each time the server rejects the session token. The auth
/// controller listens to it and signs the user out.
final sessionExpiredProvider = StateProvider<int>((ref) => 0);

/// True when the server refused the request because the session token is
/// missing, expired or invalid.
///
/// A 401 alone is not enough: the server also answers 401 for a wrong
/// password (login, change password). Treating those as an expired session
/// used to delete the token of a user who only mistyped their current
/// password.
bool isSessionRejection(Response<dynamic>? response) {
  if (response?.statusCode != 401) return false;
  final data = response?.data;
  final error = data is Map ? data['error'] : null;
  return error == 'Invalid token' || error == 'No token provided';
}

final secureStorageProvider = Provider<FlutterSecureStorage>((ref) {
  return const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
});

final apiClientProvider = Provider<Dio>((ref) {
  final storage = ref.watch(secureStorageProvider);

  final dio = Dio(BaseOptions(
    baseUrl: kApiBaseUrl,
    connectTimeout: const Duration(seconds: 60),
    receiveTimeout: const Duration(seconds: 90),
    sendTimeout: const Duration(seconds: 60),
    contentType: 'application/json',
    responseType: ResponseType.json,
  ));

  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) async {
      final token = await storage.read(key: kTokenStorageKey);
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
      handler.next(options);
    },
    onError: (e, handler) async {
      if (isSessionRejection(e.response)) {
        await storage.delete(key: kTokenStorageKey);
        // Tell the auth controller, so the app goes to the login page
        // instead of staying on a page where every request fails.
        ref.read(sessionExpiredProvider.notifier).state++;
      }
      handler.next(e);
    },
  ));

  return dio;
});

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;

  factory ApiException.fromDio(DioException e) {
    final data = e.response?.data;
    String message;
    if (data is Map && data['message'] is String) {
      message = data['message'] as String;
    } else if (data is Map && data['error'] is String) {
      message = data['error'] as String;
    } else if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      message = 'Connection timed out. Check your internet and try again.';
    } else if (e.type == DioExceptionType.connectionError) {
      message = 'Cannot reach the server. Check your internet.';
    } else {
      message = e.message ?? 'Something went wrong.';
    }
    return ApiException(message, statusCode: e.response?.statusCode);
  }
}
