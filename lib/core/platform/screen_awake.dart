import 'package:flutter/services.dart';

/// Keeps the screen on while a visit is being recorded or dictated.
///
/// Why: the app has no foreground service, and Android cuts microphone
/// access for apps that are no longer visible. If the phone auto-locks in
/// the middle of a visit, the recording would silently capture nothing.
/// Holding the screen on keeps the app in the foreground for the whole
/// session, with no extra Play Console declarations.
///
/// Backed by the "pronote/screen" channel: MainActivity.kt on Android
/// (FLAG_KEEP_SCREEN_ON — needs no permission) and AppDelegate.swift on iOS
/// (isIdleTimerDisabled). Where the channel is missing (tests) calls are
/// silently ignored.
class ScreenAwake {
  ScreenAwake._();

  static const MethodChannel _channel = MethodChannel('pronote/screen');
  static bool _on = false;

  static Future<void> set(bool on) async {
    if (_on == on) return;
    _on = on;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', on);
    } on MissingPluginException {
      // No native handler on this platform — nothing to do.
    } on PlatformException {
      // Not fatal: recording still works, the screen may just lock.
    }
  }
}
