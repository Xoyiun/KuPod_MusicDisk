package com.kupod.musicdisk

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackRecoveryTest {
    private val now = 1_000_000_000L

    @Test
    fun `死前仍在播放才續播`() {
        assertTrue(PlaybackRecovery.shouldResume(now - 30_000L, now))
        assertTrue(PlaybackRecovery.shouldResume(now - PlaybackRecovery.MAX_AGE_MS, now))
    }

    @Test
    fun `暫停或停止後被殺不續播`() {
        assertFalse(PlaybackRecovery.shouldResume(0L, now))
    }

    @Test
    fun `過期或時鐘倒退不續播`() {
        assertFalse(PlaybackRecovery.shouldResume(now - PlaybackRecovery.MAX_AGE_MS - 1, now))
        assertFalse(PlaybackRecovery.shouldResume(now + 1, now))
    }
}
