import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';

/// Whether signed-in users may be sent to Stripe checkout from the app.
///
/// OFF by default. Google Play requires Google Play Billing for
/// subscriptions sold inside an app; the only exception is Google's US
/// external-payments program, which must be enrolled in through Play
/// Console first. With this off, users subscribe on pronoteai.com and the
/// app picks up the new plan automatically when it comes back to the
/// foreground (main.dart refreshes /auth/me on resume).
///
/// Turn on only after enrolling:
///   flutter build appbundle --dart-define=ENABLE_EXTERNAL_CHECKOUT=true
const bool kExternalCheckoutEnabled = bool.fromEnvironment('ENABLE_EXTERNAL_CHECKOUT');

/// What the backend returns when we ask it to start a checkout.
/// `url` is what we open in the system browser; `provider` and
/// `sessionId` are returned for later reconciliation.
class CheckoutSession {
  final String url;
  final String provider;
  final String? sessionId;

  CheckoutSession({required this.url, required this.provider, this.sessionId});

  factory CheckoutSession.fromJson(Map<String, dynamic> json) {
    return CheckoutSession(
      url: (json['url'] ?? json['checkoutUrl'] ?? json['approveUrl']) as String,
      provider: (json['provider'] ?? '') as String,
      sessionId: json['sessionId'] as String? ?? json['id'] as String?,
    );
  }
}

final billingApiProvider = Provider<BillingApi>((ref) {
  return BillingApi(ref.watch(apiClientProvider));
});

class BillingApi {
  final Dio _dio;
  BillingApi(this._dio);

  /// Asks the backend to create a Stripe Checkout session for the given plan
  /// and returns the URL we should open in the browser. Stripe is the only
  /// payment provider (PayPal removed per client requirement). The backend
  /// handles all secret keys; the Flutter client never holds them.
  Future<CheckoutSession> startCheckout({required String planId}) async {
    try {
      final res = await _dio.post('/subscriptions/create-checkout', data: {
        'plan': planId,
        'successUrl': 'pronote://checkout-success',
        'cancelUrl': 'pronote://checkout-cancel',
      });
      return CheckoutSession.fromJson(res.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Cancels the user's active subscription at the end of the current period.
  Future<void> cancel() async {
    try {
      await _dio.post('/subscriptions/cancel');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Returns a one-time URL to the Stripe customer portal so the user
  /// can update their card, change plan, download invoices, etc.
  Future<String> portalUrl() async {
    try {
      final res = await _dio.post('/subscriptions/create-portal', data: {
        'returnUrl': 'pronote://portal-return',
      });
      final data = res.data as Map<String, dynamic>;
      return (data['url'] ?? data['portalUrl']) as String;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
