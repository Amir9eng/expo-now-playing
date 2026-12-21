import ExpoModulesCore

public class ExpoNowPlayingModule: Module {
  // A plain `let`, not `lazy var`: Expo may call us from several threads at once, and `lazy` isn't thread-safe.
  private let controller = NowPlayingController(sink: CommandSink())

  public func definition() -> ModuleDefinition {
    Name("ExpoNowPlaying")

    // Lock screen, Control Center, headphones, CarPlay and Apple Watch buttons all arrive here.
    Events("onCommand")

    OnCreate {
      self.controller.sink.module = self
    }

    OnDestroy {
      // A reload in development destroys the module. Take our info off the lock screen with it.
      let controller = self.controller
      Task { @MainActor in controller.clear() }
    }

    Function("isModernAvailable") { () -> Bool in
      if #available(iOS 27.0, tvOS 27.0, *) { return true }
      return false
    }

    // Every call below hops to the main actor (`await`), where all the media work happens.
    // The Records are turned into plain Sendable values first, so the hop is data-race free.

    AsyncFunction("setBackend") { (name: String) async throws in
      try await self.controller.setPreference(name)
    }

    AsyncFunction("setNowPlaying") { (record: ItemRecord) async throws in
      let item = try NowPlayingItem(record)
      try await self.controller.setItem(item)
    }

    AsyncFunction("updatePlayback") { (record: PlaybackRecord) async throws in
      let playback = try PlaybackValue(record)
      await self.controller.setPlayback(playback)
    }

    AsyncFunction("setCommands") { (record: CommandsRecord) async throws in
      let commands = try CommandsValue(record)
      await self.controller.setCommands(commands)
    }

    AsyncFunction("requestPrimary") { () async throws -> Bool in
      try await self.controller.requestPrimary()
    }

    AsyncFunction("getStatus") { () async -> [String: Any] in
      await self.controller.status().payload
    }

    AsyncFunction("clear") { () async in
      await self.controller.clear()
    }
  }
}
