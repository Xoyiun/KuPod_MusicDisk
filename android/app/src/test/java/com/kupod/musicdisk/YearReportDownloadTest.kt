package com.kupod.musicdisk

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.IOException
import java.util.Collections

class YearReportDownloadTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val base = "https://activity.kugou.com/2026/v-1/"
    private val page = base + "index.html"
    private val lazyChunk = "https://activity.kugou.com/2026/tpl-9/static/js/chunk-ad36.50b27f06.chunk.js"
    private val requests = Collections.synchronizedList(mutableListOf<String>())
    private val broken = Collections.synchronizedMap(mutableMapOf<String, Int>())
    private val files = mutableMapOf(
        page to """<script>window._VO_TPL_ID_="tpl-9"</script>
            <script>c={"bgm":"https:\u002F\u002Fwebfile.yun.kugou.com\u002Fbgm.mp3"}</script>
            <script src="./static/js/index.ce79.chunk.js"></script>
            <script src="//staticssl.kugou.com/common/js/fill.js?max_age=1"></script>
            <script src="https://a.example.com/no.js"></script>
            e="static/js/"+({}[u]||u)+"."+{"chunk-ad36":"50b27f06"}[u]+".chunk.js" """,
        base + "static/js/index.ce79.chunk.js" to """b="https://webvoobssdl.kugou.com/two.jpg"""",
        "https://staticssl.kugou.com/common/js/fill.js?max_age=1" to "",
        lazyChunk to """t.p+"static/media/bg-01.b625.jpg";t.p+"static/media/one.12ab.png"""",
        base + "static/media/bg-01.b625.jpg" to "bg",
        base + "static/media/one.12ab.png" to "1",
        "https://webvoobssdl.kugou.com/two.jpg" to "2",
        "https://webfile.yun.kugou.com/bgm.mp3" to "bgm",
    )

    private fun archive() = YearReportArchive(folder.root) { url ->
        requests += url
        val left = broken[url] ?: 0
        if (left > 0) {
            broken[url] = left - 1
            throw IOException("offline")
        }
        files[url]?.let { YearReportArchive.Fetched("text/plain", it.toByteArray()) }
    }

    private fun download(
        report: String = "{}",
        cancelled: () -> Boolean = { false },
        onProgress: (Int, Int) -> Unit = { _, _ -> },
    ) = YearReportDownload(archive(), page, report, cancelled, onProgress).run()

    @Test
    fun `everything the page needs is saved, relative to the page itself`() {
        val progress = Collections.synchronizedList(mutableListOf<Pair<Int, Int>>())
        assertEquals(0, download { done, total -> progress += done to total })
        for (url in files.keys) assertNotNull(url, archive().saved(url))
        // 分块脚本在另一个目录，素材仍要从网页目录取。
        assertFalse(requests.any { "tpl-9/static/media" in it || "example.com" in it })
        assertEquals(progress.maxOf { it.first }, progress.maxOf { it.second })

        requests.clear()
        assertEquals(0, download())
        assertTrue(requests.isEmpty())
    }

    @Test
    fun `one failure does not stop the rest and is retried`() {
        broken[lazyChunk] = 1
        assertEquals(0, download())
        assertNotNull(archive().saved(base + "static/media/bg-01.b625.jpg"))
    }

    @Test
    fun `resuming counts from what is already saved`() {
        broken["https://webvoobssdl.kugou.com/two.jpg"] = 9
        val first = Collections.synchronizedList(mutableListOf<Pair<Int, Int>>())
        download { done, total -> first += done to total }
        val total = files.size - 1
        assertEquals(total - 1 to total, first.maxBy { it.first })

        broken.clear()
        val second = Collections.synchronizedList(mutableListOf<Pair<Int, Int>>())
        download { done, all -> second += done to all }
        assertEquals(listOf(total - 1 to total, total to total), second)
    }

    @Test
    fun `no progress until every script is known`() {
        broken[lazyChunk] = 9
        val progress = Collections.synchronizedList(mutableListOf<Pair<Int, Int>>())
        assertEquals(1, download { done, total -> progress += done to total })
        assertTrue(progress.isEmpty())

        // 重试时补到脚本，才以完整的总数开始计算。
        broken[lazyChunk] = 1
        download { done, total -> progress += done to total }
        assertEquals(setOf(files.size - 1), progress.map { it.second }.toSet())
        assertEquals(files.size - 1, progress.maxOf { it.first })
    }

    @Test
    fun `lasting failures are counted, missing files are not`() {
        broken["https://webvoobssdl.kugou.com/two.jpg"] = 9
        files -= base + "static/media/one.12ab.png"
        assertEquals(1, download())
        assertNotNull(archive().saved(base + "static/media/bg-01.b625.jpg"))
        // 下次只补没下载到的。
        broken.clear()
        assertEquals(0, download())
    }

    @Test
    fun `an unreachable page and a cancelled download stop early`() {
        broken[page] = 1
        assertThrows(IOException::class.java) { download() }
        download(cancelled = { true })
        assertNull(archive().saved(lazyChunk))
    }

    @Test
    fun `report images use the addresses the page asks for`() {
        val report = """{"a":"http:\/\/singerimg.kugou.com\/{size}\/a.jpg","b":"https://imge.kugou.com/b.png",
            "c":"http://webimg.bssdl.kugou.com/c.jpg","d":"http://youth.bssdl.kugou.com/d.jpg",
            "e":"http://unknown.kugou.com/e.jpg","f":"https://www.kugou.com/song"}"""
        assertEquals(
            listOf(240, 400, 480, 720).map { "https://imgessl.kugou.com/$it/a.jpg" } + listOf(
                "https://imge.kugou.com/b.png",
                "https://webimg.kgimg.com/c.jpg",
                "https://youthbssdl.kugou.com/d.jpg",
            ),
            YearReportDownload.reportImages(report),
        )
    }
}
