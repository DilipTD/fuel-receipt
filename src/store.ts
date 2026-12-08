import * as FS from 'expo-file-system/legacy';
import type { Minutes } from './minutes';

export type Meeting = {
  id: string;
  title: string;
  date: string;
  audioUri: string;
  transcript?: string;
  minutes?: Minutes;
};

const DB = FS.documentDirectory + 'meetings.json';

export async function loadMeetings(): Promise<Meeting[]> {
  const info = await FS.getInfoAsync(DB);
  return info.exists ? JSON.parse(await FS.readAsStringAsync(DB)) : [];
}
export const saveMeetings = (m: Meeting[]) => FS.writeAsStringAsync(DB, JSON.stringify(m));

// Recordings start in the cache folder, which the phone may empty.
export async function keepAudio(uri: string, id: string) {
  const to = `${FS.documentDirectory}${id}.m4a`;
  await FS.moveAsync({ from: uri, to });
  return to;
}
export const deleteAudio = (uri: string) => FS.deleteAsync(uri, { idempotent: true });

