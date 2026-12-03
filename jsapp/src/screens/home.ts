/**
 * home.ts — AltNative Home screen.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Real data only: Hijri date from the engine (toHijri), next-salah summary
 * from the engine when the user stored coordinates, and the app suite index.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM, formatClock, humanizeMinutes } from '../theme';
import { button, card, headerBar, row, screenScaffold, txt, view } from '../ui';
import { computeSalah, gregorianToHijri } from '../engine';

interface TileDef {
  screen: 'quran' | 'hadith' | 'adhkar' | 'salah' | 'qibla' | 'hijri' | 'notes' | 'todo' | 'browser' | 'settings';
  title: string;
}

const TILES: TileDef[] = [
  { screen: 'quran', title: "Qur'an" },
  { screen: 'hadith', title: 'Hadith' },
  { screen: 'adhkar', title: 'Adhkar' },
  { screen: 'salah', title: 'Salah times' },
  { screen: 'qibla', title: 'Qibla' },
  { screen: 'hijri', title: 'Hijri' },
  { screen: 'notes', title: 'Notes' },
  { screen: 'todo', title: 'Todo' },
  { screen: 'browser', title: 'Browser' },
  { screen: 'settings', title: 'Settings' },
];

export function renderHome(ctx: Ctx): ViewNode {
  for (const tile of TILES) {
    ctx.on(`open:${tile.screen}`, () => ctx.go(tile.screen));
  }

  const now = new Date();
  let dateLine = now.toDateString();
  let hijriLine = '';
  try {
    const hijri = gregorianToHijri(now.getFullYear(), now.getMonth() + 1, now.getDate());
    hijriLine = `${hijri.dayOfWeek}, ${hijri.hd} ${hijri.monthName} (${hijri.monthNameAr}) ${hijri.hy} AH — ${hijri.source}`;
    dateLine = now.toDateString();
  } catch (e) {
    hijriLine = `Hijri conversion unavailable: ${(e as Error).message}`;
  }

  const header = headerBar('IMuslim Browser', ctx, 'AltNative edition — Bismillah');

  // Next-salah summary (only with real stored coordinates).
  const latText = ctx.store.getText('settings:lat');
  const lonText = ctx.store.getText('settings:lon');
  const hasLocation = latText !== null && lonText !== null && latText !== '' && lonText !== '';
  let salahSummary: any[] = [];
  if (hasLocation) {
    try {
      const times = computeSalah(Number(latText), Number(lonText), ctx.store.getText('settings:method') ?? 'MWL');
      const minutesNow = now.getHours() * 60 + now.getMinutes();
      const order: Array<[string, number]> = [
        ['Fajr', times.fajr], ['Sunrise', times.sunrise], ['Dhuhr', times.dhuhr],
        ['Asr', times.asr], ['Maghrib', times.maghrib], ['Isha', times.isha],
      ];
      const next = order.find(([, m]) => Number.isFinite(m) && m > minutesNow) ?? ['Fajr', order[0][1]];
      const delta = (next[1] > minutesNow ? next[1] - minutesNow : 1440 - minutesNow + next[1]);
      salahSummary = [
        card({}, [
          txt(`Next: ${next[0]} at ${formatClock(next[1])}`, { color: COLORS.green, fontSize: 15, fontWeight: 'bold', width: 'match' }),
          txt(`in about ${humanizeMinutes(delta)} (engine-computed for today)`, { color: COLORS.inkSoft, fontSize: 13, width: 'match' }),
        ]),
      ];
    } catch (e) {
      salahSummary = [
        card({ background: '#F7E8E4' }, [
          txt(`Salah computation failed honestly: ${(e as Error).message}`, { color: COLORS.danger, fontSize: 13, width: 'match' }),
        ]),
      ];
    }
  } else {
    salahSummary = [
      card({ background: COLORS.sand }, [
        txt('Set your location in Settings to see salah times and the qibla bearing.', { color: COLORS.ink, fontSize: 13, width: 'match' }),
      ]),
    ];
  }

  // App tiles: two per row.
  const tileRows: any[] = [];
  for (let i = 0; i < TILES.length; i += 2) {
    const pair = TILES.slice(i, i + 2);
    tileRows.push(row(
      { gap: DIM.pad, width: 'match' },
      pair.map((tile) => button(tile.title, `open:${tile.screen}`, {
        width: 'match',
        height: DIM.tileHeight,
        background: COLORS.green,
        color: COLORS.parchment,
        fontSize: 15,
        fontWeight: 'bold',
        cornerRadius: DIM.corner,
      })),
    ));
  }

  return screenScaffold(header, [
    txt(hijriLine, { color: COLORS.ink, fontSize: 14, width: 'match' }),
    txt(dateLine, { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
    ...salahSummary,
    view({ gap: DIM.pad, width: 'match' }, tileRows),
    txt(
      'Rendering: native Android views. Logic: QuickJS. Engine: BirrBrowserEngine. No WebView exists in this app.',
      { color: COLORS.inkSoft, fontSize: 12, width: 'match' },
    ),
  ]);
}
