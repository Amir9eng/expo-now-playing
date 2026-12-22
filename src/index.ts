import type { EventSubscription } from 'expo';
import { Platform } from 'react-native';

import {
  NowPlayingBackend,
  NowPlayingCommands,
  NowPlayingItem,
  NowPlayingStatus,
  PlaybackUpdate,
  RemoteCommand,
} from './ExpoNowPlaying.types';
import NativeModule, { NativeCommands, NativeItem } from './ExpoNowPlayingModule';

export * from './ExpoNowPlaying.types';

class NowPlayingUnavailableError extends Error {
  code = 'ERR_UNAVAILABLE' as const;
  constructor() {
    super('expo-now-playing is only available on iOS and Android.');
  }
}

function native() {
  if (!NativeModule) throw new NowPlayingUnavailableError();
  return NativeModule;
}

/** `true` on iOS (any version: older iOS uses the legacy backend) and Android. `false` on web. */
export function isAvailable(): boolean {
  return NativeModule != null;
}

/** Which backend `setNowPlaying()` will use (or is using). */
export function getBackend(): NowPlayingBackend {
  if (!NativeModule) return 'none';
  if (Platform.OS === 'android') return 'media3';
  return NativeModule.isModernAvailable() ? 'nowPlaying' : 'legacy';
}

/**
 * Forces the legacy MPNowPlayingInfoCenter backend even on iOS 27, for example while another
 * library in your app still uses the old API. Call before the first `setNowPlaying()`, or after `clear()`.
 * Android has one backend (Media3), so there it only checks the name.
 * @throws `ERR_BACKEND_IN_USE`, `ERR_INVALID_BACKEND`
 */
export async function setBackend(backend: 'auto' | 'legacy'): Promise<void> {
  await native().setBackend(backend);
}

/**
 * Shows an item on the lock screen, in Control Center and the Dynamic Island (iOS), or in the media notification
 * and on the lock screen (Android). Call it again when the item changes.
 * @throws `ERR_INVALID_ITEM`, `ERR_INVALID_ARTWORK`, `ERR_SESSION_INVALIDATED`, `ERR_NOW_PLAYING_FAILED`, `ERR_UNAVAILABLE`
 */
export async function setNowPlaying(item: NowPlayingItem): Promise<void> {
  const { duration, ...rest } = item;
  const payload: NativeItem = { ...rest };
  if (typeof duration === 'number') {
    payload.duration = duration;
    payload.durationKind = 'finite';
  } else if (duration) {
    payload.durationKind = duration;
  }
  if ('releaseDate' in item && item.releaseDate != null) {
    payload.releaseDate =
      item.releaseDate instanceof Date ? item.releaseDate.getTime() : item.releaseDate;
  }
  await native().setNowPlaying(payload);
}

/**
 * Tells the system the playback state. Call it on play, pause, seek, rate change and when buffering.
 * No need to call it every second: the progress bar moves on its own.
 * @throws `ERR_INVALID_PLAYBACK`, `ERR_UNAVAILABLE`
 */
export async function updatePlayback(update: PlaybackUpdate): Promise<void> {
  await native().updatePlayback(update);
}

/**
 * Chooses which buttons appear. Presses arrive in `addCommandListener`. You can call this before `setNowPlaying()`.
 * @throws `ERR_INVALID_COMMANDS`, `ERR_UNAVAILABLE`
 */
export async function setCommands(commands: NowPlayingCommands): Promise<void> {
  const { skipForward, skipBackward, ...rest } = commands;
  const payload: NativeCommands = { ...rest };
  if (skipForward) payload.skipForward = skipForward === true ? [10] : skipForward;
  if (skipBackward) payload.skipBackward = skipBackward === true ? [10] : skipBackward;
  await native().setCommands(payload);
}

/** Listens for button presses. Returns a subscription: call `.remove()` to stop listening. */
export function addCommandListener(listener: (event: RemoteCommand) => void): EventSubscription {
  return native().addListener('onCommand', listener);
}

/**
 * Asks iOS to make this session the device's active one, shown on the lock screen and in Control Center.
 * Resolves `true` if it is. The module already asks whenever playback starts, so you rarely need this.
 * Android has no such request (the newest active session wins): resolves `true` while an item is set.
 * The app must be in the foreground.
 * @throws `ERR_SESSION_INVALIDATED`, `ERR_NOW_PLAYING_FAILED` (always in the iOS 27 Simulator), `ERR_UNAVAILABLE`
 */
export async function requestPrimary(): Promise<boolean> {
  return native().requestPrimary();
}

export async function getStatus(): Promise<NowPlayingStatus> {
  if (!NativeModule)
    return {
      backend: 'none',
      isActive: false,
      isApplicationPrimary: false,
      isSystemPrimary: false,
    };
  return NativeModule.getStatus();
}

/** Removes the app from Now Playing and disables its buttons. */
export async function clear(): Promise<void> {
  await NativeModule?.clear();
}
