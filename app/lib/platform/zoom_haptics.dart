import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('org.rustnote/haptics');

Future<void> vibrateZoomStop() async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    await HapticFeedback.mediumImpact();
    return;
  }
  try {
    await _channel.invokeMethod<void>('zoomStop');
  } on MissingPluginException {
    await HapticFeedback.vibrate();
  } on PlatformException {
    await HapticFeedback.vibrate();
  }
}
