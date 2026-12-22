package expo.modules.nowplaying

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/**
 * The part of the app Android talks to about media, even when the app is in the background.
 *
 * A `Service` is an Android building block with no screen. `MediaSessionService` (from Media3) owns the media
 * notification and keeps the app alive as a "foreground service" while the player says it's playing. Android
 * creates it (we never call its constructor) when the first controller connects: our own, in `NowPlaying.connect`,
 * or the system, for example for Bluetooth headphones. It's declared in AndroidManifest.xml.
 */
@UnstableApi
class NowPlayingService : MediaSessionService() {
  private var session: MediaSession? = null

  override fun onCreate() {
    super.onCreate()
    val builder = MediaSession.Builder(this, NowPlaying.player)
    // Tapping the notification opens the app.
    packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
      val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
      builder.setSessionActivity(PendingIntent.getActivity(this, 0, launch, flags))
    }
    session = builder.build().also { NowPlaying.attach(it) }
  }

  // Who may connect. Returning the session lets everyone: the system UI, headphones, other apps' controllers.
  override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

  // The user swiped the app away. The real player died with it, so the notification must go too.
  // clear() also drops our own controller's connection, which would otherwise keep this service alive.
  override fun onTaskRemoved(rootIntent: Intent?) {
    NowPlaying.clear(this)
    stopSelf()
  }

  override fun onDestroy() {
    NowPlaying.detach()
    session?.release() // The player stays: it lives in NowPlaying, and a new service gets it again.
    session = null
    super.onDestroy()
  }
}
