import 'package:shared_preferences/shared_preferences.dart';

/// The last searches of one account on this device, newest first.
class SearchHistory {
  static const max = 12;
  SearchHistory(String? userId) : _key = 'searchHistory.${userId ?? ''}';

  final String _key;
  List<String> items = const [];

  Future<void> load() async {
    items = (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];
  }

  /// [replaces] is a half-typed version of [q] that was saved a moment ago.
  Future<void> add(String q, {String? replaces}) {
    final t = q.trim();
    if (t.isEmpty) return Future.value();
    return _set([
      t,
      for (final x in items)
        if (x.toLowerCase() != t.toLowerCase() && x != replaces) x,
    ].take(max).toList());
  }

  Future<void> remove(String q) => _set([for (final x in items) if (x != q) x]);

  Future<void> _set(List<String> v) async {
    items = v;
    await (await SharedPreferences.getInstance()).setStringList(_key, v);
  }
}
