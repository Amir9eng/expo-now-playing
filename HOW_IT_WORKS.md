# How expo-now-playing works

Notes for reading the Swift code (sections 1–9) and the Kotlin code (sections 10–16). Each section points to a file in `ios/` or `android/`, and has a JS or Swift equivalent where it helps.

## 1. The big picture

```
JS: setNowPlaying(item) ──▶ ExpoNowPlayingModule ──▶ NowPlayingController ──▶ backend
                                                                              ├─ MediaSessionBackend (iOS 27)
                                                                              └─ LegacyBackend       (older iOS)

Lock screen tap ──▶ backend's handler closure ──▶ CommandSink ──▶ sendEvent("onCommand") ──▶ JS listener
```

The module is thin. It converts JS objects into Swift values, then hands them to the controller. The controller picks one backend and keeps it.

## 2. Protocols: one interface, two implementations (`NowPlayingBackend.swift`)

```swift
@MainActor
protocol NowPlayingBackend: AnyObject {
  func setItem(_ item: NowPlayingItem) async throws
  func setPlayback(_ playback: PlaybackValue)
  ...
}
```

A **protocol** is a TypeScript `interface`. `MediaSessionBackend` and `LegacyBackend` both conform, so the controller stores `NowPlayingBackend?` and never checks which one it has.

- `AnyObject`: only classes can conform. We need one shared instance that keeps state, not a copied struct.
- `@MainActor` on the protocol: every conforming type runs on the main thread. Apple requires that for system media UI.

JS equivalent:

```ts
interface NowPlayingBackend { setItem(item: Item): Promise<void>; ... }
const backend: NowPlayingBackend = isIOS27 ? new MediaSessionBackend() : new LegacyBackend();
```

## 3. `#available` picks the backend at runtime

```swift
if #available(iOS 27.0, tvOS 27.0, *), Self.prefersModern(preference) {
  created = MediaSessionBackend(sink: sink)
} else {
  created = LegacyBackend(sink: sink)
}
```

`MediaSessionBackend` is marked `@available(iOS 27.0, *)`. Swift won't let you create it unless you've proven you're on iOS 27, and `#available` is that proof. The podspec **weak-links** `NowPlaying`, so on iOS 26 the framework is simply missing and the app still launches.

## 4. Apple's new API is pull, not push (`MediaSessionBackend.swift`)

The old API is push: you build a dictionary and assign it.

```swift
MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Song", ...]
```

The new API is pull. You give Apple an object, and Apple reads from it:

```swift
@MainActor @Observable
final class NowPlayingState: MediaSessionRepresentable {
  let id: String
  var content: (any MediaContentRepresentable)?
  var playbackSnapshot: MediaPlaybackSnapshot?
  var commands: [MediaCommand] = []
}

session = MediaSession(state)   // Apple now watches `state`
state.content = MusicContent(...)  // …and sees this change by itself
```

`@Observable` is the reason this works. It's like a MobX observable or a Vue `reactive()`: Apple's session subscribes to the properties, and every assignment notifies it. There's no "update" call.

**Generics:** `MediaSession<NowPlayingState>` reads as "a MediaSession whose data source is a NowPlayingState". In TS that's `MediaSession<NowPlayingState>` with `<T extends MediaSessionRepresentable>`. Apple's declaration is:

```swift
public class MediaSession<Representable> where Representable: MediaSessionRepresentable
```

**Lifetime:** the session ends when it's released, like an object being garbage-collected. So we keep it in a property, and `clear()` sets it to `nil`.

**App primary vs system primary:** a session can be your *app's* main one and still not show anywhere. The lock screen and Control Center only show the *system* primary session, so we call `requestToBecomeSystemPrimary()` each time playback starts. We missed this at first: every automated test passed, because they only checked what the app said about itself. Locking a real iPhone is what exposed it.

## 5. `any Protocol`: one variable, many types

```swift
var content: any MediaContentRepresentable
switch item.kind {
case .music: content = MusicContent(...)
case .podcast: content = PodcastContent(...)
...
}
content.genre = item.genre   // works for all 8, because the protocol declares `genre { get set }`
```

`any MediaContentRepresentable` is a box that can hold any type conforming to the protocol. It's like a TS union of all 8 types that share some fields.

## 6. Commands are closures (`MediaSessionBackend.swift`, `LegacyBackend.swift`)

New API: each button is a value with its own handler.

```swift
.skipForward(preferredIntervals: [15]) { interval in
  sink.send(CommandEvent(command: "skipForward", interval: interval))
}
```

`{ interval in ... }` is a **closure**, an arrow function: `(interval) => sink.send(...)`. Apple keeps it and calls it when the user taps.

Old API: same idea, but you register a target and get a token back.

```swift
let token = commandCenter.playCommand.addTarget { event in ...; return .success }
commandCenter.playCommand.removeTarget(token)   // like removeEventListener
```

We remove only **our** tokens on change. `removeTarget(nil)` would remove handlers that other libraries in the app added.

