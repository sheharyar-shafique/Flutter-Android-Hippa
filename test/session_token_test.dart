import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pronote/core/api/api_client.dart';
import 'package:pronote/core/api/session_token.dart';

/// A token shaped like the server's (header.payload.signature); the signature
/// is never checked by the app.
String _token(Map<String, dynamic> payload) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part(payload)}.signature';
}

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

Response<dynamic> _response(int status, Object? data) => Response<dynamic>(
      requestOptions: RequestOptions(path: '/notes'),
      statusCode: status,
      data: data,
    );

void main() {
  final issued = DateTime.utc(2026, 12, 22, 9);
  final token = _token({
    'userId': 'u1',
    'iat': _seconds(issued),
    'exp': _seconds(issued.add(const Duration(hours: 24))),
  });

  group('session token times', () {
    test('reads the issue and expiry times', () {
      expect(tokenIssuedAt(token), issued);
      expect(tokenExpiresAt(token), issued.add(const Duration(hours: 24)));
    });

    test('returns null for something that is not a token', () {
      expect(tokenIssuedAt('not-a-token'), isNull);
      expect(tokenExpiresAt('a.b.c'), isNull);
    });
  });

  group('tokenDueForRenewal', () {
    test('a token issued minutes ago is left alone', () {
      final now = issued.add(const Duration(minutes: 20));
      expect(tokenDueForRenewal(token, now: now), isFalse);
    });

    test('a token more than an hour old is renewed', () {
      final now = issued.add(const Duration(hours: 1));
      expect(tokenDueForRenewal(token, now: now), isTrue);
      final nextMorning = issued.add(const Duration(hours: 23));
      expect(tokenDueForRenewal(token, now: nextMorning), isTrue);
    });

    test('an expired token is not renewed (the server would refuse)', () {
      final now = issued.add(const Duration(hours: 24));
      expect(tokenDueForRenewal(token, now: now), isFalse);
    });

    test('a token of unknown age is renewed', () {
      expect(tokenDueForRenewal('opaque-token', now: issued), isTrue);
    });
  });

  group('isSessionRejection', () {
    test('an expired or missing token ends the session', () {
      expect(isSessionRejection(_response(401, {'error': 'Invalid token'})), isTrue);
      expect(isSessionRejection(_response(401, {'error': 'No token provided'})), isTrue);
    });

    test('a wrong password does not end the session', () {
      expect(
        isSessionRejection(_response(401, {'error': 'Current password is incorrect'})),
        isFalse,
      );
      expect(
        isSessionRejection(_response(401, {'error': 'Invalid email or password'})),
        isFalse,
      );
    });

    test('other responses do not end the session', () {
      expect(isSessionRejection(_response(403, {'error': 'Invalid token'})), isFalse);
      expect(isSessionRejection(_response(401, 'Unauthorized')), isFalse);
      expect(isSessionRejection(null), isFalse);
    });
  });
}
