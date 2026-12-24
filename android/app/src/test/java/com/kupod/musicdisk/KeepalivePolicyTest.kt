package com.kupod.musicdisk

import org.junit.Assert.assertEquals
import org.junit.Test

class KeepalivePolicyTest {
    private val pausedAt = 1_000_000L

    private fun remaining(enabled: Boolean = true, minutes: Long = 10, pausedAt: Long = this.pausedAt, elapsed: Long = 0) =
        KeepalivePolicy.remainingMs(enabled, minutes, pausedAt, this.pausedAt + elapsed)

    @Test
    fun `設定關閉或尚未暫停就不保留`() {
        assertEquals(0L, remaining(enabled = false))
        assertEquals(0L, remaining(pausedAt = 0L))
    }

    @Test
    fun `從暫停時刻起算到期`() {
        assertEquals(600_000L, remaining())
        assertEquals(60_000L, remaining(elapsed = 540_000L))
        assertEquals(0L, remaining(elapsed = 600_000L))
        assertEquals(0L, remaining(elapsed = 700_000L))
    }

    @Test
    fun `關閉自動停止就一直保留`() {
        assertEquals(KeepalivePolicy.NO_LIMIT, remaining(minutes = 0, elapsed = 86_400_000L))
    }
}
