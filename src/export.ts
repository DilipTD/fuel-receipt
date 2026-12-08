import * as Print from 'expo-print';
import * as Sharing from 'expo-sharing';
import type { Meeting } from './store';

export function asText(m: Meeting, english: boolean) {
  const s = english ? m.minutes!.english : m.minutes!.original;
  const bullets = (a: string[]) => (a.length ? a.map((x) => `- ${x}`).join('\n') : '- None');
  return [
    `MINUTES OF MEETING: ${m.title}`,
    `Date: ${m.date}`,
    `\nSUMMARY\n${s.summary}`,
    `\nDISCUSSION\n${bullets(s.points)}`,
    `\nDECISIONS\n${bullets(s.decisions)}`,
    `\nACTION ITEMS\n${bullets(s.actions.map((a) => `${a.task} | Owner: ${a.owner} | Due: ${a.due}`))}`,
  ].join('\n');
}

const esc = (t: string) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

export async function sharePdf(m: Meeting, english: boolean) {
  const html = `<html><head><meta charset="utf-8"></head><body style="font-family:sans-serif;padding:24px">
<pre style="white-space:pre-wrap;font-family:sans-serif;font-size:13px;line-height:1.5">${esc(asText(m, english))}</pre></body></html>`;
  const { uri } = await Print.printToFileAsync({ html });
  await Sharing.shareAsync(uri, { mimeType: 'application/pdf', UTI: 'com.adobe.pdf' });
}
