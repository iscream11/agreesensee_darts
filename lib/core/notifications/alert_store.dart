import 'package:shared_preferences/shared_preferences.dart';

/// Remembers, per farmer, which alerts have been read and which have already
/// been pushed to the system tray — so an alert is announced once, and the bell
/// badge counts only what is new.
class AlertStore {
  AlertStore(this._prefs);

  final SharedPreferences _prefs;

  /// Most ids kept per list. Alert ids carry a month or a day in them, so old
  /// ones never come back; dropping the oldest keeps the stored list small.
  static const _cap = 300;

  String _k(String farmerId, String what) => 'agrisense.alerts.$what.$farmerId';

  Set<String> read(String farmerId) =>
      (_prefs.getStringList(_k(farmerId, 'read')) ?? const []).toSet();

  Set<String> notified(String farmerId) =>
      (_prefs.getStringList(_k(farmerId, 'notified')) ?? const []).toSet();

  Future<void> markRead(String farmerId, Iterable<String> ids) =>
      _add(_k(farmerId, 'read'), ids);

  Future<void> markNotified(String farmerId, Iterable<String> ids) =>
      _add(_k(farmerId, 'notified'), ids);

  Future<void> _add(String key, Iterable<String> ids) {
    final list = _prefs.getStringList(key) ?? <String>[];
    for (final id in ids) {
      if (!list.contains(id)) list.add(id);
    }
    final kept = list.length > _cap ? list.sublist(list.length - _cap) : list;
    return _prefs.setStringList(key, kept);
  }

  // ── Settings ───────────────────────────────────────────────────────────────

  bool remindersEnabled(String farmerId) =>
      _prefs.getBool(_k(farmerId, 'enabled')) ?? true;

  Future<void> setRemindersEnabled(String farmerId, bool value) =>
      _prefs.setBool(_k(farmerId, 'enabled'), value);

  /// Whether the phone's permission prompt has been shown to this farmer.
  bool permissionAsked(String farmerId) =>
      _prefs.getBool(_k(farmerId, 'asked')) ?? false;

  Future<void> setPermissionAsked(String farmerId) =>
      _prefs.setBool(_k(farmerId, 'asked'), true);
}
