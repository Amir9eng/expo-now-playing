package expo.modules.nowplaying

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture

/**
 * The one place that holds the player, shared by the module (JS side) and the service (system side).
 *
 * `object` is a singleton: one instance for the whole app, like a Swift `static let shared`. It's needed because
 * Android, not us, creates the service, so the module and the service can't hand things to each other directly.
 * Use it on the main thread only.
 */
@UnstableApi
object NowPlaying {
  /** Where button presses go. The module sets it; null when no JS is listening. */
  var send: ((CommandEvent) -> Unit)? = null

  /** `by lazy`: made the first time someone reads it, like a Swift `lazy var`. */
  val player: RemotePlayer by lazy { RemotePlayer { event -> send?.invoke(event) } }

  private var session: MediaSession? = null
  private var controller: ListenableFuture<MediaController>? = null
  private var commands = CommandsRecord()

  /** Starts the service, by connecting to it like any other controller would. Does nothing if already connected. */
  fun connect(context: Context) {
    if (controller != null) return
    val token = SessionToken(context, ComponentName(context, NowPlayingService::class.java))
    controller = MediaController.Builder(context, token).buildAsync()
  }

  fun setCommands(commands: CommandsRecord) {
    this.commands = commands
    player.setCommands(commands)
    session?.let { applyButtons(it) }
  }

  /** Removes the notification and stops the service. */
  fun clear(context: Context) {
    player.reset()
    commands = CommandsRecord()
    controller?.let { MediaController.releaseFuture(it) }
    controller = null
    context.stopService(Intent(context, NowPlayingService::class.java))
  }

  internal fun attach(session: MediaSession) {
    this.session = session
    applyButtons(session)
  }

  internal fun detach() {
    session = null
    controller?.let { MediaController.releaseFuture(it) }
    controller = null
  }

  /**
   * The notification shows previous / play / next by default. Apps without tracks (podcasts, audiobooks) want
   * "back 15" and "forward 30" there instead, so put skip buttons in those places when next/previous are off.
   */
  private fun applyButtons(session: MediaSession) {
    val buttons = buildList {
      val back = commands.skipBackward?.firstOrNull()
      if (back != null && !commands.previous) {
        add(
          CommandButton.Builder(backIcon(back))
            .setPlayerCommand(Player.COMMAND_SEEK_BACK)
            .setDisplayName("Back ${back.toInt()} seconds")
            .setSlots(CommandButton.SLOT_BACK)
            .build(),
        )
      }
      val forward = commands.skipForward?.firstOrNull()
      if (forward != null && !commands.next) {
        add(
          CommandButton.Builder(forwardIcon(forward))
            .setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
            .setDisplayName("Forward ${forward.toInt()} seconds")
            .setSlots(CommandButton.SLOT_FORWARD)
            .build(),
        )
      }
    }
    session.setMediaButtonPreferences(buttons)
  }

  private fun backIcon(seconds: Double) = when (seconds.toInt()) {
    5 -> CommandButton.ICON_SKIP_BACK_5
    10 -> CommandButton.ICON_SKIP_BACK_10
    15 -> CommandButton.ICON_SKIP_BACK_15
    30 -> CommandButton.ICON_SKIP_BACK_30
    else -> CommandButton.ICON_SKIP_BACK
  }

  private fun forwardIcon(seconds: Double) = when (seconds.toInt()) {
    5 -> CommandButton.ICON_SKIP_FORWARD_5
    10 -> CommandButton.ICON_SKIP_FORWARD_10
    15 -> CommandButton.ICON_SKIP_FORWARD_15
    30 -> CommandButton.ICON_SKIP_FORWARD_30
    else -> CommandButton.ICON_SKIP_FORWARD
  }
}
