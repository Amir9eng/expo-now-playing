import Foundation
import MediaPlayer
import UIKit

/// The pre-iOS 27 way: one global dictionary (`nowPlayingInfo`) plus one global command center.
/// Used below iOS 27, or on any iOS when JS calls `setBackend('legacy')`.
///
/// Apple says mixing this with the new NowPlaying framework in one app is undefined behaviour,
/// so the controller only ever creates one of the two backends.
@MainActor
final class LegacyBackend: NowPlayingBackend {
  let name = "legacy"
  private let sink: CommandSink
  private var info: [String: Any] = [:]
  private var itemID: String?
  // Each `addTarget` returns a token. We keep them so `removeTarget` removes only OUR handlers,
  // not handlers another library in the same app may have added.
  private var targets: [(command: MPRemoteCommand, token: Any)] = []

  private var center: MPNowPlayingInfoCenter { .default() }
  private var commandCenter: MPRemoteCommandCenter { .shared() }

  init(sink: CommandSink) {
    self.sink = sink
  }

  func setItem(_ item: NowPlayingItem) async throws {
    var info: [String: Any] = [:]
    let (title, artist, album) = Self.labels(for: item)
    info[MPMediaItemPropertyTitle] = title
    info[MPMediaItemPropertyArtist] = artist
    info[MPMediaItemPropertyAlbumTitle] = album
    info[MPMediaItemPropertyComposer] = item.composer
    info[MPMediaItemPropertyGenre] = item.genre
    info[MPMediaItemPropertyReleaseDate] = item.releaseDate
    if item.kind == .podcast { info[MPMediaItemPropertyPodcastTitle] = item.show }
    if let isExplicit = item.isExplicit { info[MPMediaItemPropertyIsExplicit] = isExplicit }
    if let chapter = item.chapter {
      info[MPNowPlayingInfoPropertyChapterNumber] = chapter.current
      info[MPNowPlayingInfoPropertyChapterCount] = chapter.total
    }
    switch item.duration {
    case .finite(let seconds): info[MPMediaItemPropertyPlaybackDuration] = seconds
    case .live: info[MPNowPlayingInfoPropertyIsLiveStream] = true
    case .continuous, nil: break
    }
    info[MPNowPlayingInfoPropertyMediaType] = (item.isVideo ? MPNowPlayingInfoMediaType.video : .audio).rawValue
    // Keep the playback keys from the last updatePlayback(), so the bar doesn't jump to 0.
    for key in [MPNowPlayingInfoPropertyElapsedPlaybackTime, MPNowPlayingInfoPropertyPlaybackRate, MPNowPlayingInfoPropertyDefaultPlaybackRate] {
      info[key] = self.info[key]
    }

    self.info = info
    itemID = item.id
    center.nowPlayingInfo = info

    // Artwork loads after the text, so the text shows immediately.
    if let uri = item.artwork {
      let data = try await ArtworkLoader.data(from: uri)
      guard itemID == item.id, let image = UIImage(data: data) else { return }  // a newer item replaced this one
      self.info[MPMediaItemPropertyArtwork] = Self.artwork(for: image)
      center.nowPlayingInfo = self.info
    }
  }

