package com.kupod.musicdisk

import org.junit.Assert.assertEquals
import org.junit.Test

class MediaSessionQueueWindowTest {

    private fun window(size: Int, active: Int, previousStart: Int) =
        MediaSessionQueuePublisher.computeWindowBounds(
            size, active, maxWindowSize = 25, previousStart = previousStart,
        )

    @Test
    fun windowStaysWhileActiveIsAwayFromEdges() {
        assertEquals(0 to 25, window(106, 13, 0))
        assertEquals(20 to 45, window(106, 39, 20))
    }

    @Test
    fun windowRecentersNearEdge() {
        assertEquals(8 to 33, window(106, 20, 0))
        assertEquals(12 to 37, window(106, 24, 20))
    }

    @Test
    fun windowStaysAtQueueEnds() {
        assertEquals(0 to 25, window(106, 0, 0))
        assertEquals(81 to 106, window(106, 105, 81))
    }

    @Test
    fun outdatedStartIsIgnoredAfterQueueShrinks() {
        assertEquals(5 to 30, window(30, 25, 60))
    }
}