## 7. Threads, `Sendable` and the main actor

Three rules, and where each one shows up:

1. **System media UI lives on the main thread.** Backends and the controller are `@MainActor`. Calls from the module use `await` to hop there.
2. **Values that cross threads must be `Sendable`** (safe to share). Expo's `Record`s aren't: `@Field` is a class inside. So the module first copies each Record into a plain struct (`NowPlayingItem`, `PlaybackValue`, `CommandsValue`). Structs made of Strings, numbers and arrays are `Sendable` automatically.
3. **Apple may call handlers from any thread.** The handler closures capture `CommandSink`, a tiny `@unchecked Sendable` class that holds a `weak` reference to the module. `@unchecked` is our promise to the compiler: `sendEvent` is thread-safe, and the reference is only set once.

**The `nonisolated` trap** (`LegacyBackend.swift`): a closure written inside a `@MainActor` class is assumed to run on the main thread. If MediaPlayer then calls it from a background queue, the app crashes with a queue assertion. That's why the artwork and command closures are built in `nonisolated static` functions: there, Swift makes no main-thread assumption.


## 8. Generic helper with constraints (`NowPlayingRecords.swift`)

```swift
func parseMode<T: RawRepresentable & CaseIterable>(_ record: ModeRecord?, as _: T.Type) throws -> (current: T, supported: [T]?)?
where T.RawValue == String
```

One function parses both repeat modes (`off/one/all`) and shuffle modes (`off/items/collections`).

- `T: RawRepresentable`: `T` is an enum with raw values.
- `& CaseIterable`: we can list all its cases, for the error message.
- `where T.RawValue == String`: and those raw values are strings.

TS equivalent: `function parseMode<T extends string>(value: string, allowed: readonly T[]): T`.

## 9. Pitfalls this module avoids

| Pitfall | What happens | Fix here |
|---|---|---|
| App not actually playing audio | Nothing appears on the lock screen | README says so; the example plays real audio |
| `updatePlayback` every second | Wasted bridge calls, jittery bar | Send `elapsedTime` + `rate` on changes only; the system extrapolates |
| Mixing old and new APIs | Apple: undefined behaviour | One backend per app run; `setBackend('legacy')` if needed |
| Artwork closure on the main actor | Crash on a background queue | `nonisolated static` builders |
| `lazy var` in the module | Race when two calls arrive at once | Plain `let controller` |
| Stale artwork after a fast skip | Old cover shows on the new song | Legacy backend checks `itemID` after loading |
| Testing only in the Simulator | iOS 27.3 Simulator never shows `MediaSession` on the lock screen, even from a plain Swift app | Test on a real iPhone |

---

# Android (Kotlin)

Files are in `android/src/main/java/expo/modules/nowplaying/`.

## 10. The big picture: a pretend player

On iOS you hand the system a description ("this song, 42 s in, playing"). Android's Media3 works differently: a `MediaSession` wraps a **`Player`**, and the notification asks that player what's going on. Media3 expects the player to be the one making the sound.

We don't make the sound (expo-audio or anything else does), so `RemotePlayer.kt` is a **pretend player**. It plays nothing. JS tells it the state, and when a button is pressed, it sends the press to JS instead of acting on it.

```
JS: setNowPlaying / updatePlayback ──▶ ExpoNowPlayingModule ──▶ NowPlaying.player (RemotePlayer)
                                                                        │ getState()
Notification / headphones ──▶ MediaSession (in NowPlayingService) ──────┘
                                     │ handleSetPlayWhenReady, handleSeek, …
                                     ▼
                         send(CommandEvent) ──▶ sendEvent("onCommand") ──▶ JS listener
```

The events are the same ones iOS sends, so the JS side doesn't care which platform it's on.

## 11. `SimpleBasePlayer`: describe a snapshot, get 100 methods free (`RemotePlayer.kt`)

`Player` is a huge interface. `SimpleBasePlayer` implements it for us, as long as we answer one question: **what's the state right now?**

```kotlin
override fun getState(): State =
  State.Builder()
    .setAvailableCommands(...)        // which buttons work
    .setPlaylist(listOf(item))        // one item: what's playing
    .setPlayWhenReady(true, ...)      // playing or paused
    .setContentPositionMs(position)   // where the bar is
    .build()
```

When JS changes something, we call `invalidateState()`, Media3 calls `getState()` again, compares, and updates the notification.

This is React's model: `getState()` is a render function, `invalidateState()` is `setState()`. On iOS 27, Apple's `@Observable` session plays the same role (section 4).

