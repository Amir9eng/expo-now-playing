import { NativeModule, requireOptionalNativeModule } from 'expo';

import { ExpoNowPlayingModuleEvents, NowPlayingStatus } from './ExpoNowPlaying.types';

// The shapes Swift and Kotlin receive. src/index.ts converts the friendlier public types into these.
export type NativeItem = Record<string, unknown> & { id: string; kind: string };
export type NativeCommands = Record<string, unknown>;

// Mirrors the Swift and Kotlin `definition()`.
export declare class ExpoNowPlayingNativeModule extends NativeModule<ExpoNowPlayingModuleEvents> {
  isModernAvailable(): boolean;
  setBackend(name: 'auto' | 'legacy'): Promise<void>;
  setNowPlaying(item: NativeItem): Promise<void>;
  updatePlayback(update: Record<string, unknown>): Promise<void>;
  setCommands(commands: NativeCommands): Promise<void>;
  requestPrimary(): Promise<boolean>;
  getStatus(): Promise<NowPlayingStatus>;
  clear(): Promise<void>;
}

// `null` on web, so importing the package never crashes there.
export default requireOptionalNativeModule<ExpoNowPlayingNativeModule>('ExpoNowPlaying');
