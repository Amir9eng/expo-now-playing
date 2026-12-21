import ExpoModulesCore
import Foundation

// Records = what JS sends us. Expo fills them from plain JS objects; missing keys keep the defaults.
// The TypeScript wrapper (src/index.ts) has already turned friendly values ('live', `true`) into these shapes.

struct ChapterRecord: Record {
  @Field var current: Int = 0
  @Field var total: Int = 0
}

struct ItemRecord: Record {
  @Field var id: String = ""
  @Field var kind: String = "generic"  // music, podcast, audiobook, radio, movie, tvEpisode, generic
  @Field var title: String = ""
  @Field var subtitle: String? = nil
  @Field var artist: String? = nil
  @Field var album: String? = nil
  @Field var composer: String? = nil
  @Field var isrc: String? = nil
  @Field var show: String? = nil
  @Field var author: String? = nil
  @Field var narrator: String? = nil
  @Field var chapter: ChapterRecord? = nil
  @Field var station: String? = nil
  @Field var program: String? = nil
  @Field var releaseDate: Double? = nil      // ms since 1970, like JS Date.getTime()
  @Field var duration: Double? = nil         // seconds, when durationKind == "finite"
  @Field var durationKind: String? = nil     // finite, live, continuous
  @Field var mediaType: String? = nil        // audio, video
  @Field var artwork: String? = nil          // file://, https:// or data: URI
  @Field var genre: String? = nil
  @Field var isExplicit: Bool? = nil
}

struct PlaybackRecord: Record {
  @Field var state: String = "paused"  // playing, paused, stopped, buffering, interrupted
  @Field var rate: Double = 1
  @Field var defaultRate: Double = 1
  @Field var elapsedTime: Double? = nil
}

struct ModeRecord: Record {
  @Field var current: String = "off"
  @Field var supported: [String]? = nil
}

struct CommandsRecord: Record {
  @Field var play: Bool = false
  @Field var pause: Bool = false
  @Field var togglePlayPause: Bool = false
  @Field var stop: Bool = false
  @Field var next: Bool = false
  @Field var previous: Bool = false
  @Field var skipForward: [Double]? = nil   // nil = off, otherwise the intervals in seconds
  @Field var skipBackward: [Double]? = nil
  @Field var seek: Bool = false
  @Field var playbackRates: [Double]? = nil
  @Field var repeatMode: ModeRecord? = nil
  @Field var shuffleMode: ModeRecord? = nil
}

// MARK: - Plain values
//
// Records are reference-backed (`@Field` is a class inside), so they aren't `Sendable`.
// We copy them into these small structs before hopping to the main actor. Structs made of
// Strings, numbers and arrays are `Sendable` for free, so the compiler knows the hop is safe.

enum ItemKind: String, Sendable {
  case music, podcast, audiobook, radio, movie, tvEpisode, generic
}

enum DurationValue: Sendable, Equatable {
  case finite(Double)
  case live
  case continuous
}

struct NowPlayingItem: Sendable {
  var id: String
  var kind: ItemKind
  var title: String
  var subtitle: String?
  var artist: String?
  var album: String?
  var composer: String?
  var isrc: String?
  var show: String?
  var author: String?
  var narrator: String?
  var chapter: (current: Int, total: Int)?
  var station: String?
  var program: String?
  var releaseDate: Date?
  var duration: DurationValue?
  var isVideo: Bool
  var artwork: String?
  var genre: String?
  var isExplicit: Bool?

