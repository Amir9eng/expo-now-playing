# How expo-now-playing works

Notes for reading the Swift code. Each section points to a file in `ios/`, and has a "JS equivalent" where it helps.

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
