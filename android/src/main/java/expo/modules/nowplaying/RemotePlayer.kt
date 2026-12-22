package expo.modules.nowplaying

import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * A "pretend player". It plays nothing: your app's real player (expo-audio, expo-video, anything) does that.
 *
 * Media3's MediaSession needs a `Player` to show in the media notification and to answer headphone buttons.
 * This one only *describes* playback: JS tells it what's playing and where, and when someone presses a button on
 * the notification, it doesn't act on it. It sends the press to JS as an `onCommand` event, the same events iOS sends.
 *
 * `SimpleBasePlayer` does the hard part. We give it a `State` (a snapshot: what's playing, where, which buttons work),
 * and it answers all of Player's ~100 methods from that. When a button is pressed, it calls one of our `handle…`
 * methods. All of it runs on the main thread (`Looper.getMainLooper()`), like UIKit.
 */
@UnstableApi
class RemotePlayer(private val send: (CommandEvent) -> Unit) : SimpleBasePlayer(Looper.getMainLooper()) {
  // What JS has told us so far. `private set` = others can read, only this class can write.
  var item: NowPlayingItem? = null
    private set
  private var playback = PlaybackRecord()
  private var commands = CommandsRecord()
  /** Where the progress bar is, frozen at the moment JS told us. See `positionNow()`. */
  private var position: PositionSupplier = PositionSupplier.getConstant(0)

  fun setItem(item: NowPlayingItem) {
    this.item = item
    position = PositionSupplier.getConstant(0)
    invalidateState() // "Ask me for getState() again": Media3 then updates the notification.
  }

  /** Adds the cover once it's loaded, unless a newer item has replaced this one meanwhile. */
  fun setArtwork(id: String, bytes: ByteArray) {
    val current = item ?: return
    if (current.id != id) return
    val metadata = current.mediaItem.mediaMetadata.buildUpon()
      .setArtworkData(bytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
      .build()
    // `copy` makes a new data class with some fields changed, like mutating a copy of a Swift struct.
    item = current.copy(mediaItem = current.mediaItem.buildUpon().setMediaMetadata(metadata).build())
    invalidateState()
  }

  fun setPlayback(playback: PlaybackRecord) {
    this.playback = playback
    playback.elapsedTime?.let {
      val ms = (it * 1000).toLong()
      // While playing, the bar moves on its own at `rate`. iOS does the same with elapsedTime + a timestamp.
      position = if (playback.state == "playing") {
        PositionSupplier.getExtrapolating(ms, playback.rate.toFloat())
      } else {
        PositionSupplier.getConstant(ms)
      }
    } ?: run {
      // No new time: keep the bar where it is now, moving or not.
      val now = position.get()
      position = if (playback.state == "playing") {
        PositionSupplier.getExtrapolating(now, playback.rate.toFloat())
      } else {
        PositionSupplier.getConstant(now)
      }
    }
    invalidateState()
  }

  fun setCommands(commands: CommandsRecord) {
    this.commands = commands
    invalidateState()
  }

  fun reset() {
    item = null
    playback = PlaybackRecord()
    commands = CommandsRecord()
    position = PositionSupplier.getConstant(0)
    invalidateState()
  }

  override fun getState(): State {
    val item = item
    val builder = State.Builder()
      .setAvailableCommands(availableCommands(item != null))
      .setPlaybackParameters(PlaybackParameters(playback.rate.toFloat().takeIf { it > 0 } ?: 1f))
      .setRepeatMode(
        when (commands.repeatMode?.current) {
          "one" -> Player.REPEAT_MODE_ONE
          "all" -> Player.REPEAT_MODE_ALL
          else -> Player.REPEAT_MODE_OFF
        },
      )
      .setShuffleModeEnabled(commands.shuffleMode?.current.let { it != null && it != "off" })
      .setSeekForwardIncrementMs(((commands.skipForward?.firstOrNull() ?: 15.0) * 1000).toLong())
      .setSeekBackIncrementMs(((commands.skipBackward?.firstOrNull() ?: 15.0) * 1000).toLong())

    // Nothing playing: an empty list, and Media3 says the state must be IDLE.
    if (item == null) {
      return builder.setPlaybackState(Player.STATE_IDLE).build()
    }

    val playing = playback.state == "playing"
    val data = MediaItemData.Builder(item.id)
      .setMediaItem(item.mediaItem)
      .setMediaMetadata(item.mediaItem.mediaMetadata)
      .setDurationUs(item.durationUs ?: C.TIME_UNSET)
      .setIsSeekable(commands.seek && item.durationUs != null)
      .setIsDynamic(item.isLive)
      .apply { if (item.isLive) setLiveConfiguration(MediaItem.LiveConfiguration.Builder().build()) }
      .build()

    return builder
      .setPlaylist(listOf(data))
      .setCurrentMediaItemIndex(0)
      .setContentPositionMs(capped(position, item.durationUs))
      .setPlayWhenReady(playing || playback.state == "buffering", Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
      .setPlaybackState(
        when (playback.state) {
          "buffering" -> Player.STATE_BUFFERING
          "stopped" -> Player.STATE_IDLE
          else -> Player.STATE_READY
        },
      )
      .apply {
        // A phone call or another app took the audio for a moment: "paused, but not by the user".
        if (playback.state == "interrupted") {
          setPlayWhenReady(true, Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS)
          setPlaybackSuppressionReason(Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS)
        }
      }
      .build()
  }

  /**
   * The bar keeps moving on its own while playing, so without an update from JS (a looped song, say) it would run
   * past the end. Cap it at the duration. `PositionSupplier { … }` is a lambda standing in for a one-method
   * interface, like a Swift closure passed where a protocol with one method is expected.
   */
  private fun capped(position: PositionSupplier, durationUs: Long?): PositionSupplier {
    durationUs ?: return position
    val endMs = durationUs / 1000
    return PositionSupplier { minOf(position.get(), endMs) }
  }

  /** Turns `setCommands({ … })` into Player commands. A missing command is a missing button. */
  private fun availableCommands(hasItem: Boolean): Player.Commands {
    val c = commands
    return Player.Commands.Builder().apply {
      if (hasItem) {
        addAll(Player.COMMAND_GET_CURRENT_MEDIA_ITEM, Player.COMMAND_GET_TIMELINE, Player.COMMAND_GET_METADATA)
      }
      if (c.play || c.pause || c.togglePlayPause) add(Player.COMMAND_PLAY_PAUSE)
      if (c.stop) add(Player.COMMAND_STOP)
      if (c.next) addAll(Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
      if (c.previous) addAll(Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
      if (!c.skipForward.isNullOrEmpty()) add(Player.COMMAND_SEEK_FORWARD)
      if (!c.skipBackward.isNullOrEmpty()) add(Player.COMMAND_SEEK_BACK)
      if (c.seek) addAll(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, Player.COMMAND_SEEK_TO_DEFAULT_POSITION)
      if (!c.playbackRates.isNullOrEmpty()) add(Player.COMMAND_SET_SPEED_AND_PITCH)
      if (c.repeatMode != null) add(Player.COMMAND_SET_REPEAT_MODE)
      if (c.shuffleMode != null) add(Player.COMMAND_SET_SHUFFLE_MODE)
      add(Player.COMMAND_RELEASE)
    }.build()
  }

  // ---- Button presses. Each one goes to JS; nothing changes here until JS calls updatePlayback. ----
  // Returning a finished future says "done". Media3 keeps showing the old state until invalidateState().

  override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
    val c = commands
    val name = when {
      playWhenReady && c.play -> "play"
      !playWhenReady && c.pause -> "pause"
      c.togglePlayPause -> "togglePlayPause"
      playWhenReady -> "play"
      else -> "pause"
    }
    send(CommandEvent(name))
    return Futures.immediateVoidFuture()
  }

  override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
    val event = when (seekCommand) {
      Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> CommandEvent("next")
      Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> CommandEvent("previous")
      Player.COMMAND_SEEK_FORWARD ->
        CommandEvent("skipForward", interval = commands.skipForward?.firstOrNull() ?: 15.0)
      Player.COMMAND_SEEK_BACK ->
        CommandEvent("skipBackward", interval = commands.skipBackward?.firstOrNull() ?: 15.0)
      else -> CommandEvent("seek", position = maxOf(0L, positionMs) / 1000.0)
    }
    send(event)
    return Futures.immediateVoidFuture()
  }

  override fun handleStop(): ListenableFuture<*> {
    send(CommandEvent("stop"))
    return Futures.immediateVoidFuture()
  }

  override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
    send(CommandEvent("changePlaybackRate", rate = playbackParameters.speed.toDouble()))
    return Futures.immediateVoidFuture()
  }

  override fun handleSetRepeatMode(repeatMode: Int): ListenableFuture<*> {
    val mode = when (repeatMode) {
      Player.REPEAT_MODE_ONE -> "one"
      Player.REPEAT_MODE_ALL -> "all"
      else -> "off"
    }
    send(CommandEvent("changeRepeatMode", mode = mode))
    return Futures.immediateVoidFuture()
  }

  override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean): ListenableFuture<*> {
    send(CommandEvent("changeShuffleMode", mode = if (shuffleModeEnabled) "items" else "off"))
    return Futures.immediateVoidFuture()
  }

  override fun handleRelease(): ListenableFuture<*> = Futures.immediateVoidFuture()
}

/** What a notification / lock-screen / headphone button press becomes in JS. Same shape as iOS. */
data class CommandEvent(
  val command: String,
  val interval: Double? = null,
  val position: Double? = null,
  val rate: Double? = null,
  val mode: String? = null,
) {
  // `buildMap` + `?.let`: only put the keys that have a value, like the Swift `payload`.
  val payload: Map<String, Any>
    get() = buildMap {
      put("command", command)
      interval?.let { put("interval", it) }
      position?.let { put("position", it) }
      rate?.let { put("rate", it) }
      mode?.let { put("mode", it) }
    }
}
