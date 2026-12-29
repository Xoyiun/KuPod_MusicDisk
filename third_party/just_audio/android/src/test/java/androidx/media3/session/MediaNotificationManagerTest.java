package androidx.media3.session;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import androidx.media3.common.Player;
import java.lang.reflect.Proxy;
import org.junit.Test;

public class MediaNotificationManagerTest {

  @Test
  public void playbackJustStartedKeepsTheForegroundBeforeTheControllerCatchesUp() {
    assertTrue(MediaNotificationManager.isExpectedToPlay(player(false), player(true)));
  }

  @Test
  public void pausedPlaybackDoesNotKeepTheForeground() {
    assertFalse(MediaNotificationManager.isExpectedToPlay(player(false), player(false)));
  }

  @Test
  public void sessionWithoutConnectedControllerKeepsTheForeground() {
    assertTrue(MediaNotificationManager.isExpectedToPlay(null, player(false)));
  }

  private static Player player(boolean playWhenReady) {
    return (Player)
        Proxy.newProxyInstance(
            Player.class.getClassLoader(),
            new Class<?>[] {Player.class},
            (proxy, method, args) -> {
              if (method.getName().equals("getPlayWhenReady")) {
                return playWhenReady;
              }
              throw new UnsupportedOperationException(method.getName());
            });
  }
}
