package org.rustnote.rust_note

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.View
import android.os.ParcelFileDescriptor
import android.media.AudioAttributes
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.DocumentsContract
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ViewConfiguration
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.roundToInt

private const val RESTORE_BACKUP_REQUEST = 3409
private const val SAVE_BACKUP_REQUEST = 3407

class MainActivity : FlutterActivity() {
    private val installer = AppInstaller(this)
    private var pendingRestore: Pair<File, MethodChannel.Result>? = null
    private var pendingBackup: Pair<File, MethodChannel.Result>? = null

    private val incoming = ArrayDeque<Pair<Uri, String>>()
    private lateinit var inbox: MethodChannel

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            receive(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    @Suppress("DEPRECATION")
    private fun receive(intent: Intent) {
        val uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            else -> null
        } ?: return
        if (uri.scheme != "content") return
        val extension = when (intent.type) {
            "application/pdf" -> "pdf"
            "application/vnd.openxmlformats-officedocument.presentationml.presentation" -> "pptx"
            else -> return
        }
        incoming.addLast(uri to extension)
        inbox.invokeMethod("available", null)
    }

    private fun takeDocument(directory: File, result: MethodChannel.Result) {
        val (uri, ext) = incoming.removeFirstOrNull() ?: return result.success(null)
        Thread {
            try {
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                    null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
                val file = File(directory, "source.$ext")
                contentResolver.openInputStream(uri)!!.use { input ->
                    file.outputStream().use { output ->
                        val buffer = ByteArray(65536)
                        var total = 0L
                        while (true) {
                            val size = input.read(buffer)
                            if (size < 0) break
                            total += size
                            require(total <= 64L * 1024 * 1024)
                            output.write(buffer, 0, size)
                        }
                    }
                }
                result.success(mapOf("path" to file.path, "name" to (name ?: file.name)))
            } catch (error: Exception) {
                result.error("open_failed", error.message, null)
            }
        }.start()
    }

    private var stylus: MethodChannel? = null
    private var redmiButtonDevice: Int? = null

