import ExpoModulesCore
import Foundation
import NowPlaying
import Observation

/// What Apple's `MediaSession` reads from. It must conform to `MediaSessionRepresentable`:
/// `id`, `content`, `playbackSnapshot` and `commands`.
///
/// `@Observable` lets the session see changes: when we assign `content` or `playbackSnapshot`,
/// the system UI updates by itself. There's no "push" call like the old API's `nowPlayingInfo = …`.
@available(iOS 27.0, tvOS 27.0, *)
@MainActor
@Observable
final class NowPlayingState: MediaSessionRepresentable {
  let id: String
  var content: (any MediaContentRepresentable)?
  var playbackSnapshot: MediaPlaybackSnapshot?
  var commands: [MediaCommand] = []

  init(id: String) {
    self.id = id
  }
}

@available(iOS 27.0, tvOS 27.0, *)
@MainActor
final class MediaSessionBackend: NowPlayingBackend {
  let name = "nowPlaying"
  private let sink: CommandSink
  private let state = NowPlayingState(id: "expo-now-playing")
  // Generic class: `MediaSession<NowPlayingState>` = "a session that reads from a NowPlayingState".
  private var session: MediaSession<NowPlayingState>?
  private var isPlaying = false

  init(sink: CommandSink) {
    self.sink = sink
  }

  func setItem(_ item: NowPlayingItem) async throws {
    state.content = Self.content(for: item)
    if session == nil {
      // Creating the session is what makes the app show up in Now Playing. Keep a strong
      // reference: when the session is released, it ends.
      let session = MediaSession(state)
      self.session = session
      try? await session.requestToBecomeApplicationPrimary()  // best effort: become this app's main session
    }
    await claimSystemPrimaryIfPlaying()
  }

  func setPlayback(_ playback: PlaybackValue) {
    let mediaState: MediaPlaybackSnapshot.PlaybackState
    switch playback.state {
    case .playing: mediaState = .playing(rate: Float(playback.rate))
    case .paused: mediaState = .paused
    case .stopped: mediaState = .stopped
    case .buffering: mediaState = .buffering
    case .interrupted: mediaState = .interrupted
    }
    // elapsedTime + timestamp: the system moves the progress bar forward on its own at `rate`,
    // so JS only needs to update on play, pause, seek and rate changes, not every second.
    state.playbackSnapshot = MediaPlaybackSnapshot(
      state: mediaState,
      defaultPlaybackRate: Float(playback.defaultRate),
      elapsedTime: playback.elapsedTime,
      timestamp: Date()
    )
    let wasPlaying = isPlaying
    isPlaying = playback.state == .playing
    if isPlaying, !wasPlaying {
      Task { await claimSystemPrimaryIfPlaying() }
    }
  }

  /// Being the *app's* primary session isn't enough: Apple only shows the *system* primary session on the
  /// lock screen and in Control Center. So we ask for that whenever playback starts, like the old API did by itself.
  /// Best effort: it has no effect in the background, and always fails in the iOS 27 Simulator.
  private func claimSystemPrimaryIfPlaying() async {
    guard isPlaying, let session, !session.isSystemPrimary else { return }
    try? await session.requestToBecomeSystemPrimary()
  }

  func setCommands(_ commands: CommandsValue) {
    state.commands = Self.mediaCommands(for: commands, sink: sink)
  }

  func requestPrimary() async throws -> Bool {
    guard let session else { return false }
    if session.isSystemPrimary { return true }
    do {
      // Makes this the app's primary session and the system's active one.
      try await session.requestToBecomeSystemPrimary()
    } catch let error as MediaSessionError {
      throw Self.exception(for: error)
    }
    return session.isSystemPrimary
  }

  func status() -> NowPlayingStatus {
    NowPlayingStatus(
      backend: name,
      isActive: session != nil,
      isApplicationPrimary: session?.isApplicationPrimary ?? false,
      isSystemPrimary: session?.isSystemPrimary ?? false
    )
  }

  func clear() {
    session = nil  // releasing the session ends it
    state.content = nil
    state.playbackSnapshot = nil
    isPlaying = false
  }

  // MARK: - Mapping

