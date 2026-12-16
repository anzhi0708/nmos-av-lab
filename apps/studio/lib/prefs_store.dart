import 'package:shared_preferences/shared_preferences.dart';

import 'package:nmos_core/nmos_core.dart';

/// Persistent UUID storage backed by SharedPreferences.
class PrefsIdentityStore implements IdentityStore {
  PrefsIdentityStore(this.prefs);

  final SharedPreferences prefs;

  @override
  String? read(String key) => prefs.getString(key);

  @override
  Future<void> write(String key, String value) async {
    await prefs.setString(key, value);
  }

  @override
  Future<void> delete(String key) async {
    await prefs.remove(key);
  }
}
