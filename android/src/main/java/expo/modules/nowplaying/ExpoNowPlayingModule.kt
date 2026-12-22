package expo.modules.nowplaying

import android.content.Context
import androidx.media3.common.util.UnstableApi
import expo.modules.kotlin.exception.Exceptions
import expo.modules.kotlin.functions.Coroutine
import expo.modules.kotlin.functions.Queues
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The JS-facing side: the same functions as ios/ExpoNowPlayingModule.swift.
 *
 * Every function runs on the main thread (`.runOnQueue(Queues.MAIN)`), because Media3 wants its player and session
 * used from one thread. It's like the `@MainActor` hop on iOS.
 */
@UnstableApi
class ExpoNowPlayingModule : Module() {
  private val context: Context
    get() = appContext.reactContext ?: throw Exceptions.ReactContextLost()

  override fun definition() = ModuleDefinition {
    Name("ExpoNowPlaying")

    Events("onCommand")

    OnCreate {
      NowPlaying.send = { event -> sendEvent("onCommand", event.payload) }
    }

    OnDestroy {
      NowPlaying.send = null
    }

    // There's no newer/older API pair on Android like iOS 27's MediaSession vs MPNowPlayingInfoCenter.
    Function("isModernAvailable") { false }

    // One backend (Media3), so this only checks the name, for the same errors as iOS.
    AsyncFunction("setBackend") { name: String ->
      if (name != "auto" && name != "legacy") throw InvalidBackendException(name)
    }

    // A coroutine (Kotlin's async/await): the text goes up at once on the main thread, then the artwork loads
    // in the background, and the promise resolves when both are done. Same order as on iOS.
    AsyncFunction("setNowPlaying") Coroutine { record: ItemRecord ->
      val item = record.toItem()
      withContext(Dispatchers.Main) {
        NowPlaying.player.setItem(item)
        NowPlaying.connect(context)
      }
      item.artwork?.let { uri ->
        val bytes = ArtworkLoader.load(uri)
        withContext(Dispatchers.Main) { NowPlaying.player.setArtwork(item.id, bytes) }
      }
    }

    AsyncFunction("updatePlayback") { record: PlaybackRecord ->
      NowPlaying.player.setPlayback(record.validated())
    }.runOnQueue(Queues.MAIN)

    AsyncFunction("setCommands") { record: CommandsRecord ->
      NowPlaying.setCommands(record.validated())
    }.runOnQueue(Queues.MAIN)

    // Android has no "primary app" to ask for: the newest active media session wins on its own.
    AsyncFunction("requestPrimary") { NowPlaying.player.item != null }.runOnQueue(Queues.MAIN)

    AsyncFunction("getStatus") {
      val active = NowPlaying.player.item != null
      mapOf(
        "backend" to "media3",
        "isActive" to active,
        "isApplicationPrimary" to active,
        "isSystemPrimary" to false,
      )
    }.runOnQueue(Queues.MAIN)

    AsyncFunction("clear") { NowPlaying.clear(context) }.runOnQueue(Queues.MAIN)
  }
}
