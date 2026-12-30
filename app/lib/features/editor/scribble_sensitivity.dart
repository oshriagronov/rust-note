import 'package:shared_preferences/shared_preferences.dart';

enum ScribbleSensitivity {
  low,
  medium,
  high;

  static const _key = 'editor.scribbleSensitivity';
  // A notebook can be opened while the last slider change is still saving.
  static Future<void>? _pending;

  static Future<ScribbleSensitivity> load() async {
    await _pending;
    try {
      final name = await SharedPreferencesAsync().getString(_key);
      return values.firstWhere(
        (value) => value.name == name,
        orElse: () => medium,
      );
    } catch (_) {
      return medium;
    }
  }

  Future<void> save() {
    final write = (_pending ?? Future<void>.value()).then(
      (_) => SharedPreferencesAsync().setString(_key, name),
    );
    final pending = write.catchError((Object _) {});
    _pending = pending;
    return write.whenComplete(() {
      if (identical(_pending, pending)) _pending = null;
    });
  }
}
