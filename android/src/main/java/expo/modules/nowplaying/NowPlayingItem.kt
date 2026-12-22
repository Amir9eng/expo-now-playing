package expo.modules.nowplaying

import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import java.util.Calendar

/**
 * What's playing, checked and ready for Media3. A `data class` is like a Swift struct: equality and copy for free.
 */
data class NowPlayingItem(
  val id: String,
  val mediaItem: MediaItem,
  /** Microseconds, or null for a live or endless stream. Media3 counts in µs and ms; JS and iOS in seconds. */
  val durationUs: Long?,
  val isLive: Boolean,
  /** Loaded separately by ArtworkLoader, so the text shows first, like on iOS. */
  val artwork: String?,
)

private val KINDS = setOf("music", "podcast", "audiobook", "radio", "movie", "tvEpisode", "generic")

/** Builds the item from what JS sent, with the same rules as iOS. */
fun ItemRecord.toItem(): NowPlayingItem {
  if (id.isBlank()) throw InvalidItemException("The item needs an id.")
  if (kind !in KINDS) throw InvalidItemException("'$kind' isn't a kind. Use one of: ${KINDS.joinToString()}.")

  // `when` is Kotlin's `switch`, and it returns a value, like Swift's `switch` expressions.
  val title = when (kind) {
    "radio" -> station?.takeIf { it.isNotBlank() } ?: throw InvalidItemException("A radio item needs a station.")
    else -> title.takeIf { it.isNotBlank() } ?: throw InvalidItemException("The item needs a title.")
  }
  // The second line under the title, like iOS shows it for each kind.
  val second = when (kind) {
    "music" -> artist
    "podcast", "tvEpisode" -> show
    "audiobook" -> author
    "radio" -> program
    "generic" -> subtitle
    else -> null
  }

  val duration = duration
  val finite = durationKind == "finite" || (durationKind == null && duration != null)
  if (finite && (duration == null || duration < 0 || duration.isNaN())) {
    throw InvalidItemException("duration must be 0 or more seconds.")
  }

  val metadata = MediaMetadata.Builder()
    .setTitle(title)
    .setDisplayTitle(title)
    .setArtist(second)
    .setSubtitle(second)
    .setAlbumTitle(album)
    .setComposer(composer)
    .setWriter(author)
    .setGenre(genre)
    .setMediaType(mediaType(kind))
    .setIsPlayable(true)
    .setIsBrowsable(false)
    .apply {
      // `apply` runs the block with the builder as `this`: handy for the optional parts.
      // No setArtworkUri: System UI (another app) would try to open the URI itself and can't read our files.
      chapter?.let {
        setTrackNumber(it.current)
        setTotalTrackCount(it.total)
      }
      releaseDate?.let {
        val day = Calendar.getInstance().apply { timeInMillis = it.toLong() }
        setReleaseYear(day.get(Calendar.YEAR))
        setReleaseMonth(day.get(Calendar.MONTH) + 1)
        setReleaseDay(day.get(Calendar.DAY_OF_MONTH))
      }
    }
    .build()

  return NowPlayingItem(
    id = id,
    mediaItem = MediaItem.Builder().setMediaId(id).setMediaMetadata(metadata).build(),
    durationUs = if (finite) (duration!! * 1_000_000).toLong() else null,
    isLive = durationKind == "live",
    artwork = artwork?.takeIf { it.isNotBlank() },
  )
}

private fun mediaType(kind: String): Int? = when (kind) {
  "music" -> MediaMetadata.MEDIA_TYPE_MUSIC
  "podcast" -> MediaMetadata.MEDIA_TYPE_PODCAST_EPISODE
  "audiobook" -> MediaMetadata.MEDIA_TYPE_AUDIO_BOOK_CHAPTER
  "radio" -> MediaMetadata.MEDIA_TYPE_RADIO_STATION
  "movie" -> MediaMetadata.MEDIA_TYPE_MOVIE
  "tvEpisode" -> MediaMetadata.MEDIA_TYPE_VIDEO
  else -> null
}
