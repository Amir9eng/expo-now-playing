# expo-now-playing

Lock screen, Control Center and Dynamic Island controls for audio and video in Expo and React Native, built on Apple's new **Now Playing framework (iOS 27)**. On older iOS it falls back to `MPNowPlayingInfoCenter`, so one API covers every iOS version. On **Android** the same API drives a Media3 media session: the media notification (also shown on the lock screen) and headphone buttons.

<p align="center">
  <img src="https://raw.githubusercontent.com/Amir9eng/expo-now-playing/main/docs/lock-screen.png" alt="Lock screen player with cover art, title, progress bar and skip, pause buttons" width="480">
  <br>
  <sub>The example app on an iPhone lock screen (iOS 27).</sub>
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/Amir9eng/expo-now-playing/main/docs/android-panel.png" alt="Android media panel with the podcast episode, back 15 and forward 30 buttons" width="480">
  <br>
  <sub>The same app on Android 16, showing a podcast with skip buttons.</sub>
</p>

```ts
import * as NowPlaying from 'expo-now-playing';

await NowPlaying.setCommands({ play: true, pause: true, skipForward: [15], seek: true });

NowPlaying.addCommandListener((event) => {
  if (event.command === 'pause') player.pause();
  if (event.command === 'seek') player.seekTo(event.position);
});

await NowPlaying.setNowPlaying({
  kind: 'music',
  id: 'track-42',
  title: 'Night Drive',
  artist: 'The Examples',
  album: 'Demo Tapes',
  duration: 243,
  artwork: 'https://example.com/cover.jpg',
});

await NowPlaying.updatePlayback({ state: 'playing', elapsedTime: 0 });
```

- **Typed content**: music, podcast, audiobook, radio, movie, TV episode or generic, each with the fields Apple's UI shows for it.
- **Buttons come back as typed events**: play, pause, skip with interval, seek with position, playback rate, repeat, shuffle.
- **Works with any player**: expo-audio, expo-video, react-native-video, your own native player. This module only does the system UI.
- **Artwork** from `file://`, `https://` or `data:` URIs, loaded only when the system shows it.

| Platform | Supported |
|---|---|
| iOS 27+ | ✅ Apple's NowPlaying framework (`MediaSession`) |
| iOS 16.4–26 | ✅ `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` |
| Android 7+ | ✅ Media3 `MediaSession` (media notification and headphone buttons) |
| Web | ❌ `isAvailable()` returns `false`, calls reject with `ERR_UNAVAILABLE` |