Button presses arrive as `handle…` methods. Each returns a `ListenableFuture` (Guava's `Promise`). `Futures.immediateVoidFuture()` is `Promise.resolve()`.

## 12. Kotlin for a TS + Swift developer

| Kotlin | TS | Swift |
|---|---|---|
| `val x = 1` / `var x = 1` | `const` / `let` | `let` / `var` |
| `String?`, `x?.y`, `x ?: other` | `string \| null`, `x?.y`, `x ?? other` | `String?`, `x?.y`, `x ?? other` |
| `x!!` | `x!` | `x!` |
| `when (x) { "a" -> 1; else -> 2 }` | `switch` (but it returns a value) | `switch` expression |
| `data class Item(val id: String)` | a plain object type | `struct` (equality, `copy`) |
| `item.copy(title = "New")` | `{ ...item, title: 'New' }` | mutate a `var` copy |
| `object NowPlaying { … }` | a module-level singleton | `static let shared` |
| `val player by lazy { … }` | memoised getter | `lazy var` |
| `fun Record.validated(): Record` | — | `extension Record { func validated() }` |
| `suspend fun load()` | `async function load()` | `func load() async` |
| `withContext(Dispatchers.IO) { … }` | — | `Task.detached { … }.value` |
| `x.let { … }` / `x.apply { … }` | — | `x.map { … }` / a configure closure |

`apply` is everywhere in this code: it runs a block with the object as `this` and returns the object, which suits builders:

```kotlin
MediaMetadata.Builder()
  .setTitle(title)
  .apply { artwork?.let { setArtworkData(it, …) } }   // only if there is artwork
  .build()
```

## 13. Who creates what: the service and the singleton (`NowPlayingService.kt`, `NowPlaying.kt`)

On Android you never write `new NowPlayingService()`. The system creates services, from the declaration in `AndroidManifest.xml`. The module can't hand the service its player, so they meet in a singleton:

```kotlin
object NowPlaying {
  val player: RemotePlayer by lazy { RemotePlayer { event -> send?.invoke(event) } }
}
```

- The **module** writes to it (`setItem`, `setCommands`) and sets `send`.
- The **service** reads `NowPlaying.player` in `onCreate` and builds the `MediaSession` around it.
- The service starts when someone connects. `NowPlaying.connect()` connects our own `MediaController` on the first `setNowPlaying()`.

While the player says "playing", Media3 makes the service a **foreground service**, which keeps the notification up and the app alive in the background. That's why the manifest asks for `FOREGROUND_SERVICE_MEDIA_PLAYBACK`.

When the user swipes the app away, `onTaskRemoved` calls `NowPlaying.clear()`: the real player died with the app, so the notification must go too. `clear()` also releases our controller. Otherwise that connection keeps the service, and the app's process, alive.

## 14. Threads: the main thread and coroutines (`ExpoNowPlayingModule.kt`)

Media3 wants its player used from one thread, the main one (like UIKit). So most functions end with `.runOnQueue(Queues.MAIN)`: Expo calls them on the main thread, like `@MainActor` on iOS.

`setNowPlaying` is different: it also loads artwork, which can be a download. It's a **coroutine**, Kotlin's `async`/`await`:

```kotlin
AsyncFunction("setNowPlaying") Coroutine { record: ItemRecord ->
  val item = record.toItem()
  withContext(Dispatchers.Main) { NowPlaying.player.setItem(item) }   // text first, on the main thread
  item.artwork?.let { uri ->
    val bytes = ArtworkLoader.load(uri)                                // suspends; runs on Dispatchers.IO
    withContext(Dispatchers.Main) { NowPlaying.player.setArtwork(item.id, bytes) }
  }
}
```

`withContext(...)` is "run this block over there, wait for it, and come back", the same as `await MainActor.run { … }` in Swift.

`setArtwork` checks the id first: if a newer item replaced this one while the cover loaded, the old cover is dropped. The iOS legacy backend does the same.

## 15. Why we load the artwork ourselves (`ArtworkLoader.kt`)

Media3 can take an artwork URI and load it. But Android's media panel is drawn by **System UI, another app**, and it also tries to open the URI. A `file://` URI points into our app's private folder, which System UI can't read, so it logs "Failed to load". We load the bytes in our own process and pass `setArtworkData(bytes, …)` instead. It also lets us reject a bad URI with `ERR_INVALID_ARTWORK`, like iOS.

`BitmapFactory.Options().apply { inJustDecodeBounds = true }` reads only the image header, to check it's a real image without decoding it all.

## 16. Android pitfalls this module avoids

| Pitfall | What happens | Fix here |
|---|---|---|
| Passing a `file://` artwork URI | System UI can't read it; errors in the log | Load bytes in-process (`ArtworkLoader`) |
| Position runs on forever | A looped song shows 45 s of 40 | `capped()` stops the extrapolated position at the duration |
| App swiped away while "playing" | A notification for a player that no longer exists | `onTaskRemoved` → `NowPlaying.clear()` |
| Our own controller keeps the service bound | Service and process stay alive after the app is gone | `clear()` releases the controller |
| `MediaBrowserService` intent filter on a plain session service | System UI tries "resume playback" and logs an error | Declare only `androidx.media3.session.MediaSessionService` |
| Next/previous off | Empty slots in the notification | `CommandButton`s for skip back/forward in those slots |
| Testing only button events | Misses the panel | The Maestro flow opens the shade and presses the real buttons |
