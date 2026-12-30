package com.kupod.musicdisk

import java.io.IOException
import java.net.URI
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * 把一份年报网页用到的素材全部存进 [archive]，之后不联网也能完整重看。
 *
 * 清单来自网页与脚本里写到的地址，以及 [report]（年报内容）里的歌手、歌曲图片。
 * 已存过的直接跳过，所以中断后重跑就是续传。
 */
class YearReportDownload(
    private val archive: YearReportArchive,
    private val pageUrl: String,
    private val report: String,
    private val cancelled: () -> Boolean,
    private val onProgress: (done: Int, total: Int) -> Unit,
) {
    private val known = LinkedHashSet<String>()
    private val done = AtomicInteger()

    /** 服务器确定没有的素材，也算处理完。 */
    private val absent = ConcurrentHashMap.newKeySet<String>()

    /** 脚本都取到了，总数才算得准；在那之前不回报进度。 */
    @Volatile
    private var counting = false

    /** 返回网络失败而没存下来的数量；连网页本身都取不到时抛出 [IOException]。 */
    fun run(): Int {
        val page = archive.get(pageUrl) ?: throw IOException("年报网页不存在")
        val queue = ArrayDeque<String>()
        fun add(urls: Iterable<String>) =
            urls.filterTo(queue) { YearReportArchive.isReportHost(it) && known.add(it) }

        val html = page.file.readText()
        add(pageLinks(html))
        add(links(html))
        add(reportImages(report))
        // 网页打开过的话，运行中才载入的脚本也在存档里，一并检查。
        add(archive.savedUrls().filter { it != pageUrl && isText(it) })

        val pool = Executors.newFixedThreadPool(PARALLEL)
        try {
            fun fetchAll(urls: List<String>): List<String> {
                val tasks = urls.map { url -> Callable { if (fetch(url)) null else url } }
                return pool.invokeAll(tasks).mapNotNull { it.get() }
            }
            // 脚本里还会写到其他素材，先取完脚本才知道总数。
            fun drain(): List<String> {
                val failed = mutableListOf<String>()
                while (queue.isNotEmpty() && !cancelled()) {
                    val scripts = queue.filter(::isText)
                    if (scripts.isEmpty()) {
                        val left = recount()
                        failed += fetchAll(
                            queue.filter { it in left }.sortedByDescending(::isExportBackground),
                        )
                        queue.clear()
                        break
                    }
                    queue.removeAll(scripts.toSet())
                    failed += fetchAll(scripts)
                    for (url in scripts) {
                        archive.saved(url)?.let { add(links(it.file.readText())) }
                    }
                }
                return failed
            }

            val failed = drain()
            if (failed.isEmpty() || cancelled()) return failed.size
            // 偶发的断线再试一次；重试成功的脚本可能带出新的素材。
            queue += failed
            return drain().size.also { if (!counting) recount() }
        } finally {
            pool.shutdownNow()
        }
    }

    /** 按实际存档重算进度，续传就从已有的数量接着走；返回还没处理完的素材。 */
    private fun recount(): Set<String> {
        val left = known.filterTo(HashSet()) { it !in absent && archive.saved(it) == null }
        counting = left.none(::isText)
        if (counting) {
            done.set(known.size - left.size)
            onProgress(done.get(), known.size)
        }
        return left
    }

    /** 存好了，或服务器确定没有，返回 true；网络失败返回 false。 */
    private fun fetch(url: String): Boolean {
        if (cancelled()) return false
        return try {
            if (archive.get(url) == null) absent += url
            if (counting) onProgress(done.incrementAndGet(), known.size)
            true
        } catch (_: Exception) {
            // 任何一项出错都不能中断其他素材。
            false
        }
    }

    /** 网页标签引用的脚本与样式，以及翻到后面才载入的分块脚本。 */
    private fun pageLinks(html: String): List<String> {
        val page = URI(pageUrl)
        val urls = TAG_LINK.findAll(html).mapNotNull {
            runCatching { page.resolve(it.groupValues[1]).toString() }.getOrNull()
        }.filter(::isText).toMutableList()
        val folder = TEMPLATE_ID.find(html)?.let { "../${it.groupValues[1]}/" }.orEmpty()
        for (map in CHUNK_MAP.findAll(html)) {
            CHUNK.findAll(map.groupValues[1]).forEach {
                val (name, hash) = it.destructured
                urls += page.resolve("${folder}static/js/$name.$hash.chunk.js").toString()
            }
        }
        return urls
    }

    /** 相对地址一律从网页所在目录算起，与网页自己的取法一致。 */
    private fun links(raw: String): List<String> {
        val text = unescape(raw)
        val base = pageUrl.substringBeforeLast('/') + "/"
        return ABSOLUTE_ASSET.findAll(text).map { it.value }.toList() +
            RELATIVE_ASSET.findAll(text).map { base + it.value }
    }

    companion object {
        private const val PARALLEL = 4
        private const val EXTENSIONS =
            "(?:png|jpe?g|webp|gif|svg|mp3|m4a|mp4|pag|json|wasm|woff2?|ttf|otf|css|js)"
        private val ABSOLUTE_ASSET =
            Regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9._/@~-]+\\.$EXTENSIONS\\b")
        private val RELATIVE_ASSET =
            Regex("(?<![A-Za-z0-9_/.-])static/(?:media|css)/[A-Za-z0-9._@~-]+\\.$EXTENSIONS\\b")
        private val TAG_LINK = Regex("<(?:script|link)\\b[^>]*?\\b(?:src|href)=[\"']([^\"']+)[\"']")
        private val TEMPLATE_ID = Regex("_VO_TPL_ID_\\s*=\\s*[\"']([A-Za-z0-9-]+)[\"']")
        private val CHUNK_MAP = Regex("\\{([^{}]*)\\}\\[\\w+\\]\\s*\\+\\s*\"\\.chunk\\.js\"")
        private val CHUNK = Regex("\"?([A-Za-z0-9_@.~-]+)\"?:\"([0-9a-f]+)\"")
        private val ESCAPED_SLASH = Regex("\\\\(?:/|u002[Ff])")
        private val REPORT_URL = Regex("\"(https?://[^\"\\s]+)\"")
        private val IMAGE = Regex("\\.(?:png|jpe?g|webp|gif)$", RegexOption.IGNORE_CASE)
        private val BSS_HOST = Regex("^http://([a-z0-9]+)\\.bssdl\\.kugou\\.com")
        private val IMAGE_HOST =
            Regex("^http://(?:imge|imgessl|singerimg)\\.kugou\\.com|^http://(?:c\\d|s1)\\.kgimg\\.com")

        /** 网页内嵌的设定把斜线写成 \/ 或 \ u002F。 */
        private fun unescape(text: String) = text.replace(ESCAPED_SLASH, "/")

        private fun isText(url: String) =
            url.substringBefore('?').let { it.endsWith(".js") || it.endsWith(".css") }

        /** 总结图的背景只在导出时才用到，先存好，边看边下时也赶得上。 */
        private fun isExportBackground(url: String) = "/static/media/bg-" in url

        /** 年报内容里的图片，换成网页实际请求的地址。 */
        fun reportImages(report: String): List<String> =
            REPORT_URL.findAll(unescape(report)).map { secure(it.groupValues[1]) }
                .filter { it.startsWith("https://") && IMAGE.containsMatchIn(it.substringBefore('?')) }
                .distinct()
                .flatMap { url ->
                    if ("{size}" !in url) listOf(url)
                    else YearReportArchive.IMAGE_SIZES.map { url.replace("{size}", "$it") }
                }.toList()

        /** 网页会把 http 图片换成对应的 https 域名；没有对应的网页也显示不了。 */
        private fun secure(url: String): String = url
            .replace("http://webimg.bssdl.kugou.com", "https://webimg.kgimg.com")
            .replace(IMAGE_HOST, "https://imgessl.kugou.com")
            .replace(BSS_HOST, "https://$1bssdl.kugou.com")
    }
}
