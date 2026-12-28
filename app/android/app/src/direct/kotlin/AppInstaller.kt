package org.rustnote.rust_note

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File

private const val UPDATE_PERMISSION_REQUEST = 3408

internal class AppInstaller(private val activity: Activity) {
    private var pendingUpdate: MethodChannel.Result? = null

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.rustnote/updates")
            .setMethodCallHandler { call, result ->
                if (call.method == "install") installUpdate(result)
                else result.notImplemented()
            }
    }

    @Suppress("DEPRECATION")
    private fun installUpdate(result: MethodChannel.Result, askPermission: Boolean = true) : Unit = with(activity) {
        try {
            val apk = File(cacheDir, "app-updates/update.apk")
            val candidate = packageManager.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNATURES)
            val installed = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
            val signatures = candidate?.signatures
            if (candidate == null || candidate.packageName != packageName ||
                candidate.versionCode <= installed.versionCode ||
                signatures.isNullOrEmpty() ||
                signatures.toSet() != installed.signatures?.toSet()) {
                result.error("incompatible_update", null, null)
                return@with
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()) {
                if (!askPermission) {
                    result.success(false)
                    return@with
                }
                startActivityForResult(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
                    UPDATE_PERMISSION_REQUEST
                )
                pendingUpdate = result
                return@with
            }
            val uri = FileProvider.getUriForFile(activity, "$packageName.shares", apk)
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            result.success(true)
        } catch (error: Exception) {
            result.error("update_install_failed", error.message, null)
        }
    }

    fun onResult(requestCode: Int): Boolean {
        if (requestCode == UPDATE_PERMISSION_REQUEST) {
            val result = pendingUpdate
            pendingUpdate = null
            result?.let { installUpdate(it, askPermission = false) }
            return true
        }
        return false
    }
}
