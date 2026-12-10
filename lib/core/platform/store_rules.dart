import 'package:flutter/foundation.dart';

/// Things the app must do differently on iPhone/iPad to pass App Store review.
/// Kept in one place so each rule and its reason is easy to find.

/// True in the iOS build.
bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

/// App Store Review Guideline 3.1.1 / 3.1.3(f): subscriptions sold in an iOS
/// app must use Apple's in-app purchase, unless the app is a free companion to
/// a paid web tool with NO purchasing and NO calls to action to buy elsewhere.
/// Pronote takes the second route: on iOS there is no pricing, no plans page
/// and no "upgrade" prompt. People subscribe on the website.
bool get hidePlansAndPricing => isIOS;

/// Guideline 4.8: an app that offers a third-party login (Google) must also
/// offer an equivalent privacy-focused option such as Sign in with Apple.
/// Until Sign in with Apple exists on the backend, the iOS build offers
/// email login only.
bool get hideGoogleSignIn => isIOS;
