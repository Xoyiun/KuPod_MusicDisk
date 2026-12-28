package com.kupod.musicdisk

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class YearReportArchiveTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val requests = mutableListOf<String>()
    private var online = true
    private val files = mutableMapOf<String, Pair<String, String>>()

    private fun archive() = YearReportArchive(folder.root) { url ->
        requests += url
        if (!online) null
        else files[url]?.let { YearReportArchive.Fetched(it.first, it.second.toByteArray()) }
    }

    @Test
    fun `saved resources are served offline without asking again`() {
        files["https://activity.kugou.com/a.html"] = "text/html; charset=utf-8" to "<head>"
        archive().get("https://activity.kugou.com/a.html")
        online = false
        val entry = archive().get("https://activity.kugou.com/a.html")!!
        assertEquals("text/html; charset=utf-8", entry.contentType)
        assertEquals("<head>", entry.file.readText())
        assertEquals(1, requests.size)
        assertNull(archive().get("https://activity.kugou.com/missing.png"))
    }

    @Test
    fun `prefetch saves assets named in scripts, from report hosts only`() {
        val base = "https://activity.kugou.com/2026/x/"
        files["${base}static/js/index.js"] = "application/javascript" to
            """a.p+"static/media/one.12ab.png";b="https://webvoobssdl.kugou.com/two.jpg";c="https://a.example.com/no.png""""
        files["${base}static/media/one.12ab.png"] = "image/png" to "1"
        files["https://webvoobssdl.kugou.com/two.jpg"] = "image/jpeg" to "2"
        archive().get("${base}static/js/index.js")
        archive().prefetchStatic { false }
        online = false
        assertEquals("1", archive().get("${base}static/media/one.12ab.png")!!.file.readText())
        assertEquals("2", archive().get("https://webvoobssdl.kugou.com/two.jpg")!!.file.readText())
        assertFalse(requests.any { "example.com" in it })

        val before = requests.size
        archive().prefetchStatic { true }
        assertEquals(before, requests.size)
    }

    @Test
    fun `statistics and foreign hosts are refused`() {
        assertTrue(YearReportArchive.isReportHost("https://imge.kugou.com/a.jpg?x=1|2"))
        assertFalse(YearReportArchive.isReportHost("https://rtwebcollects.kugou.com/v3/web/mpost"))
        assertFalse(YearReportArchive.isReportHost("https://kugou.com.example.com/a.jpg"))
        assertFalse(YearReportArchive.isReportHost("file:///data/a"))
    }
}
