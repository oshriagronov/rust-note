package org.rustnote.rust_note

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine

@Suppress("UNUSED_PARAMETER")
internal class AppInstaller(activity: Activity) {
    fun register(flutterEngine: FlutterEngine) {}
    fun onResult(requestCode: Int) = false
}
