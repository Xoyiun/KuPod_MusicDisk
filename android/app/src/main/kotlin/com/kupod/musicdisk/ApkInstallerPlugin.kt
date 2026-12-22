package com.kupod.musicdisk

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Android 應用內更新安裝輔助插件：
 * - getSupportedAbis：回傳裝置支援的 ABI 清單，供 Dart 鎖定 TV 32/64 位元 APK。
 * - canRequestPackageInstalls：檢查 Android 8.0+ 未知來源安裝權限。
 * - openUnknownSourcesSettings：跳轉系統「允許安裝未知應用程式」設定頁。
 * - installApk：經由 FileProvider 產生 content:// URI，手動拉起系統安裝介面。
 */
class ApkInstallerPlugin(private val context: Context) {

    companion object {
        private const val CHANNEL_NAME = "com.kupod.musicdisk/apk_installer"
        private const val APK_MIME = "application/vnd.android.package-archive"
    }

    fun register(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSupportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                "openUnknownSourcesSettings" -> {
                    openUnknownSourcesSettings()
                    result.success(null)
                }
                "installApk" -> handleInstallApk(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun canRequestPackageInstalls(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun openUnknownSourcesSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        }
    }

    private fun handleInstallApk(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")?.trim()
        if (path.isNullOrEmpty()) {
            result.error("INVALID_PATH", "APK 路徑為空", null)
            return
        }
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            result.error("FILE_NOT_FOUND", "找不到 APK 檔案：$path", null)
            return
        }
        if (!canRequestPackageInstalls()) {
            result.success(mapOf("status" to "needs_permission"))
            return
        }
        try {
            val contentUri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, APK_MIME)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            result.success(mapOf("status" to "launched"))
        } catch (t: Throwable) {
            result.error("LAUNCH_FAILED", t.message ?: "無法開啟系統安裝介面", null)
        }
    }
}
