package com.kupod.musicdisk

import java.io.File
import java.net.URI
import java.security.MessageDigest

/**
 * 一份酷狗年报网页的本机存档：请求过的每个资源各存一份，之后优先读存档。
 *
 * 只认存档、不检查更新：年报是当年的纪念，活动下线或改版后也要保持原样。
 */
class YearReportArchive(
    private val dir: File,
    private val fetcher: (url: String) -> Fetched?,
) {
    class Fetched(val contentType: String, val bytes: ByteArray)

    class Entry(val contentType: String, val file: File)

    /**
     * 读取一个资源；存档没有时联网取得并存档。
     *
     * 服务器没有这个资源时返回 null；网络失败由 [fetcher] 抛出，可以稍后再试。
     */
    fun get(url: String): Entry? {
        saved(url)?.let { return it }
        val fetched = fetcher(url) ?: return null
        val file = File(dir, sha256(url))
        dir.mkdirs()
        // 类型文件最后写入，它存在就代表内容完整。
        writeAtomically(file, fetched.bytes)
        writeAtomically(File(dir, file.name + TYPE_SUFFIX), "${fetched.contentType}\n$url".toByteArray())
        return Entry(fetched.contentType, file)
    }

    /** 只读存档，不联网。 */
    fun saved(url: String): Entry? {
        val file = File(dir, sha256(url))
        val meta = File(dir, file.name + TYPE_SUFFIX)
        if (!meta.isFile || !file.isFile) return null
        return Entry(meta.readText().substringBefore('\n'), file)
    }

    /** 同一张歌手或歌曲图片已存的其他尺寸，指定尺寸取不到时代替。 */
    fun savedInOtherSize(url: String): Entry? {
        val size = IMAGE_SIZE.find(url) ?: return null
        return IMAGE_SIZES.asReversed().firstNotNullOfOrNull {
            saved(url.replaceRange(size.range, "/$it/"))
        }
    }

    fun savedUrls(): List<String> = dir.listFiles().orEmpty()
        .filter { it.name.endsWith(TYPE_SUFFIX) }
        .map { it.readText().substringAfter('\n') }

    private fun writeAtomically(target: File, bytes: ByteArray) {
        val tmp = File.createTempFile("part", null, dir)
        tmp.writeBytes(bytes)
        if (!tmp.renameTo(target)) {
            tmp.delete()
            // 另一个线程已经存好同一资源时不算失败。
            check(target.isFile) { "无法写入存档: ${target.name}" }
        }
    }

    companion object {
        private const val TYPE_SUFFIX = ".type"
        private val IMAGE_SIZE = Regex("/\\d{2,3}/")

        /** 网页显示歌手与歌曲图片时用到的尺寸。 */
        val IMAGE_SIZES = listOf(240, 400, 480, 720)

        /** 只向酷狗自己的域名取资源，统计上报一律不发。 */
        fun isReportHost(url: String): Boolean {
            val uri = runCatching { URI(url.substringBefore('?')) }.getOrNull() ?: return false
            val host = uri.host?.lowercase() ?: return false
            if (uri.scheme != "https" && uri.scheme != "http") return false
            if (host.substringBefore('.').endsWith("collects")) return false
            return host.endsWith(".kugou.com") || host.endsWith(".kgimg.com")
        }

        private fun sha256(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
                .joinToString("") { "%02x".format(it) }
    }
}
