import ExpoModulesCore

// JS `error.code` comes from the class name: InvalidItemException → "ERR_INVALID_ITEM".

final class InvalidItemException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Invalid now-playing item: \(param)." }
}

final class InvalidPlaybackException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Invalid playback update: \(param)." }
}

final class InvalidCommandsException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Invalid commands: \(param)." }
}

final class InvalidBackendException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Unknown backend '\(param)'. Use 'auto' or 'legacy'." }
}

final class BackendInUseException: Exception, @unchecked Sendable {
  override var reason: String { "The backend can only be changed before the first setNowPlaying(), or after clear()." }
}

final class InvalidArtworkException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Can't load artwork from '\(param)'. Use a file://, https:// or data: URI." }
}

final class SessionInvalidatedException: Exception, @unchecked Sendable {
  override var reason: String { "The system ended the now-playing session. Call setNowPlaying() again." }
}

final class NowPlayingFailedException: GenericException<String>, @unchecked Sendable {
  override var reason: String { "Now Playing failed: \(param)" }
}
