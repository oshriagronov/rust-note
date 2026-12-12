package org.rustnote.rust_note

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.DocumentsContract
import android.view.MotionEvent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

private const val SAVE_BACKUP_REQUEST = 3407

class MainActivity : FlutterActivity() {
    private var pendingBackup: Pair<File, MethodChannel.Result>? = null

    private var stylus: MethodChannel? = null

    // Flutter forwards the button mask on contact but skips standalone presses.
    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if ((event.actionMasked == MotionEvent.ACTION_BUTTON_PRESS ||
                event.actionMasked == MotionEvent.ACTION_BUTTON_RELEASE) &&
            event.actionButton == MotionEvent.BUTTON_STYLUS_PRIMARY
        ) {
            stylus?.invokeMethod("barrel", event.actionMasked == MotionEvent.ACTION_BUTTON_PRESS)
        }
        return super.dispatchGenericMotionEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        stylus = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/stylus")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/haptics")
            .setMethodCallHandler { call, result ->
                if (call.method != "zoomStop") {
                    result.notImplemented()
                } else {
                    try {
                        vibrateZoomStop()
                        result.success(null)
                    } catch (error: SecurityException) {
                        result.error("vibration_denied", error.message, null)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/file_share")
            .setMethodCallHandler { call, result ->
                if (call.method == "saveBackup") {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("save_failed", null, null)
                    } else {
                        chooseBackupDestination(File(path), result)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "shareFile") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val mimeType = call.argument<String>("mimeType")
                if (path == null || mimeType == null) {
                    result.error("share_failed", null, null)
                    return@setMethodCallHandler
                }
                try {
                    val uri = FileProvider.getUriForFile(this, "$packageName.shares", File(path))
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = mimeType
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = ClipData.newRawUri(File(path).name, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(send, null))
                    result.success(null)
                } catch (error: Exception) {
                    result.error("share_failed", error.message, null)
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun vibrateZoomStop() {
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            getSystemService(Vibrator::class.java)
        } ?: return
        if (!vibrator.hasVibrator()) return

        // Classify this as touch feedback so Android applies the user's haptic settings.
        val durationMs = 32L
        if (Build.VERSION.SDK_INT >= 33) {
            vibrator.vibrate(
                VibrationEffect.createOneShot(durationMs, VibrationEffect.DEFAULT_AMPLITUDE),
                VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH),
            )
        } else {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .build()
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(
                    VibrationEffect.createOneShot(durationMs, VibrationEffect.DEFAULT_AMPLITUDE),
                    attributes,
                )
            } else {
                vibrator.vibrate(durationMs, attributes)
            }
        }
    }

    private fun chooseBackupDestination(source: File, result: MethodChannel.Result) {
        if (pendingBackup != null) {
            result.error("save_failed", "A backup save is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, source.name)
        }
        pendingBackup = source to result
        try {
            startActivityForResult(intent, SAVE_BACKUP_REQUEST)
        } catch (error: Exception) {
            pendingBackup = null
            result.error("save_failed", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_BACKUP_REQUEST) return
        val (source, result) = pendingBackup ?: return
        pendingBackup = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }
        val destination = data?.data
        if (destination == null) {
            result.error("save_failed", "The file picker did not return a destination.", null)
            return
        }
        Thread {
            try {
                val stream = contentResolver.openOutputStream(destination)
                    ?: throw IOException("The selected location could not be opened.")
                stream.use { output -> source.inputStream().use { it.copyTo(output) } }
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                // The picker creates a new document. Remove an incomplete copy if supported.
                try {
                    DocumentsContract.deleteDocument(contentResolver, destination)
                } catch (_: Exception) {
                    // Providers can decline deletion.
                }
                runOnUiThread { result.error("save_failed", error.message, null) }
            }
        }.start()
    }
}
