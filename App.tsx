import { useEffect, useRef, useState } from 'react';
import {
  Alert, BackHandler, PermissionsAndroid, Platform, Pressable,
  ScrollView, Share, StyleSheet, Text, TextInput, View,
} from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import {
  AudioModule, RecordingPresets, setAudioModeAsync, useAudioRecorder, useAudioRecorderState,
} from 'expo-audio';
import { activateKeepAwakeAsync, deactivateKeepAwake } from 'expo-keep-awake';
import * as Clipboard from 'expo-clipboard';
import * as Sharing from 'expo-sharing';
import { AUDIO_PROMPT, MINUTES, parseMinutes } from './src/minutes';
import { asText, sharePdf } from './src/export';
import {
  Meeting, deleteAudio, keepAudio, loadMeetings, saveMeetings,
} from './src/store';

// Mono 32 kbps is enough for speech: about 15 MB per hour.
const PRESET = { ...RecordingPresets.HIGH_QUALITY, numberOfChannels: 1, bitRate: 32000 };

const clock = (ms: number) => {
  const s = Math.floor(ms / 1000);
  return [s / 3600, (s / 60) % 60, s % 60].map((n) => String(Math.floor(n)).padStart(2, '0')).join(':');
};

function Button({ title, onPress, color = '#1d4ed8', disabled = false }: {
  title: string; onPress: () => void; color?: string; disabled?: boolean;
}) {
  return (
    <Pressable onPress={onPress} disabled={disabled}
      style={[st.button, { backgroundColor: color, opacity: disabled ? 0.4 : 1 }]}>
      <Text style={st.buttonText}>{title}</Text>
    </Pressable>
  );
}

