package com.ryanheise.just_audio;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import androidx.media3.common.MediaMetadata;
import org.junit.Test;

public class SessionArtworkTest {
  private static final byte[] ART = {1, 2, 3};

  private static MediaMetadata.Builder song(String title, String artist) {
    return new MediaMetadata.Builder().setTitle(title).setArtist(artist);
  }

  private static MediaMetadata withArt(String title, String artist) {
    return song(title, artist)
        .setArtworkData(ART, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
        .build();
  }

  @Test
  public void newSourceOfSameSongKeepsArtwork() {
    MediaMetadata.Builder next = song("a", "x");
    AudioPlayer.keepArtworkOfSameSong(next, withArt("a", "x"));
    assertArrayEquals(ART, next.build().artworkData);
  }

  @Test
  public void otherSongDoesNotInheritArtwork() {
    MediaMetadata.Builder otherTitle = song("b", "x");
    AudioPlayer.keepArtworkOfSameSong(otherTitle, withArt("a", "x"));
    assertNull(otherTitle.build().artworkData);

    MediaMetadata.Builder otherArtist = song("a", "y");
    AudioPlayer.keepArtworkOfSameSong(otherArtist, withArt("a", "x"));
    assertNull(otherArtist.build().artworkData);

    MediaMetadata.Builder untitled = new MediaMetadata.Builder();
    AudioPlayer.keepArtworkOfSameSong(untitled, withArt("a", "x"));
    assertNull(untitled.build().artworkData);
  }

  @Test
  public void artworkUriHasOneForm() {
    assertEquals("file:///m/a.flac", AudioPlayer.normalizeArtworkUri("/m/a.flac"));
    assertEquals("file:///m/a.flac", AudioPlayer.normalizeArtworkUri("local:///m/a.flac"));
    assertEquals("file:///m/a.jpg", AudioPlayer.normalizeArtworkUri("file:///m/a.jpg"));
    assertEquals("https://h/a.jpg", AudioPlayer.normalizeArtworkUri("https://h/a.jpg"));
    assertEquals("content://m/1", AudioPlayer.normalizeArtworkUri("content://m/1"));
  }
}