    // Redmi Pad 2 Pro reports a lower pen button tap as Page Down with
    // no stylus button mask. Match the measured device and scan code so
    // keyboards, the upper pen button and Samsung barrel events stay independent.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode != KeyEvent.KEYCODE_PAGE_DOWN || event.scanCode != 109) {
            return super.dispatchKeyEvent(event)
        }
        val device = event.device
        if (device == null || device.vendorId != 34 || device.productId != 20099) {
            return super.dispatchKeyEvent(event)
        }
        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                redmiButtonDevice = if (event.repeatCount == 0) event.deviceId else null
            }
            KeyEvent.ACTION_UP -> {
                val matched = redmiButtonDevice == event.deviceId
                redmiButtonDevice = null
                val duration = event.eventTime - event.downTime
                if (matched && !event.isCanceled && duration >= 0 &&
                    duration < ViewConfiguration.getLongPressTimeout()
                ) {
                    stylus?.invokeMethod("penButtonTap", null)
                }
            }
            else -> return super.dispatchKeyEvent(event)
        }
        return true
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus) redmiButtonDevice = null
        super.onWindowFocusChanged(hasFocus)
    }

    // Flutter forwards hover moves and contact masks, but skips hover entry,
    // exit and standalone button events. Some pens set only the button mask.
    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        val pen = event.getToolType(0) == MotionEvent.TOOL_TYPE_STYLUS
        val primary = MotionEvent.BUTTON_STYLUS_PRIMARY
        val held = event.buttonState and primary != 0
        when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER -> if (pen && held) {
                stylus?.invokeMethod("barrel", true)
            }
            MotionEvent.ACTION_HOVER_EXIT -> if (pen) {
                stylus?.invokeMethod("hoverExit", null)
            }
            MotionEvent.ACTION_BUTTON_PRESS, MotionEvent.ACTION_BUTTON_RELEASE -> {
                val pressed = event.actionMasked == MotionEvent.ACTION_BUTTON_PRESS
                if (event.actionButton == primary ||
                    (pen && event.actionButton == 0 && held == pressed)
                ) {
                    stylus?.invokeMethod("barrel", pressed)
                }
            }
        }
        return super.dispatchGenericMotionEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        installer.register(flutterEngine)
        inbox = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/inbox")
        inbox.setMethodCallHandler { call, result ->
            if (call.method == "take") takeDocument(File(call.arguments as String), result)
            else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/document")
            .setMethodCallHandler { call, result ->
                if (call.method != "renderPdf") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val source = call.argument<String>("source")
                val directory = call.argument<String>("directory")
                val remaining = call.argument<Int>("remaining")
                val boxes = call.argument<List<List<Double>?>>("boxes")
                if (source == null || directory == null || remaining == null) {
                    result.error("invalid_pdf", null, null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        result.success(renderPdf(File(source), File(directory), remaining, boxes))
                    } catch (error: Exception) {
                        result.error("invalid_pdf", error.message, null)
                    }
                }.start()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/note_view")
            .setMethodCallHandler { call, result ->
                if (call.method != "configure") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val awake = call.argument<Boolean>("awake") == true
                val status = call.argument<Boolean>("status") == true
                val navigation = call.argument<Boolean>("navigation") == true
                if (awake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                applyNoteBars(status, navigation)
                result.success(null)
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
                if (call.method == "pickBackup") {
                    val path = call.argument<String>("path")
                    if (path == null || pendingRestore != null) {
                        result.error("open_failed", null, null)
                        return@setMethodCallHandler
                    }
                    pendingRestore = File(path) to result
                    try {
                        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/octet-stream", "application/zip"))
                        }
                        startActivityForResult(picker, RESTORE_BACKUP_REQUEST)
                    } catch (error: Exception) {
                        pendingRestore = null
                        result.error("open_failed", error.message, null)
                    }
                    return@setMethodCallHandler
                }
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

    @Suppress("DEPRECATION")
    private fun applyNoteBars(status: Boolean, navigation: Boolean) {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.let { controller ->
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                if (status) controller.hide(WindowInsets.Type.statusBars())
                else controller.show(WindowInsets.Type.statusBars())
                if (navigation) controller.hide(WindowInsets.Type.navigationBars())
                else controller.show(WindowInsets.Type.navigationBars())
            }
        } else {
            val mask = View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            var visibility = window.decorView.systemUiVisibility and mask.inv()
            if (status) visibility = visibility or View.SYSTEM_UI_FLAG_FULLSCREEN
            if (navigation) visibility = visibility or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            if (status || navigation) visibility = visibility or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            window.decorView.systemUiVisibility = visibility
        }
    }

    private fun renderPdf(
        source: File,
        directory: File,
        remaining: Int,
        boxes: List<List<Double>?>?
    ): List<List<Double>> {
        ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
            PdfRenderer(descriptor).use { pdf ->
                require(pdf.pageCount in 1..remaining)
                // PdfRenderer opens one page at a time. Encode completed pages
                // independently, keeping at most two full-size bitmaps alive.
                val dimensions = mutableListOf<List<Double>>()
                val preciseBoxes = boxes?.takeIf { it.size == pdf.pageCount }
                val encoders = Executors.newFixedThreadPool(2)
                val pending = ArrayDeque<Future<*>>()
                try {
                    for (i in 0 until pdf.pageCount) {
                        if (pending.size == 2) pending.removeFirst().get()
                        pdf.openPage(i).use { page ->
                            // Use the exact page box when it agrees with PdfRenderer's integer
                            // point dimensions. Keep native import working for PDFs only it can read.
                            val box = preciseBoxes?.get(i)?.takeIf {
                                it.size == 2 && abs(it[0] - page.width) <= 1.0 &&
                                    abs(it[1] - page.height) <= 1.0
                            }
                            val width = box?.get(0) ?: page.width.toDouble()
                            val height = box?.get(1) ?: page.height.toDouble()
                            require(width > 0 && height > 0)
                            dimensions.add(listOf(width, height))
                            val scale = 1920.0 / maxOf(width, height)
                            val bitmap = Bitmap.createBitmap(
                                (width * scale).roundToInt().coerceAtLeast(1),
                                (height * scale).roundToInt().coerceAtLeast(1),
                                Bitmap.Config.ARGB_8888
                            )
                            try {
                                bitmap.eraseColor(Color.WHITE)
                                val transform = box?.let {
                                    Matrix().apply { setScale(scale.toFloat(), scale.toFloat()) }
                                }
                                page.render(bitmap, null, transform, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                pending.addLast(encoders.submit {
                                    try {
                                        File(directory, "$i.png").outputStream().use {
                                            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                                        }
                                    } finally {
                                        bitmap.recycle()
                                    }
                                })
                            } catch (error: Exception) {
                                bitmap.recycle()
                                throw error
                            }
                        }
                    }
                    pending.forEach { it.get() }
                } finally {
                    // Dart deletes the staging directory as soon as we return.
                    encoders.shutdown()
                    encoders.awaitTermination(Long.MAX_VALUE, TimeUnit.NANOSECONDS)
                }
                return dimensions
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

    // file_selector reads the entire document into a byte array before returning a path.
    private fun copyBackup(uri: Uri, file: File, result: MethodChannel.Result) {
        Thread {
            try {
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                    null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
                // Some providers rename .rustnote using the MIME type. Rust validates the archive.
                if (name != null && name.substringAfterLast('.', "").lowercase() !in
                    setOf("rustnote", "zip", "bin")) {
                    runOnUiThread { result.success(false) }
                    return@Thread
                }
                val stream = contentResolver.openInputStream(uri) ?: throw IOException()
                stream.use { input ->
                    file.outputStream().use { output -> input.copyTo(output, 65536) }
                }
                runOnUiThread { result.success(true) }
            } catch (error: Exception) {
                runOnUiThread { result.error("open_failed", error.message, null) }
            }
        }.start()
    }

    private fun chooseBackupDestination(source: File, result: MethodChannel.Result) {
        if (pendingBackup != null) {
            result.error("save_failed", "A backup save is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (source.extension == "zip") "application/zip" else "application/octet-stream"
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
        if (installer.onResult(requestCode)) return
        if (requestCode == RESTORE_BACKUP_REQUEST) {
            val (file, result) = pendingRestore ?: return
            pendingRestore = null
            val uri = data?.data
            when {
                resultCode != Activity.RESULT_OK -> result.success(null)
                uri == null || uri.scheme != "content" -> result.error("open_failed", null, null)
                else -> copyBackup(uri, file, result)
            }
            return
        }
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
