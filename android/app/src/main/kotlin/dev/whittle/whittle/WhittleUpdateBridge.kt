package dev.whittle.whittle

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native Android hooks for manual, user-initiated app updates from Settings:
 * reads the installed version from PackageManager and hands a downloaded APK
 * in the app cache to Android's package installer via FileProvider.
 */
class WhittleUpdateBridge(
    private val activity: Activity,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "dev.whittle/updates"
    }

    private val channel = MethodChannel(messenger, CHANNEL)

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppVersion" -> result.success(getAppVersion())
            "canInstallPackages" -> result.success(canInstallPackages())
            "openInstallPackagesSettings" -> result.success(openInstallPackagesSettings())
            "installApk" -> {
                val path = call.argument<String>("path") ?: ""
                result.success(installApk(path))
            }
            else -> result.notImplemented()
        }
    }

    private fun getAppVersion(): Map<String, Any> {
        return try {
            val pm = activity.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(
                    activity.packageName,
                    PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(activity.packageName, 0)
            }
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
            mapOf(
                "versionName" to (info.versionName ?: "0.0.0"),
                "versionCode" to code
            )
        } catch (_: Exception) {
            mapOf("versionName" to "0.0.0", "versionCode" to 0L)
        }
    }

    private fun canInstallPackages(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun openInstallPackagesSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${activity.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun installApk(path: String): Map<String, Any?> {
        if (path.isBlank()) {
            return mapOf("status" to "failed", "message" to "Update file path is empty.")
        }
        val apkFile = File(path)
        if (!apkFile.exists() || !apkFile.isFile) {
            return mapOf("status" to "failed", "message" to "Downloaded update file was not found.")
        }
        // Only install APKs staged inside Whittle's own cache directory.
        val cacheRoot = try {
            activity.cacheDir.canonicalPath
        } catch (_: Exception) {
            activity.cacheDir.absolutePath
        }
        val apkCanonical = try {
            apkFile.canonicalPath
        } catch (_: Exception) {
            apkFile.absolutePath
        }
        if (!apkCanonical.startsWith("$cacheRoot${File.separator}")) {
            return mapOf("status" to "failed", "message" to "Update file is outside the update cache.")
        }
        if (!canInstallPackages()) {
            return mapOf("status" to "permissionRequired")
        }
        return try {
            val contentUri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileprovider",
                apkFile
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            mapOf("status" to "launched")
        } catch (e: Exception) {
            mapOf("status" to "failed", "message" to (e.message ?: "Could not open Android installer."))
        }
    }
}
