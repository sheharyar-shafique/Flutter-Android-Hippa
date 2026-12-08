/// Remembers the pages the user visited, so the system back button can return
/// to the previous one.
///
/// Most of the app navigates with `context.go(...)`, which REPLACES the page
/// instead of stacking a new one — so the Navigator itself has nothing to go
/// back to. This trail is what "back" walks instead.
///
/// Plain Dart (no Flutter imports) so it can be unit-tested on its own.
class BackHistory {
  static const int _maxLength = 30;

  final List<String> _trail = <String>[];

  /// The trail, oldest first. Exposed for tests.
  List<String> get trail => List<String>.unmodifiable(_trail);

  /// Record that [location] is now showing.
  ///
  /// Arriving at a page that is already in the trail drops everything after
  /// it (the way a browser's Back does), so the trail can never loop — e.g.
  /// Notes → a note → "Back to Notes" leaves just Notes, not Notes twice.
  void visit(String location) {
    if (location.isEmpty) return;
    // The splash screen is only shown while the session is being restored.
    if (Uri.parse(location).path == '/splash') return;

    final int seenAt = _trail.lastIndexOf(location);
    if (seenAt >= 0) {
      _trail.removeRange(seenAt + 1, _trail.length);
      return;
    }
    _trail.add(location);
    if (_trail.length > _maxLength) _trail.removeAt(0);
  }

  /// The page to return to from [current], or null when there is none.
  ///
  /// Removes [current] from the end of the trail, so after navigating to the
  /// returned page the trail ends at that page.
  String? previousOf(String current) {
    while (_trail.isNotEmpty && _trail.last == current) {
      _trail.removeLast();
    }
    return _trail.isEmpty ? null : _trail.last;
  }

  /// Forget everything — used when the user signs in or out, because the pages
  /// visited before are no longer reachable.
  void clear() => _trail.clear();
}
