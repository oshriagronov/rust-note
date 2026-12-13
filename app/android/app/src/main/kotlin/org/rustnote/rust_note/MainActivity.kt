package org.rustnote.rust_note

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/document")
            .setMethodCallHandler { call, result ->
                if (call.method != "renderPdf") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val source = call.argument<String>("source")
                val directory = call.argument<String>("directory")
                val remaining = call.argument<Int>("remaining")
                if (source == null || directory == null || remaining == null) {
                    result.error("invalid_pdf", null, null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        result.success(renderPdf(File(source), File(directory), remaining))
                    } catch (error: Exception) {
                        result.error("invalid_pdf", error.message, null)
                    }
                }.start()
            }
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
                    val paths = call.argument<List<String>>("paths") ?: listOf(path)
                    val uris = paths.mapTo(ArrayList()) {
                        FileProvider.getUriForFile(this, "$packageName.shares", File(it))
                    }
                    val send = Intent(if (uris.size > 1) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND).apply {
                        type = mimeType
                        if (uris.size > 1) putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                        else putExtra(Intent.EXTRA_STREAM, uris.first())
                        clipData = ClipData.newRawUri(File(path).name, uris.first()).apply {
                            uris.drop(1).forEach { addItem(ClipData.Item(it)) }
                        }
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(send, null))
                    result.success(null)
                } catch (error: Exception) {
                    result.error("share_failed", error.message, null)
                }
            }
    }

    private fun renderPdf(source: File, directory: File, remaining: Int): Int {
        ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
            PdfRenderer(descriptor).use { pdf ->
                require(pdf.pageCount in 1..remaining)
                for (i in 0 until pdf.pageCount) {
                    pdf.openPage(i).use { page ->
                        val scale = 1600.0 / maxOf(page.width, page.height)
                        val bitmap = Bitmap.createBitmap(
                            (page.width * scale).toInt(), (page.height * scale).toInt(),
                            Bitmap.Config.ARGB_8888
                        )
                        try {
                            bitmap.eraseColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            File(directory, "$i.png").outputStream().use {
                                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                            }
                        } finally {
                            bitmap.recycle()
                        }
                    }
                }
                return pdf.pageCount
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
