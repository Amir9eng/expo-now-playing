import ExpoModulesCore
import Foundation

/// The contract both implementations follow:
///   - `MediaSessionBackend`: Apple's new NowPlaying framework (iOS 27+)
///   - `LegacyBackend`: MPNowPlayingInfoCenter + MPRemoteCommandCenter (any iOS)
/// The controller only talks to this protocol, so it never cares which one is running.
///
/// `@MainActor`: everything here touches system media UI, which Apple requires on the main thread.
/// `AnyObject`: only classes can conform, so we can keep one shared instance.
@MainActor
protocol NowPlayingBackend: AnyObject {
  var name: String { get }
  func setItem(_ item: NowPlayingItem) async throws
  func setPlayback(_ playback: PlaybackValue)
  func setCommands(_ commands: CommandsValue)
  func requestPrimary() async throws -> Bool
  func status() -> NowPlayingStatus
  func clear()
}

struct NowPlayingStatus: Sendable {
  var backend: String
  var isActive: Bool
  var isApplicationPrimary: Bool
  var isSystemPrimary: Bool

  var payload: [String: Any] {
    ["backend": backend, "isActive": isActive, "isApplicationPrimary": isApplicationPrimary, "isSystemPrimary": isSystemPrimary]
  }
}

/// Forwards remote commands to JS.
///
/// The system calls command handlers from its own threads, so whatever they capture must be `Sendable`.
/// The module itself isn't, so we hold it `weak` inside this tiny class and promise the compiler
/// (`@unchecked`) that it's safe: `module` is set once in `OnCreate`, and `sendEvent` is thread-safe.
final class CommandSink: @unchecked Sendable {
  weak var module: Module?

  func send(_ event: CommandEvent) {
    module?.sendEvent("onCommand", event.payload)
  }
}

/// The controller picks a backend on first use and keeps it.
@MainActor
final class NowPlayingController {
  // `nonisolated let` + Sendable type: readable from any thread without `await`.
  nonisolated let sink: CommandSink
  private var backend: NowPlayingBackend?
  private var preference = "auto"
  // Remembered so a backend created later (or after clear()) starts with what JS already set.
  private var commands = CommandsValue()

  // `nonisolated`: the module creates us from any thread. We only store a constant here, so it's safe.
  nonisolated init(sink: CommandSink) {
    self.sink = sink
  }

  var backendName: String {
    if let backend { return backend.name }
    return Self.prefersModern(preference) ? "nowPlaying" : "legacy"
  }

  func setPreference(_ name: String) throws {
    guard name == "auto" || name == "legacy" else { throw InvalidBackendException(name) }
    guard backend == nil else { throw BackendInUseException() }
    preference = name
  }

  func setItem(_ item: NowPlayingItem) async throws {
    try await current().setItem(item)
  }

  func setPlayback(_ playback: PlaybackValue) {
    current().setPlayback(playback)
  }

  func setCommands(_ commands: CommandsValue) {
    self.commands = commands
    backend?.setCommands(commands)
  }

  func requestPrimary() async throws -> Bool {
    try await current().requestPrimary()
  }

  func status() -> NowPlayingStatus {
    backend?.status()
      ?? NowPlayingStatus(backend: backendName, isActive: false, isApplicationPrimary: false, isSystemPrimary: false)
  }

  func clear() {
    backend?.clear()
    backend = nil
  }

  private func current() -> NowPlayingBackend {
    if let backend { return backend }
    let created: NowPlayingBackend
    if #available(iOS 27.0, tvOS 27.0, *), Self.prefersModern(preference) {
      created = MediaSessionBackend(sink: sink)
    } else {
      created = LegacyBackend(sink: sink)
    }
    created.setCommands(commands)
    backend = created
    return created
  }

  private static func prefersModern(_ preference: String) -> Bool {
    guard preference == "auto" else { return false }
    if #available(iOS 27.0, tvOS 27.0, *) { return true }
    return false
  }
}

/// Loads artwork bytes from a URI. `nonisolated` + `static`: runs on any thread, no shared state.
enum ArtworkLoader {
  static func data(from uri: String) async throws -> Data {
    guard let url = URL(string: uri), let scheme = url.scheme?.lowercased() else { throw InvalidArtworkException(uri) }
    switch scheme {
    case "file", "data":
      // Data(contentsOf:) blocks, so run it off the caller's thread.
      return try await Task.detached { try Data(contentsOf: url) }.value
    case "http", "https":
      let (data, response) = try await URLSession.shared.data(from: url)
      if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        throw InvalidArtworkException(uri)
      }
      return data
    default:
      throw InvalidArtworkException(uri)
    }
  }
}
