# Changelog

## 0.1.1

- README: add a screenshot of the lock screen player. No code changes.

## 0.1.0

First release.

- `setNowPlaying(item)` for music, podcasts, audiobooks, radio, movies, TV episodes and generic media, with artwork from `file://`, `https://` or `data:` URIs.
- `updatePlayback({ state, elapsedTime, rate })`, `setCommands(commands)`, `addCommandListener(listener)`, `clear()`, `getStatus()`, `requestPrimary()`, `setBackend()`, `getBackend()`, `isAvailable()`.
- Remote commands: play, pause, toggle, stop, next, previous, skip forward and back (with intervals), seek, playback rate, repeat and shuffle.
- iOS 27+: Apple's NowPlaying framework (`MediaSession`). iOS 16.4–26: `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`.
- Error codes: `ERR_INVALID_ITEM`, `ERR_INVALID_PLAYBACK`, `ERR_INVALID_COMMANDS`, `ERR_INVALID_ARTWORK`, `ERR_INVALID_BACKEND`, `ERR_BACKEND_IN_USE`, `ERR_SESSION_INVALIDATED`, `ERR_NOW_PLAYING_FAILED`, `ERR_UNAVAILABLE`.
