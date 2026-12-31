package com.kupod.musicdisk

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackStateDispatcherTest {

    private class RecordingPort(
        var running: Boolean = false,
        var acceptNormalStart: Boolean = true,
        var acceptForegroundStart: Boolean = true,
    ) : PlaybackStateDispatcher.Port<String> {
        val events = mutableListOf<String>()

        override fun isServiceRunning(): Boolean = running

        override fun notifyPlaybackRequested() {
            events += "notifyPlaybackRequested"
        }

        override fun applyState(state: String) {
            events += "applyState:$state"
        }

        override fun startService(fallbackToForeground: Boolean): Boolean {
            events += if (fallbackToForeground) "startService:fg" else "startService:normal"
            return if (fallbackToForeground) acceptForegroundStart else acceptNormalStart
        }

        override fun onStartRejected(state: String) {
            events += "onStartRejected:$state"
        }

        override fun onStopPlayback() {
            events += "onStopPlayback"
        }
    }

    @Test
    fun playingWithRunningServiceNotifiesBeforeApplyingAndClearsPending() {
        val port = RecordingPort(running = false, acceptNormalStart = true)
        val dispatcher = PlaybackStateDispatcher(port)
        dispatcher.submit("first", isPlaying = true)
        assertEquals("first", dispatcher.pendingState)

        port.events.clear()
        port.running = true
        dispatcher.submit("second", isPlaying = true)

        assertEquals(listOf("notifyPlaybackRequested", "applyState:second"), port.events)
        assertNull(dispatcher.pendingState)
    }

    @Test
    fun playingWithStoppedServiceNotifiesBeforeStartingService() {
        val port = RecordingPort(running = false, acceptNormalStart = true)
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("play", isPlaying = true)

        assertEquals(listOf("notifyPlaybackRequested", "startService:normal"), port.events)
        assertEquals("play", dispatcher.pendingState)
    }

    @Test
    fun playingWhenBothStartsRejectedStillNotifiesAndCallsFallback() {
        val port = RecordingPort(
            running = false,
            acceptNormalStart = false,
            acceptForegroundStart = false,
        )
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("play", isPlaying = true)

        assertEquals(
            listOf(
                "notifyPlaybackRequested",
                "startService:normal",
                "startService:fg",
                "onStartRejected:play",
            ),
            port.events,
        )
        assertNull(dispatcher.pendingState)
    }

    @Test
    fun playingWhenNormalStartRejectedButForegroundAcceptedKeepsPending() {
        val port = RecordingPort(
            running = false,
            acceptNormalStart = false,
            acceptForegroundStart = true,
        )
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("play", isPlaying = true)

        assertEquals(
            listOf("notifyPlaybackRequested", "startService:normal", "startService:fg"),
            port.events,
        )
        assertEquals("play", dispatcher.pendingState)
    }

    @Test
    fun pauseWithStoppedServiceAndNoPendingDoesNothing() {
        val port = RecordingPort(running = false)
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("pause", isPlaying = false)

        assertTrue(port.events.isEmpty())
        assertNull(dispatcher.pendingState)
    }

    @Test
    fun pauseDuringStartupOverridesPendingStateWithoutNotifyingPlayback() {
        val port = RecordingPort(running = false, acceptNormalStart = true)
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("play", isPlaying = true)
        port.events.clear()
        dispatcher.submit("pause", isPlaying = false)

        assertEquals(listOf("startService:normal"), port.events)
        assertEquals("pause", dispatcher.consumePending())
        assertNull(dispatcher.consumePending())
    }

    @Test
    fun stopClearsPendingAndNotifiesPort() {
        val port = RecordingPort(running = false, acceptNormalStart = true)
        val dispatcher = PlaybackStateDispatcher(port)

        dispatcher.submit("play", isPlaying = true)
        port.events.clear()
        dispatcher.stop()

        assertEquals(listOf("onStopPlayback"), port.events)
        assertNull(dispatcher.pendingState)
    }
}