function Main() {
  const recorder = useAudioRecorder(PRESET);
  const state = useAudioRecorderState(recorder, 500);
  const [meetings, setMeetings] = useState<Meeting[]>([]);
  const ref = useRef<Meeting[]>([]);
  const [openId, setOpenId] = useState<string | null>(null);
  const [recording, setRecording] = useState(false);
  const [paused, setPaused] = useState(false);
  const [reply, setReply] = useState('');
  const [english, setEnglish] = useState(true);
  const [showTranscript, setShowTranscript] = useState(false);
  const open = meetings.find((m) => m.id === openId);

  const update = async (list: Meeting[]) => {
    ref.current = list;
    setMeetings(list);
    await saveMeetings(list);
  };
  const patch = (id: string, p: Partial<Meeting>) =>
    update(ref.current.map((m) => (m.id === id ? { ...m, ...p } : m)));

  useEffect(() => {
    loadMeetings().then((l) => { ref.current = l; setMeetings(l); });
  }, []);

  useEffect(() => {
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      if (!openId) return false;
      setOpenId(null);
      return true;
    });
    return () => sub.remove();
  }, [openId]);

  const fail = (e: unknown) => Alert.alert('Problem', e instanceof Error ? e.message : String(e));

  async function start() {
    try {
      const perm = await AudioModule.requestRecordingPermissionsAsync();
      if (!perm.granted) return Alert.alert('Microphone permission is needed');
      if (Platform.OS === 'android' && Platform.Version >= 33) {
        await PermissionsAndroid.request(PermissionsAndroid.PERMISSIONS.POST_NOTIFICATIONS);
      }
      await setAudioModeAsync({ allowsRecording: true, playsInSilentMode: true, allowsBackgroundRecording: true });
      await recorder.prepareToRecordAsync();
      recorder.record();
      await activateKeepAwakeAsync();
      setRecording(true);
      setPaused(false);
    } catch (e) { fail(e); }
  }

  function togglePause() {
    if (paused) recorder.record();
    else recorder.pause();
    setPaused(!paused);
  }

  async function stop() {
    try {
      await recorder.stop();
      setRecording(false);
      deactivateKeepAwake();
      if (!recorder.uri) throw new Error('Nothing was recorded');
      const id = String(Date.now());
      const date = new Date().toLocaleString('en-IN');
      const m = { id, date, title: `Meeting ${date}`, audioUri: await keepAudio(recorder.uri, id) };
      await update([m, ...ref.current]);
      setReply('');
      setOpenId(id);
    } catch (e) { fail(e); }
  }

  async function sendAudio(m: Meeting) {
    await Clipboard.setStringAsync(AUDIO_PROMPT);
    Alert.alert('Instructions copied', 'Pick your AI app, paste the instructions with the audio, and send. Then copy the full reply.', [
      { text: 'Cancel' },
      { text: 'Choose app', onPress: () => Sharing.shareAsync(m.audioUri, { mimeType: 'audio/mp4' }).catch(fail) },
    ]);
  }

  async function sendTranscript(m: Meeting) {
    await Share.share({ message: MINUTES + m.transcript });
  }

  async function saveReply(m: Meeting) {
    try {
      const { minutes, transcript } = parseMinutes(reply || (await Clipboard.getStringAsync()));
      await patch(m.id, { minutes, title: minutes.title, ...(transcript && { transcript }) });
      setReply('');
    } catch (e) { fail(e); }
  }

  function remove(m: Meeting) {
    Alert.alert('Delete meeting?', 'The recording and minutes will be removed.', [
      { text: 'Cancel' },
      {
        text: 'Delete', style: 'destructive',
        onPress: async () => {
          setOpenId(null);
          await deleteAudio(m.audioUri);
          await update(ref.current.filter((x) => x.id !== m.id));
        },
      },
    ]);
  }

  if (open) {
    const s = open.minutes && (english ? open.minutes.english : open.minutes.original);
    return (
      <ScrollView contentContainerStyle={st.page}>
        <Button title="Back" color="#64748b" onPress={() => setOpenId(null)} />
        <Text style={st.h1}>{open.title}</Text>
        <Text style={st.muted}>{open.date}  {open.minutes?.languages.join(', ')}</Text>
        <Button title="1. Send recording to AI app" onPress={() => sendAudio(open).catch(fail)} />
        {open.transcript && (
          <Button title="Or send transcript to another AI" color="#64748b"
            onPress={() => sendTranscript(open).catch(fail)} />
        )}
        <TextInput style={[st.input, { maxHeight: 120 }]} multiline value={reply} onChangeText={setReply}
          placeholder="2. Paste the AI reply here (or leave empty to use the clipboard)" />
        <Button title="3. Save minutes" color="#0f766e" onPress={() => saveReply(open)} />
        {s && (
          <>
            <Button title={english ? 'Show original language' : 'Show English'} color="#0f766e"
              onPress={() => setEnglish(!english)} />
            <Text selectable style={st.body}>{asText(open, english)}</Text>
            <Button title="Share PDF" onPress={() => sharePdf(open, english).catch(fail)} />
            <Button title="Share text (WhatsApp / email)" color="#15803d"
              onPress={() => Share.share({ title: open.title, message: asText(open, english) }).catch(fail)} />
          </>
        )}
        {open.transcript && (
          <>
            <Button title={showTranscript ? 'Hide transcript' : 'Show transcript'} color="#64748b"
              onPress={() => setShowTranscript(!showTranscript)} />
            {showTranscript && <Text selectable style={st.body}>{open.transcript}</Text>}
          </>
        )}
        <Button title="Delete" color="#b91c1c" onPress={() => remove(open)} />
      </ScrollView>
    );
  }

  return (
    <ScrollView contentContainerStyle={st.page}>
      <Text style={st.h1}>MeetNotes</Text>
      {recording ? (
        <>
          <Text style={st.timer}>{clock(state.durationMillis)}</Text>
          <Button title={paused ? 'Resume' : 'Pause'} color="#a16207" onPress={togglePause} />
          <Button title="Stop and save" color="#b91c1c" onPress={stop} />
        </>
      ) : (
        <>
          <Button title="Record meeting" color="#b91c1c" onPress={start} />
          {meetings.map((m) => (
            <Pressable key={m.id} style={st.card} onPress={() => { setShowTranscript(false); setReply(''); setOpenId(m.id); }}>
              <Text style={st.h2}>{m.title}</Text>
              <Text style={st.muted}>{m.date}{m.minutes ? '' : '  (no minutes yet)'}</Text>
            </Pressable>
          ))}
        </>
      )}
    </ScrollView>
  );
}

export default function App() {
  return (
    <SafeAreaProvider>
      <SafeAreaView style={{ flex: 1, backgroundColor: '#fff' }}>
        <Main />
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const st = StyleSheet.create({
  page: { padding: 16, gap: 12 },
  h1: { fontSize: 24, fontWeight: '700' },
  h2: { fontSize: 16, fontWeight: '600' },
  muted: { color: '#64748b' },
  body: { fontSize: 15, lineHeight: 22 },
  timer: { fontSize: 48, textAlign: 'center', fontVariant: ['tabular-nums'] },
  button: { padding: 14, borderRadius: 10, alignItems: 'center' },
  buttonText: { color: '#fff', fontSize: 16, fontWeight: '600' },
  input: { borderWidth: 1, borderColor: '#cbd5e1', borderRadius: 8, padding: 10 },
  card: { padding: 12, borderRadius: 10, backgroundColor: '#f1f5f9' },
});