Needs a [development build](https://docs.expo.dev/develop/development-builds/introduction/); it doesn't work in Expo Go.

## Installation

```bash
npx expo install expo-now-playing
npx expo run:ios     # or run:android
```

Bare React Native: install [`expo`](https://docs.expo.dev/bare/installing-expo-modules/) first, then `npx pod-install`.

### Your app must be playing audio

iOS only shows Now Playing for an app that is actually playing, with an audio session in the `playback` category. Your player library handles this. With `expo-audio`:

```ts
await setAudioModeAsync({ playsInSilentMode: true, shouldPlayInBackground: true });
```

For controls while the app is in the background, enable background audio (`UIBackgroundModes: ["audio"]`). With `expo-audio`, set `"enableBackgroundPlayback": true` in its config plugin.

> **Using another library's lock-screen feature?** Turn it off (for example, don't call `expo-audio`'s `setActiveForLockScreen`). Two libraries fighting over Now Playing gives flickering, wrong info. Apple also says mixing the new framework with `MPNowPlayingInfoCenter` in one app is undefined behaviour. If another part of your app must keep the old API, call `setBackend('legacy')` first.

### Android

Nothing to configure: the module adds its own media service and the `FOREGROUND_SERVICE_MEDIA_PLAYBACK` permission to your app's manifest. Media notifications don't need the notification permission.

- Your player still plays the audio. `expo-audio` also makes a small media session of its own for each player. It has no title or buttons, so Android shows this module's session, and headphone buttons came back as events in our tests.
- When the user swipes your app away, the notification goes too.
- When `next`/`previous` are off, `skipBackward` and `skipForward` take their places in the notification (Android's icons exist for 5, 10, 15 and 30 seconds).

## Usage

The usual flow:

1. `setCommands()` once, to choose the buttons.
2. `addCommandListener()` once, and drive your player from the events.
3. `setNowPlaying()` whenever the item changes.
4. `updatePlayback()` on play, pause, seek, rate change and buffering. **Not every second**: the system moves the progress bar on its own from `elapsedTime` and `rate`.
5. `clear()` when playback ends for good.

Full example: [example/App.tsx](https://github.com/Amir9eng/expo-now-playing/blob/main/example/App.tsx).

## API

### `setNowPlaying(item: NowPlayingItem): Promise<void>`

Shows an item. Every kind takes `id` (required), `duration`, `artwork`, `mediaType`, `genre` and `isExplicit`.

| `kind` | Fields | Shown as |
|---|---|---|
| `music` | `title`, `artist`, `album`, `composer`, `isrc` | Song · artist · album |
| `podcast` | `title` (episode), `show`, `releaseDate` | Episode · show |
| `audiobook` | `title`, `author`, `narrator`, `chapter: { current, total }` | Book · author |
| `radio` | `station`, `program` | Station · program, live by default |
| `movie` | `title` | Movie, video |
| `tvEpisode` | `title` (episode), `show` | Episode · series, video |
| `generic` | `title`, `subtitle` | Anything else |

- `duration`: seconds, `'live'` or `'continuous'`.
- `artwork`: `file://`, `https://` or `data:` URI. For a bundled image, use `expo-asset`: `(await Asset.fromModule(require('./cover.png')).downloadAsync()).localUri`.

### `updatePlayback(update: PlaybackUpdate): Promise<void>`

```ts
{ state: 'playing' | 'paused' | 'stopped' | 'buffering' | 'interrupted', elapsedTime?: number, rate?: number, defaultRate?: number }
```

### `setCommands(commands: NowPlayingCommands): Promise<void>`

Buttons left out are hidden or disabled. You can call it before `setNowPlaying()`, and again at any time.

| Option | Type | Event |
|---|---|---|
| `play`, `pause`, `togglePlayPause`, `stop`, `next`, `previous` | `boolean` | `{ command }` |
| `skipForward`, `skipBackward` | `true` (10 s) or `number[]` | `{ command, interval }` |
| `seek` | `boolean` | `{ command: 'seek', position }` |
| `playbackRates` | `number[]` | `{ command: 'changePlaybackRate', rate }` |
| `repeatMode` | `{ current: 'off' \| 'one' \| 'all', supported? }` | `{ command: 'changeRepeatMode', mode }` |
| `shuffleMode` | `{ current: 'off' \| 'items' \| 'collections', supported? }` | `{ command: 'changeShuffleMode', mode }` |

To show the new repeat or shuffle mode after the user changes it, call `setCommands()` again with the new `current`.

### `addCommandListener(listener: (event: RemoteCommand) => void): EventSubscription`

Button presses from the lock screen, Control Center, headphones, CarPlay and Apple Watch, or on Android from the media notification and headphones. `RemoteCommand` is a union on `command`, so TypeScript knows `event.position` exists when `event.command === 'seek'`. Call `.remove()` on the result to stop listening.

### `clear(): Promise<void>`

Removes the app from Now Playing and disables its buttons. On Android it removes the notification and stops the media service.

### `getStatus(): Promise<NowPlayingStatus>`

```ts
{ backend: 'nowPlaying' | 'legacy' | 'media3' | 'none', isActive: boolean, isApplicationPrimary: boolean, isSystemPrimary: boolean }
```

`isSystemPrimary` is `true` while your app is the one the device shows (iOS 27 only).

### `requestPrimary(): Promise<boolean>`

Asks iOS to make this session the device's active one, which is what puts it on the lock screen and in Control Center. Resolves `true` if it is. The module already asks whenever playback starts, so you rarely need it. Your app must be in the foreground. Android has no such request (the most recent playing session wins), so there it resolves `true` while an item is set.

### `setBackend(backend: 'auto' | 'legacy'): Promise<void>`

Forces `MPNowPlayingInfoCenter` even on iOS 27. Call it before the first `setNowPlaying()` or after `clear()`. Android has one backend, so there it only checks the name.

### `getBackend(): 'nowPlaying' | 'legacy' | 'media3' | 'none'` and `isAvailable(): boolean`

### Errors

Every function rejects with an error whose `code` is one of:

| Code | When |
|---|---|
| `ERR_INVALID_ITEM` | Unknown `kind`, missing `id`, missing `title` (or `station` for radio) |
| `ERR_INVALID_PLAYBACK` | Unknown `state`, or a rate of 0 or less |
| `ERR_INVALID_COMMANDS` | Empty or non-positive skip intervals or rates, unknown repeat or shuffle mode |
| `ERR_INVALID_ARTWORK` | The artwork URI can't be loaded (legacy backend and Android; on iOS 27 artwork loads lazily and fails silently) |
| `ERR_INVALID_BACKEND`, `ERR_BACKEND_IN_USE` | Bad `setBackend()` call |
| `ERR_SESSION_INVALIDATED` | The system ended the session. Call `setNowPlaying()` again |
| `ERR_NOW_PLAYING_FAILED` | Any other system error |
| `ERR_UNAVAILABLE` | Web |

## Example app

```bash
git clone https://github.com/Amir9eng/expo-now-playing && cd expo-now-playing
npm install && cd example && npm install
npx expo run:ios     # or run:android
```

Tap **music**, then lock the phone or open Control Center (iOS), or pull down the notification shade (Android). Button presses appear under "Remote commands". **podcast** swaps next/previous for "back 15" and "forward 30". On iOS, **Force legacy** switches to the `MPNowPlayingInfoCenter` backend to compare.

Maestro flows: `example/.maestro/now-playing.yaml` (iOS) and `example/.maestro/now-playing-android.yaml` (Android, presses the buttons in the notification shade).

> **Test on a real iPhone.** In the iOS 27.3 Simulator, sessions from Apple's new framework never reach the lock screen. A plain Swift app without this module behaves the same: `isApplicationPrimary` is `true`, but the system keeps the session "Paused" and `requestToBecomeSystemPrimary()` fails with `internalFailure`. The legacy backend does show there, but without its buttons.

## How it works

See [HOW_IT_WORKS.md](./HOW_IT_WORKS.md). It covers how a lock-screen tap reaches JS, why the iOS 27 session needs `@Observable`, how one protocol hides two very different Apple APIs, and on Android, the "pretend player" that Media3 shows in the notification.

## License

MIT
