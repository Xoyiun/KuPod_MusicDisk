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

    /** 读取一个资源；存档没有时联网取得并存档。取不到返回 null。 */
    fun get(url: String): Entry? {
        val file = File(dir, sha256(url))
        val meta = File(dir, file.name + TYPE_SUFFIX)
        if (!meta.isFile || !file.isFile) {
            val fetched = fetcher(url) ?: return null
            dir.mkdirs()
            // 类型文件最后写入，它存在就代表内容完整。
            writeAtomically(file, fetched.bytes)
            writeAtomically(meta, "${fetched.contentType}\n$url".toByteArray())
        }
        return Entry(meta.readText().substringBefore('\n'), file)
    }

    /**
     * 把脚本里写到的静态素材补齐，没翻到的页面离线时也有画面。
     *
     * [cancelled] 在页面关闭后返回 true，剩余素材留到下次打开再补。
     */
    fun prefetchStatic(cancelled: () -> Boolean) {
        val urls = LinkedHashSet<String>()
        val base = savedUrls().firstNotNullOfOrNull { url ->
            val at = url.indexOf("/static/js/")
            if (at > 0) url.substring(0, at + 1) else null
        }
        dir.listFiles().orEmpty().filter { it.name.endsWith(TYPE_SUFFIX) }.forEach { meta ->
            val type = meta.readText().substringBefore('\n')
            if (!type.contains("javascript") && !type.contains("html") && !type.contains("css")) {
                return@forEach
            }
            val text = File(dir, meta.name.removeSuffix(TYPE_SUFFIX)).readText()
            ABSOLUTE_ASSET.findAll(text).forEach { urls += it.value }
            if (base != null) RELATIVE_ASSET.findAll(text).forEach { urls += base + it.value }
        }
        for (url in urls) {
            if (cancelled()) return
            if (isReportHost(url)) get(url)
        }
    }

    private fun savedUrls(): Sequence<String> = dir.listFiles().orEmpty().asSequence()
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
        private const val EXTENSIONS =
            "(?:png|jpe?g|webp|gif|svg|mp3|m4a|mp4|pag|json|wasm|woff2?|ttf|otf|css|js)"
        private val ABSOLUTE_ASSET =
            Regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9._/@~-]+\\.$EXTENSIONS\\b")
        private val RELATIVE_ASSET =
            Regex("(?<![A-Za-z0-9_/.-])static/(?:media|css)/[A-Za-z0-9._@~-]+\\.$EXTENSIONS\\b")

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
