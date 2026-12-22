package expo.modules.nowplaying

import expo.modules.kotlin.exception.CodedException
import expo.modules.kotlin.records.Field
import expo.modules.kotlin.records.Record

// What JS sends in, the same shapes as ios/NowPlayingRecords.swift. A `Record` turns a JS object into a Kotlin
// class, and checks the types on the way. `var x: String? = null` is Swift's `var x: String? = nil`.

class ChapterRecord : Record {
  @Field var current: Int = 0
  @Field var total: Int = 0
}

class ItemRecord : Record {
  @Field var id: String = ""
  @Field var kind: String = "generic"
  @Field var title: String = ""
  @Field var subtitle: String? = null
  @Field var artist: String? = null
  @Field var album: String? = null
  @Field var composer: String? = null
  @Field var isrc: String? = null
  @Field var show: String? = null
  @Field var author: String? = null
  @Field var narrator: String? = null
  @Field var chapter: ChapterRecord? = null
  @Field var station: String? = null
  @Field var program: String? = null
  @Field var releaseDate: Double? = null
  @Field var duration: Double? = null
  @Field var durationKind: String? = null
  @Field var mediaType: String? = null
  @Field var artwork: String? = null
  @Field var genre: String? = null
  @Field var isExplicit: Boolean? = null
}

class PlaybackRecord : Record {
  @Field var state: String = "paused"
  @Field var rate: Double = 1.0
  @Field var defaultRate: Double = 1.0
  @Field var elapsedTime: Double? = null
}

class ModeRecord : Record {
  @Field var current: String = "off"
  @Field var supported: List<String>? = null
}

class CommandsRecord : Record {
  @Field var play: Boolean = false
  @Field var pause: Boolean = false
  @Field var togglePlayPause: Boolean = false
  @Field var stop: Boolean = false
  @Field var next: Boolean = false
  @Field var previous: Boolean = false
  @Field var skipForward: List<Double>? = null
  @Field var skipBackward: List<Double>? = null
  @Field var seek: Boolean = false
  @Field var playbackRates: List<Double>? = null
  @Field var repeatMode: ModeRecord? = null
  @Field var shuffleMode: ModeRecord? = null
}

// Errors. JS `error.code` is the first argument, the same codes as on iOS.

class InvalidItemException(reason: String) : CodedException("ERR_INVALID_ITEM", reason, null)

class InvalidPlaybackException(reason: String) : CodedException("ERR_INVALID_PLAYBACK", reason, null)

class InvalidCommandsException(reason: String) : CodedException("ERR_INVALID_COMMANDS", reason, null)

class InvalidArtworkException(uri: String) :
  CodedException("ERR_INVALID_ARTWORK", "Can't load artwork from '$uri'. Use a file://, https:// or data: URI.", null)

class InvalidBackendException(name: String) :
  CodedException("ERR_INVALID_BACKEND", "'$name' isn't a backend. Use 'auto' or 'legacy'.", null)

// Checks, with the same rules and messages as iOS. They run before anything changes, so a bad call changes nothing.

private val STATES = setOf("playing", "paused", "stopped", "buffering", "interrupted")
private val REPEAT = listOf("off", "one", "all")
private val SHUFFLE = listOf("off", "items", "collections")

fun PlaybackRecord.validated(): PlaybackRecord = apply {
  if (state !in STATES) throw InvalidPlaybackException("unknown state '$state'")
  if (rate <= 0 || defaultRate <= 0) throw InvalidPlaybackException("rates must be greater than 0")
  elapsedTime = elapsedTime?.coerceAtLeast(0.0)
}

fun CommandsRecord.validated(): CommandsRecord = apply {
  // `listOfNotNull` drops the nulls, like Swift's `compactMap { $0 }`.
  for (list in listOfNotNull(skipForward, skipBackward, playbackRates)) {
    if (list.isEmpty() || list.any { it <= 0 }) {
      throw InvalidCommandsException("skip intervals and playback rates must be non-empty and greater than 0")
    }
  }
  checkMode(repeatMode, REPEAT)
  checkMode(shuffleMode, SHUFFLE)
}

private fun checkMode(mode: ModeRecord?, allowed: List<String>) {
  mode ?: return
  for (name in listOf(mode.current) + (mode.supported ?: emptyList())) {
    if (name !in allowed) throw InvalidCommandsException("unknown mode '$name', use: ${allowed.joinToString()}")
  }
}
