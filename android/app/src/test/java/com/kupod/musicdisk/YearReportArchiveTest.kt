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
    fun `an image falls back to another saved size`() {
        files["https://imge.kugou.com/stdmusic/480/2020/x.jpg"] = "image/jpeg" to "480"
        archive().get("https://imge.kugou.com/stdmusic/480/2020/x.jpg")
        assertEquals(
            "480",
            archive().savedInOtherSize("https://imge.kugou.com/stdmusic/150/2020/x.jpg")!!.file.readText(),
        )
        assertNull(archive().savedInOtherSize("https://imge.kugou.com/stdmusic/150/2020/y.jpg"))
    }

    @Test
    fun `statistics and foreign hosts are refused`() {
        assertTrue(YearReportArchive.isReportHost("https://imge.kugou.com/a.jpg?x=1|2"))
        assertFalse(YearReportArchive.isReportHost("https://rtwebcollects.kugou.com/v3/web/mpost"))
        assertFalse(YearReportArchive.isReportHost("https://kugou.com.example.com/a.jpg"))
        assertFalse(YearReportArchive.isReportHost("file:///data/a"))
    }
}
