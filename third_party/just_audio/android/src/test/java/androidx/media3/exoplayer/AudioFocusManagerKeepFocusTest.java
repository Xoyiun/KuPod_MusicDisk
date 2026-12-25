package androidx.media3.exoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.content.ContextWrapper;
import android.media.AudioManager;
import android.os.Handler;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.Player;
import androidx.media3.common.util.Log;
import java.lang.reflect.Field;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/**
 * 換源期間的焦點保留。
 *
 * <p>單元測試的 AudioManager 是 android.jar 空殼，requestAudioFocus 一律回傳 0，也就是
 * AUDIOFOCUS_REQUEST_FAILED，正好等同於 App 在背景且沒有前台服務時被系統拒絕。
 */
public class AudioFocusManagerKeepFocusTest {
  private static final int STATE_HAVE_FOCUS = 2;
  private static final int STATE_LOSS_TRANSIENT = 3;

  private AudioFocusManager manager;

  @Before
  public void setUp() throws Exception {
    Log.setLogLevel(Log.LOG_LEVEL_OFF);
    AudioFocusManager.setFocusPolicy(AudioFocusManager.FocusPolicy.DART_MANAGED);
    Field unsafeField = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe");
    unsafeField.setAccessible(true);
    Object unsafe = unsafeField.get(null);
    AudioManager audioManager =
        (AudioManager)
            unsafe
                .getClass()
                .getMethod("allocateInstance", Class.class)
                .invoke(unsafe, AudioManager.class);
    Context context =
        new ContextWrapper(null) {
          @Override
          public Context getApplicationContext() {
            return this;
          }

          @Override
          public Object getSystemService(String name) {
            return audioManager;
          }
        };
    manager =
        new AudioFocusManager(
            context,
            new Handler(),
            new AudioFocusManager.PlayerControl() {
              @Override
              public void setVolumeMultiplier(float volumeMultiplier) {}

              @Override
              public void executePlayerCommand(int playerCommand) {}
            });
    manager.setAudioAttributes(AudioAttributes.DEFAULT);
  }

  @After
  public void tearDown() {
    Log.setLogLevel(Log.LOG_LEVEL_ALL);
    AudioFocusManager.setFocusPolicy(AudioFocusManager.FocusPolicy.NATIVE);
  }

  private void setState(int state) throws Exception {
    Field field = AudioFocusManager.class.getDeclaredField("audioFocusState");
    field.setAccessible(true);
    field.setInt(manager, state);
  }

  /** 換源：stop() 進 IDLE，隨後 prepare() 進 BUFFERING。 */
  private int switchSource(boolean keepFocus) {
    manager.setKeepFocusWhenIdle(keepFocus);
    manager.updateAudioFocus(/* playWhenReady= */ true, Player.STATE_IDLE);
    manager.setKeepFocusWhenIdle(false);
    return manager.updateAudioFocus(/* playWhenReady= */ true, Player.STATE_BUFFERING);
  }

  @Test
  public void releasingFocusOnSwitch_isRefusedInBackground() throws Exception {
    setState(STATE_HAVE_FOCUS);
    assertEquals(AudioFocusManager.PLAYER_COMMAND_DO_NOT_PLAY, switchSource(false));
  }

  @Test
  public void keepingFocusOnSwitch_continuesPlaying() throws Exception {
    setState(STATE_HAVE_FOCUS);
    assertEquals(AudioFocusManager.PLAYER_COMMAND_PLAY_WHEN_READY, switchSource(true));
    assertTrue(manager.hasAudioFocus());
  }

  @Test
  public void ordinaryStop_stillReleasesFocus() throws Exception {
    setState(STATE_HAVE_FOCUS);
    switchSource(true);
    manager.updateAudioFocus(/* playWhenReady= */ true, Player.STATE_IDLE);
    assertFalse(manager.hasAudioFocus());
  }

  @Test
  public void focusTakenByAnotherApp_isNotKept() throws Exception {
    setState(STATE_LOSS_TRANSIENT);
    assertEquals(AudioFocusManager.PLAYER_COMMAND_DO_NOT_PLAY, switchSource(true));
    assertFalse(manager.hasAudioFocus());
  }

  @Test
  public void ignorePolicy_releasesFocusEvenWhenKeeping() throws Exception {
    setState(STATE_HAVE_FOCUS);
    AudioFocusManager.setFocusPolicy(AudioFocusManager.FocusPolicy.IGNORE);
    assertEquals(AudioFocusManager.PLAYER_COMMAND_PLAY_WHEN_READY, switchSource(true));
    assertFalse(manager.hasAudioFocus());
  }
}
