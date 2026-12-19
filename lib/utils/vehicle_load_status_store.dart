import 'package:shared_preferences/shared_preferences.dart';

/// Client-side marker for loads that are not confirmed yet.
///
/// States: `draft` (first load saved, not confirmed) and `pending` (extra
/// stock added after confirmation). A session that is not in the store is
/// confirmed.
///
/// The backend has no such status yet, so the app remembers it locally per
/// session id. Once the backend returns `load_status` itself this store is
/// only a fallback (see BACKEND_CHANGES_VEHICLE_LOADING.md).
class VehicleLoadStatusStore {
  const VehicleLoadStatusStore._();

  static const draft = 'draft';
  static const pending = 'pending';
  static const _key = 'vehicle_load_unconfirmed_sessions';

  /// session id -> `draft` | `pending`.
  static Future<Map<String, String>> unconfirmed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final result = <String, String>{};
      for (final entry in prefs.getStringList(_key) ?? const <String>[]) {
        final index = entry.lastIndexOf('|');
        if (index <= 0) continue;
        result[entry.substring(0, index)] = entry.substring(index + 1);
      }
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  /// Marks [sessionId] as `draft` / `pending`, or confirmed when [state] is null.
  static Future<void> setState(String sessionId, String? state) async {
    final id = sessionId.trim();
    if (id.isEmpty) return;
    try {
      final all = await unconfirmed();
      if (state == null) {
        all.remove(id);
      } else {
        all[id] = state;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _key,
        all.entries.map((e) => '${e.key}|${e.value}').toList(),
      );
    } catch (_) {
      // Non-critical: the status simply falls back to the server value.
    }
  }
}