  private static func content(for item: NowPlayingItem) -> any MediaContentRepresentable {
    let type: MediaType = item.isVideo ? .video : .audio
    let duration: MediaDuration? = item.duration.map {
      switch $0 {
      case .finite(let seconds): return .finite(seconds)
      case .live: return .live
      case .continuous: return .continuous
      }
    }
    let artwork = item.artwork.map(Self.artwork(from:))

    // `any MediaContentRepresentable`: one variable that can hold any of Apple's 8 content structs.
    var content: any MediaContentRepresentable
    switch item.kind {
    case .music:
      var music = MusicContent(
        id: item.id, songTitle: item.title, artistName: item.artist ?? "", albumName: item.album ?? "",
        type: type, duration: duration, artwork: artwork)
      music.composer = item.composer
      music.isrc = item.isrc
      content = music
    case .podcast:
      content = PodcastContent(
        id: item.id, episodeTitle: item.title, showName: item.show ?? "", releaseDate: item.releaseDate,
        type: type, duration: duration, artwork: artwork)
    case .audiobook:
      var book = BookContent(
        id: item.id, title: item.title, authorName: item.author ?? "", narratorName: item.narrator,
        type: type, duration: duration, artwork: artwork)
      book.chapter = item.chapter
      content = book
    case .radio:
      content = RadioContent(
        id: item.id, stationName: item.station ?? item.title, programName: item.program,
        type: type, duration: duration ?? .live, artwork: artwork)
    case .movie:
      content = MovieContent(id: item.id, title: item.title, duration: duration, artwork: artwork)
    case .tvEpisode:
      content = TVShowContent(
        id: item.id, episodeTitle: item.title, showName: item.show ?? "", duration: duration, artwork: artwork)
    case .generic:
      content = GenericContent(
        id: item.id, title: item.title, subtitle: item.subtitle, type: type, duration: duration, artwork: artwork)
    }
    // These three live on the protocol itself (`{ get set }`), so we can set them once for every kind.
    content.genre = item.genre
    content.isExplicit = item.isExplicit
    return content
  }

  /// Apple asks for the image lazily, at the size it needs, only when it's about to show it.
  private static func artwork(from uri: String) -> Artwork {
    Artwork(id: uri) { _ in
      try ArtworkRepresentation(data: try await ArtworkLoader.data(from: uri))
    }
  }

  /// Each command carries its own handler closure. The system calls it when the user taps the button.
  private static func mediaCommands(for c: CommandsValue, sink: CommandSink) -> [MediaCommand] {
    var list: [MediaCommand] = []
    if c.play { list.append(.play { sink.send(CommandEvent(command: "play")) }) }
    if c.pause { list.append(.pause { sink.send(CommandEvent(command: "pause")) }) }
    if c.togglePlayPause { list.append(.togglePlayPause { sink.send(CommandEvent(command: "togglePlayPause")) }) }
    if c.stop { list.append(.stop { sink.send(CommandEvent(command: "stop")) }) }
    if c.next { list.append(.next { sink.send(CommandEvent(command: "next")) }) }
    if c.previous { list.append(.previous { sink.send(CommandEvent(command: "previous")) }) }
    if let intervals = c.skipForward {
      list.append(.skipForward(preferredIntervals: intervals) { sink.send(CommandEvent(command: "skipForward", interval: $0)) })
    }
    if let intervals = c.skipBackward {
      list.append(.skipBackward(preferredIntervals: intervals) { sink.send(CommandEvent(command: "skipBackward", interval: $0)) })
    }
    if c.seek {
      list.append(.seekToPosition { sink.send(CommandEvent(command: "seek", position: $0)) })
    }
    if let rates = c.playbackRates {
      list.append(.changePlaybackRate(supported: rates.map { Float($0) }) {
        sink.send(CommandEvent(command: "changePlaybackRate", rate: Double($0)))
      })
    }
    if let mode = c.repeatMode {
      list.append(.changeRepeatMode(current: repeatMode(mode.current), supported: mode.supported?.map(repeatMode)) {
        sink.send(CommandEvent(command: "changeRepeatMode", mode: name(of: $0)))
      })
    }
    if let mode = c.shuffleMode {
      list.append(.changeShuffleMode(current: shuffleMode(mode.current), supported: mode.supported?.map(shuffleMode)) {
        sink.send(CommandEvent(command: "changeShuffleMode", mode: name(of: $0)))
      })
    }
    return list
  }

  private static func repeatMode(_ value: RepeatValue) -> MediaCommand.RepeatMode {
    switch value {
    case .off: .off
    case .one: .one
    case .all: .all
    }
  }

  private static func shuffleMode(_ value: ShuffleValue) -> MediaCommand.ShuffleMode {
    switch value {
    case .off: .off
    case .items: .items
    case .collections: .collections
    }
  }

  private static func name(of mode: MediaCommand.RepeatMode) -> String {
    switch mode {
    case .off: "off"
    case .one: "one"
    case .all: "all"
    @unknown default: "off"
    }
  }

  private static func name(of mode: MediaCommand.ShuffleMode) -> String {
    switch mode {
    case .off: "off"
    case .items: "items"
    case .collections: "collections"
    @unknown default: "off"
    }
  }

  private static func exception(for error: MediaSessionError) -> Exception {
    switch error {
    case .sessionInvalidated: SessionInvalidatedException()
    default: NowPlayingFailedException(String(describing: error))
    }
  }
}