  func setPlayback(_ playback: PlaybackValue) {
    if let elapsed = playback.elapsedTime { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
    // The old API has no "playing at rate X" state: rate 0 means paused.
    info[MPNowPlayingInfoPropertyPlaybackRate] = playback.state == .playing ? playback.rate : 0
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playback.defaultRate
    if itemID != nil { center.nowPlayingInfo = info }

    switch playback.state {
    case .playing: center.playbackState = .playing
    case .paused, .buffering: center.playbackState = .paused
    case .stopped: center.playbackState = .stopped
    case .interrupted: center.playbackState = .interrupted
    }
  }

  func setCommands(_ c: CommandsValue) {
    removeTargets()

    on(commandCenter.playCommand, c.play) { _ in CommandEvent(command: "play") }
    on(commandCenter.pauseCommand, c.pause) { _ in CommandEvent(command: "pause") }
    on(commandCenter.togglePlayPauseCommand, c.togglePlayPause) { _ in CommandEvent(command: "togglePlayPause") }
    on(commandCenter.stopCommand, c.stop) { _ in CommandEvent(command: "stop") }
    on(commandCenter.nextTrackCommand, c.next) { _ in CommandEvent(command: "next") }
    on(commandCenter.previousTrackCommand, c.previous) { _ in CommandEvent(command: "previous") }

    commandCenter.skipForwardCommand.preferredIntervals = (c.skipForward ?? [10]).map { NSNumber(value: $0) }
    on(commandCenter.skipForwardCommand, c.skipForward != nil) {
      CommandEvent(command: "skipForward", interval: ($0 as? MPSkipIntervalCommandEvent)?.interval)
    }
    commandCenter.skipBackwardCommand.preferredIntervals = (c.skipBackward ?? [10]).map { NSNumber(value: $0) }
    on(commandCenter.skipBackwardCommand, c.skipBackward != nil) {
      CommandEvent(command: "skipBackward", interval: ($0 as? MPSkipIntervalCommandEvent)?.interval)
    }
    on(commandCenter.changePlaybackPositionCommand, c.seek) {
      CommandEvent(command: "seek", position: ($0 as? MPChangePlaybackPositionCommandEvent)?.positionTime)
    }

    if let rates = c.playbackRates {
      commandCenter.changePlaybackRateCommand.supportedPlaybackRates = rates.map { NSNumber(value: $0) }
    }
    on(commandCenter.changePlaybackRateCommand, c.playbackRates != nil) {
      CommandEvent(command: "changePlaybackRate", rate: ($0 as? MPChangePlaybackRateCommandEvent).map { Double($0.playbackRate) })
    }

    if let mode = c.repeatMode { commandCenter.changeRepeatModeCommand.currentRepeatType = Self.repeatType(mode.current) }
    on(commandCenter.changeRepeatModeCommand, c.repeatMode != nil) {
      CommandEvent(command: "changeRepeatMode", mode: ($0 as? MPChangeRepeatModeCommandEvent).map { Self.name(of: $0.repeatType) })
    }
    if let mode = c.shuffleMode { commandCenter.changeShuffleModeCommand.currentShuffleType = Self.shuffleType(mode.current) }
    on(commandCenter.changeShuffleModeCommand, c.shuffleMode != nil) {
      CommandEvent(command: "changeShuffleMode", mode: ($0 as? MPChangeShuffleModeCommandEvent).map { Self.name(of: $0.shuffleType) })
    }
  }

  func requestPrimary() async throws -> Bool {
    itemID != nil  // the old API has no "primary" concept: an app with now-playing info is it
  }

  func status() -> NowPlayingStatus {
    NowPlayingStatus(backend: name, isActive: itemID != nil, isApplicationPrimary: itemID != nil, isSystemPrimary: false)
  }

  func clear() {
    removeTargets()
    info = [:]
    itemID = nil
    center.nowPlayingInfo = nil
    center.playbackState = .stopped
  }

  // MARK: - Helpers

  private func on(_ command: MPRemoteCommand, _ enabled: Bool, _ makeEvent: @escaping @Sendable (MPRemoteCommandEvent) -> CommandEvent) {
    command.isEnabled = enabled
    guard enabled else { return }
    let token = command.addTarget(handler: Self.handler(sink: sink, makeEvent: makeEvent))
    targets.append((command, token))
  }

  private func removeTargets() {
    for (command, token) in targets {
      command.removeTarget(token)
      command.isEnabled = false
    }
    targets.removeAll()
  }

  /// `nonisolated`: the closure is built outside the main actor, so Swift doesn't assume it runs there.
  /// MediaPlayer may call it from another thread; a main-actor closure would crash with a queue assertion.
  nonisolated private static func handler(
    sink: CommandSink, makeEvent: @escaping @Sendable (MPRemoteCommandEvent) -> CommandEvent
  ) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
    { event in
      sink.send(makeEvent(event))
      return .success
    }
  }

  /// Same reason: MediaPlayer calls this block on a background queue to get the image.
  nonisolated private static func artwork(for image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }

  /// The old API only has title / artist / album, so each kind maps its fields onto those three.
  private static func labels(for item: NowPlayingItem) -> (String, String?, String?) {
    switch item.kind {
    case .music: (item.title, item.artist, item.album)
    case .podcast: (item.title, item.show, nil)
    case .audiobook: (item.title, item.author, item.narrator.map { "Read by \($0)" })
    case .radio: (item.station ?? item.title, item.program, nil)
    case .movie: (item.title, nil, nil)
    case .tvEpisode: (item.title, item.show, nil)
    case .generic: (item.title, item.subtitle, nil)
    }
  }

  private static func repeatType(_ value: RepeatValue) -> MPRepeatType {
    switch value {
    case .off: .off
    case .one: .one
    case .all: .all
    }
  }

  private static func shuffleType(_ value: ShuffleValue) -> MPShuffleType {
    switch value {
    case .off: .off
    case .items: .items
    case .collections: .collections
    }
  }

  nonisolated private static func name(of type: MPRepeatType) -> String {
    switch type {
    case .one: "one"
    case .all: "all"
    default: "off"
    }
  }

  nonisolated private static func name(of type: MPShuffleType) -> String {
    switch type {
    case .items: "items"
    case .collections: "collections"
    default: "off"
    }
  }
}
