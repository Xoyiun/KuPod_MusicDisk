package com.kupod.musicdisk

import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import java.io.File

/** 把备份文件写到用户选的位置，或公共「下载」目录。都是阻塞操作，须在子线程调用。 */
object BackupFileSaver {
    const val MIME_TYPE = "application/zip"

    /** 写进系统存档界面建立的文件；失败时删掉半成品，避免被当成完整备份。 */
    fun saveToDocument(context: Context, source: File, uri: Uri) {
        try {
            copy(context, source, uri)
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
            throw e
        }
    }

    /** 存进公共「下载」目录，返回给用户看的位置。 */
    fun saveToDownloads(context: Context, source: File, fileName: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(context, source, fileName)
        } else {
            saveViaPublicDir(context, source, fileName)
        }
        return "${Environment.DIRECTORY_DOWNLOADS}/$fileName"
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun saveViaMediaStore(context: Context, source: File, fileName: String) {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, MIME_TYPE)
            put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("无法在下载目录建立文件")
        try {
            copy(context, source, uri)
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    private fun saveViaPublicDir(context: Context, source: File, fileName: String) {
        val granted = ContextCompat.checkSelfPermission(
            context,
            android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) throw SecurityException("缺少存储写入权限")
        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        dir.mkdirs()
        val target = File(dir, fileName)
        try {
            source.copyTo(target, overwrite = true)
        } catch (e: Exception) {
            target.delete()
            throw e
        }
    }

    private fun copy(context: Context, source: File, uri: Uri) {
        // "wt"：覆盖较大的旧文件时要截断，否则尾部残留会让 zip 损坏。
        val output = context.contentResolver.openOutputStream(uri, "wt")
            ?: throw IllegalStateException("无法写入所选位置")
        output.use { target -> source.inputStream().use { it.copyTo(target) } }
    }
}
