/** Seconds, or a stream with no fixed length. */
export type Duration = number | 'live' | 'continuous';

type ItemBase = {
  /** Stable id for this item, for example your track id. Required. */
  id: string;
  /** Length in seconds, `'live'` for a live stream, `'continuous'` for an endless one. */
  duration?: Duration;
  /** Cover art: a `file://`, `https://` or `data:` URI. Loaded on demand, at the size the system needs. */
  artwork?: string;
  /** Defaults to `'video'` for movies and TV episodes, `'audio'` for everything else. */
  mediaType?: 'audio' | 'video';
  genre?: string;
  isExplicit?: boolean;
};

export type MusicItem = ItemBase & {
  kind: 'music';
  title: string;
  artist?: string;
  album?: string;
  composer?: string;
  /** International Standard Recording Code. Helps the system recognise the song. */
  isrc?: string;
};

export type PodcastItem = ItemBase & {
  kind: 'podcast';
  /** The episode title. */
  title: string;
  /** The podcast's name. */
  show?: string;
  releaseDate?: Date | number;
};

export type AudiobookItem = ItemBase & {
  kind: 'audiobook';
  title: string;
  author?: string;
  narrator?: string;
  chapter?: { current: number; total: number };
};

export type RadioItem = ItemBase & {
  kind: 'radio';
  station: string;
  program?: string;
};

export type MovieItem = ItemBase & {
  kind: 'movie';
  title: string;
};

export type TVEpisodeItem = ItemBase & {
  kind: 'tvEpisode';
  /** The episode title. */
  title: string;
  /** The series' name. */
  show?: string;
};

export type GenericItem = ItemBase & {
  kind: 'generic';
  title: string;
  subtitle?: string;
};

/** What's playing. `kind` decides which fields apply, like a tagged union in Swift. */
export type NowPlayingItem =
  | MusicItem
  | PodcastItem
  | AudiobookItem
  | RadioItem
  | MovieItem
  | TVEpisodeItem
  | GenericItem;

export type PlaybackState = 'playing' | 'paused' | 'stopped' | 'buffering' | 'interrupted';

export type PlaybackUpdate = {
  state: PlaybackState;
  /** Where playback is, in seconds. The system moves the progress bar on its own from here. */
  elapsedTime?: number;
  /** Speed while playing. Default `1`. */
  rate?: number;
  /** The speed "normal" means for this item. Default `1`. */
  defaultRate?: number;
};

export type RepeatMode = 'off' | 'one' | 'all';
export type ShuffleMode = 'off' | 'items' | 'collections';

/** Which buttons to show. Anything left out is hidden or disabled. */
export type NowPlayingCommands = {
  play?: boolean;
  pause?: boolean;
  togglePlayPause?: boolean;
  stop?: boolean;
  next?: boolean;
  previous?: boolean;
  /** `true` for 10 s, or the intervals in seconds, for example `[15]`. */
  skipForward?: boolean | number[];
  skipBackward?: boolean | number[];
  /** Lets the user drag the progress bar. */
  seek?: boolean;
  /** Speeds to offer, for example `[0.5, 1, 1.5, 2]`. */
  playbackRates?: number[];
  repeatMode?: { current: RepeatMode; supported?: RepeatMode[] };
  shuffleMode?: { current: ShuffleMode; supported?: ShuffleMode[] };
};

/** A button press from the lock screen, Control Center, headphones, CarPlay or Apple Watch. */
export type RemoteCommand =
  | { command: 'play' | 'pause' | 'togglePlayPause' | 'stop' | 'next' | 'previous' }
  | { command: 'skipForward' | 'skipBackward'; interval: number }
  | { command: 'seek'; position: number }
  | { command: 'changePlaybackRate'; rate: number }
  | { command: 'changeRepeatMode'; mode: RepeatMode }
  | { command: 'changeShuffleMode'; mode: ShuffleMode };

/**
 * - `nowPlaying`: Apple's NowPlaying framework (iOS 27+)
 * - `legacy`: MPNowPlayingInfoCenter (older iOS, or forced with `setBackend('legacy')`)
 * - `media3`: Android's Media3 MediaSession (the media notification and headphone buttons)
 * - `none`: web
 */
export type NowPlayingBackend = 'nowPlaying' | 'legacy' | 'media3' | 'none';

export type NowPlayingStatus = {
  backend: NowPlayingBackend;
  /** `true` after `setNowPlaying()` and until `clear()`. */
  isActive: boolean;
  /** This app's main session. Always `true` on `legacy` while active. */
  isApplicationPrimary: boolean;
  /** Shown as the device's now-playing app right now. Only reported by `nowPlaying`. */
  isSystemPrimary: boolean;
};

export type ExpoNowPlayingModuleEvents = {
  onCommand: (event: RemoteCommand) => void;
};
