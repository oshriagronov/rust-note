import 'package:flutter_rust_bridge/flutter_rust_bridge.dart'
    show AnyhowException;

/// Text for a failed page action, without the bridge's exception name.
String pageErrorText(
  Object error,
  String Function(String english, String hebrew) label,
) {
  if (error is! AnyhowException) return error.toString();
  // Matches StoreError::PageLimit in Rust.
  const limit = 'A notebook can hold up to 256 pages.';
  return error.message == limit
      ? label(limit, 'מחברת יכולה להכיל עד 256 עמודים.')
      : error.message;
}