  init(_ r: ItemRecord) throws {
    guard let kind = ItemKind(rawValue: r.kind) else { throw InvalidItemException("unknown kind '\(r.kind)'") }
    guard !r.id.isEmpty else { throw InvalidItemException("`id` is required") }
    switch kind {
    case .radio:
      guard r.station?.isEmpty == false else { throw InvalidItemException("a radio item needs `station`") }
    default:
      guard !r.title.isEmpty else { throw InvalidItemException("a \(kind.rawValue) item needs `title`") }
    }

    id = r.id
    self.kind = kind
    title = r.title
    subtitle = r.subtitle
    artist = r.artist
    album = r.album
    composer = r.composer
    isrc = r.isrc
    show = r.show
    author = r.author
    narrator = r.narrator
    chapter = r.chapter.map { ($0.current, $0.total) }
    station = r.station
    program = r.program
    releaseDate = r.releaseDate.map { Date(timeIntervalSince1970: $0 / 1000) }
    switch r.durationKind {
    case "live": duration = .live
    case "continuous": duration = .continuous
    default: duration = r.duration.map { .finite(max(0, $0)) }
    }
    // Movies and TV episodes are video unless the app says otherwise.
    isVideo = r.mediaType.map { $0 == "video" } ?? (kind == .movie || kind == .tvEpisode)
    artwork = r.artwork
    genre = r.genre
    isExplicit = r.isExplicit
  }
}

enum PlaybackState: String, Sendable {
  case playing, paused, stopped, buffering, interrupted
}

struct PlaybackValue: Sendable {
  var state: PlaybackState
  var rate: Double
  var defaultRate: Double
  var elapsedTime: Double?

  init(_ r: PlaybackRecord) throws {
    guard let state = PlaybackState(rawValue: r.state) else { throw InvalidPlaybackException("unknown state '\(r.state)'") }
    guard r.rate > 0, r.defaultRate > 0 else { throw InvalidPlaybackException("rates must be greater than 0") }
    self.state = state
    rate = r.rate
    defaultRate = r.defaultRate
    elapsedTime = r.elapsedTime.map { max(0, $0) }
  }
}

enum RepeatValue: String, Sendable, CaseIterable { case off, one, all }
enum ShuffleValue: String, Sendable, CaseIterable { case off, items, collections }

/// A generic helper: works for any enum backed by a String (`RepeatValue`, `ShuffleValue`).
/// `T: RawRepresentable` is the constraint, `T.RawValue == String` narrows it further.
func parseMode<T: RawRepresentable & CaseIterable>(_ record: ModeRecord?, as _: T.Type) throws -> (current: T, supported: [T]?)?
where T.RawValue == String {
  guard let record else { return nil }
  func one(_ name: String) throws -> T {
    guard let value = T(rawValue: name) else {
      let allowed = T.allCases.map(\.rawValue).joined(separator: ", ")
      throw InvalidCommandsException("unknown mode '\(name)', use: \(allowed)")
    }
    return value
  }
  return (try one(record.current), try record.supported?.map(one))
}

struct CommandsValue: Sendable {
  var play = false
  var pause = false
  var togglePlayPause = false
  var stop = false
  var next = false
  var previous = false
  var skipForward: [Double]?
  var skipBackward: [Double]?
  var seek = false
  var playbackRates: [Double]?
  var repeatMode: (current: RepeatValue, supported: [RepeatValue]?)?
  var shuffleMode: (current: ShuffleValue, supported: [ShuffleValue]?)?

  init() {}

  init(_ r: CommandsRecord) throws {
    for list in [r.skipForward, r.skipBackward, r.playbackRates].compactMap({ $0 }) where list.isEmpty || list.contains(where: { $0 <= 0 }) {
      throw InvalidCommandsException("skip intervals and playback rates must be non-empty and greater than 0")
    }
    play = r.play
    pause = r.pause
    togglePlayPause = r.togglePlayPause
    stop = r.stop
    next = r.next
    previous = r.previous
    skipForward = r.skipForward
    skipBackward = r.skipBackward
    seek = r.seek
    playbackRates = r.playbackRates
    repeatMode = try parseMode(r.repeatMode, as: RepeatValue.self)
    shuffleMode = try parseMode(r.shuffleMode, as: ShuffleValue.self)
  }
}

/// What a lock-screen / Control Center / headphone button press becomes in JS.
struct CommandEvent: Sendable {
  var command: String
  var interval: Double? = nil
  var position: Double? = nil
  var rate: Double? = nil
  var mode: String? = nil

  var payload: [String: Any] {
    var dict: [String: Any] = ["command": command]
    if let interval { dict["interval"] = interval }
    if let position { dict["position"] = position }
    if let rate { dict["rate"] = rate }
    if let mode { dict["mode"] = mode }
    return dict
  }
}
