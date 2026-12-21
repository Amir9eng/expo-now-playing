import { Asset } from 'expo-asset';
import { setAudioModeAsync, useAudioPlayer, useAudioPlayerStatus } from 'expo-audio';
import * as NowPlaying from 'expo-now-playing';
import type { NowPlayingItem, NowPlayingStatus, RemoteCommand } from 'expo-now-playing';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

const SONG = require('./assets/test-song.m4a');
const COVER = require('./assets/cover.png');

type Kind = 'music' | 'podcast' | 'radio';

function makeItem(kind: Kind, duration: number, artwork?: string): NowPlayingItem {
  switch (kind) {
    case 'music':
      return { kind, id: 'song-1', title: 'Test Song (120 BPM)', artist: 'expo-now-playing', album: 'Synthetic Sessions', duration, artwork, genre: 'Electronic' };
    case 'podcast':
      return { kind, id: 'episode-1', title: 'Episode 1: Hello, iOS 27', show: 'The Swiftio Podcast', releaseDate: new Date('2026-12-21'), duration, artwork };
    case 'radio':
      return { kind, id: 'radio-1', station: 'Swiftio FM', program: 'Morning Mix', duration: 'live', artwork };
  }
}

export default function App() {
  const player = useAudioPlayer(SONG);
  const audio = useAudioPlayerStatus(player);
  const [kind, setKind] = useState<Kind>('music');
  const [started, setStarted] = useState(false);
  const [artwork, setArtwork] = useState<string>();
  const [status, setStatus] = useState<NowPlayingStatus>();
  const [log, setLog] = useState<string[]>([]);
  const [error, setError] = useState<string>();

  const refreshStatus = useCallback(() => NowPlaying.getStatus().then(setStatus), []);

  // The test song is only 40 s: loop it, so it's still playing when you lock the phone.
  useEffect(() => {
    player.loop = true;
  }, [player]);

  // Background audio + a file:// URI for the bundled cover.
  useEffect(() => {
    setAudioModeAsync({ playsInSilentMode: true, shouldPlayInBackground: true, interruptionMode: 'doNotMix' });
    Asset.fromModule(COVER).downloadAsync().then((asset) => setArtwork(asset.localUri ?? undefined));
    refreshStatus();
  }, [refreshStatus]);

  // 1. Choose the buttons. 2. Handle presses: lock screen, Control Center, headphones.
  useEffect(() => {
    NowPlaying.setCommands({
      play: true,
      pause: true,
      togglePlayPause: true,
      next: true,
      previous: true,
      skipForward: [15],
      skipBackward: [15],
      seek: true,
      playbackRates: [0.5, 1, 1.5, 2],
    });
    const subscription = NowPlaying.addCommandListener((event: RemoteCommand) => {
      setLog((previous) => [describe(event), ...previous].slice(0, 8));
      switch (event.command) {
        case 'play': player.play(); break;
        case 'pause': player.pause(); break;
        case 'togglePlayPause': player.playing ? player.pause() : player.play(); break;
        case 'skipForward': player.seekTo(player.currentTime + event.interval); break;
        case 'skipBackward': player.seekTo(Math.max(0, player.currentTime - event.interval)); break;
        case 'seek': player.seekTo(event.position); break;
        case 'previous': player.seekTo(0); break;
        case 'changePlaybackRate': player.setPlaybackRate(event.rate); break;
      }
    });
    return () => subscription.remove();
  }, [player]);

  // 3. Keep the system in sync with the player. Only on changes: the progress bar moves by itself.
  useEffect(() => {
    if (!started) return;
    NowPlaying.updatePlayback({
      state: audio.playing ? 'playing' : audio.isBuffering ? 'buffering' : 'paused',
      elapsedTime: audio.currentTime,
      rate: audio.playbackRate || 1,
    }).catch((e) => setError(e.message));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [started, audio.playing, audio.isBuffering, audio.playbackRate]);

  const show = async (next: Kind) => {
    setError(undefined);
    setKind(next);
    try {
      await NowPlaying.setNowPlaying(makeItem(next, audio.duration || 40, artwork));
      setStarted(true);
      if (!player.playing) player.play();
    } catch (e: any) {
      setError(`${e.code}: ${e.message}`);
    }
    refreshStatus();
  };

  const stop = async () => {
    player.pause();
    setStarted(false);
    await NowPlaying.clear();
    refreshStatus();
  };

  const toggleBackend = async () => {
    setError(undefined);
    try {
      await stop();
      await NowPlaying.setBackend(status?.backend === 'legacy' ? 'auto' : 'legacy');
    } catch (e: any) {
      setError(`${e.code}: ${e.message}`);
    }
    refreshStatus();
  };

  // Re-read the status a moment after changes, since becoming primary is asynchronous.
  const lastStarted = useRef(started);
  useEffect(() => {
    if (lastStarted.current === started) return;
    lastStarted.current = started;
    const timer = setTimeout(refreshStatus, 800);
    return () => clearTimeout(timer);
  }, [started, refreshStatus]);

  return (
    <View style={styles.screen}>
      <ScrollView contentContainerStyle={styles.content}>
        <Text style={styles.title}>expo-now-playing</Text>
        <Text style={styles.subtitle}>Lock screen and Control Center controls for your audio</Text>

        <View style={styles.card}>
          <Text style={styles.label}>Status</Text>
          <Text testID="backend">Backend: {status?.backend ?? '…'}</Text>
          <Text testID="active">Active: {status?.isActive ? 'yes' : 'no'}</Text>
          <Text>App primary: {status?.isApplicationPrimary ? 'yes' : 'no'}</Text>
          <Text>System primary: {status?.isSystemPrimary ? 'yes' : 'no'}</Text>
          <Text testID="player">Player: {audio.playing ? 'playing' : 'paused'} · {audio.currentTime.toFixed(0)} / {audio.duration.toFixed(0)} s</Text>
        </View>

        <Text style={styles.label}>Show as</Text>
        <View style={styles.row}>
          {(['music', 'podcast', 'radio'] as const).map((k) => (
            <Pressable key={k} testID={`show-${k}`} style={[styles.chip, started && kind === k && styles.chipOn]} onPress={() => show(k)}>
              <Text style={started && kind === k ? styles.chipTextOn : undefined}>{k}</Text>
            </Pressable>
          ))}
        </View>

        <View style={styles.row}>
          <Pressable testID="play-pause" style={styles.button} onPress={() => (player.playing ? player.pause() : player.play())}>
            <Text style={styles.buttonText}>{audio.playing ? 'Pause' : 'Play'}</Text>
          </Pressable>
          <Pressable testID="clear" style={[styles.button, styles.secondary]} onPress={stop}>
            <Text>Clear</Text>
          </Pressable>
          <Pressable testID="toggle-backend" style={[styles.button, styles.secondary]} onPress={toggleBackend}>
            <Text>{status?.backend === 'legacy' ? 'Use auto' : 'Force legacy'}</Text>
          </Pressable>
        </View>

        {error && <Text testID="error" style={styles.error}>{error}</Text>}

        <View style={styles.card}>
          <Text style={styles.label}>Remote commands</Text>
          {log.length === 0 ? (
            <Text style={styles.muted}>On a real iPhone, lock it or open Control Center and press a button. The iOS 27 Simulator doesn't show the new sessions.</Text>
          ) : (
            log.map((line, index) => <Text key={index} testID={index === 0 ? 'last-command' : undefined}>{line}</Text>)
          )}
        </View>
      </ScrollView>
    </View>
  );
}

function describe(event: RemoteCommand): string {
  switch (event.command) {
    case 'skipForward':
    case 'skipBackward': return `${event.command} ${event.interval} s`;
    case 'seek': return `seek to ${event.position.toFixed(1)} s`;
    case 'changePlaybackRate': return `rate ${event.rate}×`;
    case 'changeRepeatMode':
    case 'changeShuffleMode': return `${event.command} ${event.mode}`;
    default: return event.command;
  }
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: '#f2f2f7', paddingTop: 60 },
  content: { padding: 20, gap: 12 },
  title: { fontSize: 28, fontWeight: '700' },
  subtitle: { color: '#6e6e73', marginBottom: 8 },
  card: { backgroundColor: 'white', borderRadius: 12, padding: 16, gap: 4 },
  label: { fontWeight: '600', color: '#6e6e73', textTransform: 'uppercase', fontSize: 12 },
  row: { flexDirection: 'row', gap: 8, flexWrap: 'wrap' },
  chip: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 16, backgroundColor: 'white' },
  chipOn: { backgroundColor: '#007aff' },
  chipTextOn: { color: 'white' },
  button: { paddingHorizontal: 16, paddingVertical: 12, borderRadius: 10, backgroundColor: '#007aff' },
  buttonText: { color: 'white', fontWeight: '600' },
  secondary: { backgroundColor: 'white' },
  error: { color: '#d70015' },
  muted: { color: '#8e8e93' },
});
