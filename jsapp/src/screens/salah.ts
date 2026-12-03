/**
 * salah.ts — Salah times screen (real engine computation).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Uses BirrEngine.computeSalahTimes with the user's stored coordinates and
 * calculation method (Settings screen), the device timezone, and today's date.
 * Without coordinates the screen asks for them honestly (no silent defaults,
 * no GPS permission — coordinates are manual by design).
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM, formatClock, humanizeMinutes } from '../theme';
import { button, card, headerBar, row, screenScaffold, txt } from '../ui';
import { SALAH_METHODS, computeSalah } from '../engine';

type SalahKey = 'fajr' | 'sunrise' | 'dhuhr' | 'asr' | 'maghrib' | 'isha';
interface Times { fajr: number; sunrise: number; dhuhr: number; asr: number; maghrib: number; isha: number }

const LABELS: Array<[string, SalahKey]> = [
  ['Fajr', 'fajr'],
  ['Sunrise', 'sunrise'],
  ['Dhuhr', 'dhuhr'],
  ['Asr', 'asr'],
  ['Maghrib', 'maghrib'],
  ['Isha', 'isha'],
];

export function renderSalah(ctx: Ctx): ViewNode {
  const latText = ctx.store.getText('settings:lat');
  const lonText = ctx.store.getText('settings:lon');
  const method = ctx.store.getText('settings:method') ?? 'MWL';
  const hasLocation = latText !== null && lonText !== null && latText !== '' && lonText !== '';

  ctx.on('salah:openSettings', () => ctx.go('settings'));
  ctx.on('salah:cycleMethod', () => {
    const index = SALAH_METHODS.indexOf(method);
    const nextMethod = SALAH_METHODS[(index + 1) % SALAH_METHODS.length];
    ctx.store.setText('settings:method', nextMethod);
    ctx.go('salah');
  });

  const header = headerBar('Salah times', ctx, hasLocation ? `lat ${latText} · lon ${lonText}` : 'no location set');

  if (!hasLocation) {
    return screenScaffold(header, [
      card({ background: COLORS.sand }, [
        txt('Salah times need coordinates. The AltNative edition does not request GPS permission; you enter latitude/longitude manually (stored on-device in SQLite).', {
          color: COLORS.ink, fontSize: 14, width: 'match',
        }),
        button('Open Settings', 'salah:openSettings', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
      ]),
    ]);
  }

  let times: Times;
  try {
    times = computeSalah(Number(latText), Number(lonText), method) as unknown as Times;
  } catch (e) {
    return screenScaffold(header, [
      card({ background: '#F7E8E4' }, [
        txt(`Engine computation failed honestly: ${(e as Error).message}`, { color: COLORS.danger, fontSize: 14, width: 'match' }),
        button('Open Settings', 'salah:openSettings', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
      ]),
    ]);
  }

  const now = new Date();
  const minutesNow = now.getHours() * 60 + now.getMinutes();
  const nextEntry = LABELS.filter(([, key]) => key !== 'sunrise')
    .find(([, key]) => Number.isFinite(times[key]) && times[key] > minutesNow) ?? LABELS[0];
  const nextTime = times[nextEntry[1]];
  const delta = (nextTime > minutesNow ? nextTime - minutesNow : 1440 - minutesNow + nextTime);

  const rows = LABELS.map(([label, key]) =>
    row(
      {
        width: 'match',
        padding: DIM.padSmall + 2,
        background: key === nextEntry[1] ? COLORS.sand : COLORS.card,
        cornerRadius: 8,
        gap: DIM.pad,
      },
      [
        txt(label, { color: COLORS.ink, fontSize: 16, fontWeight: 'bold' }),
        txt(formatClock(times[key]), {
          color: key === nextEntry[1] ? COLORS.deepGreen : COLORS.inkSoft,
          fontSize: 16,
        }),
      ],
    ),
  );

  return screenScaffold(header, [
    card({}, [
      txt(`Next: ${nextEntry[0]} at ${formatClock(nextTime)}`, {
        color: COLORS.green, fontSize: 17, fontWeight: 'bold', width: 'match',
      }),
      txt(`in about ${humanizeMinutes(delta)}`, { color: COLORS.inkSoft, fontSize: 13, width: 'match' }),
    ]),
    ...rows,
    row({ gap: DIM.padSmall, width: 'match' }, [
      button(`Method: ${method}`, 'salah:cycleMethod', { background: COLORS.greenSoft, color: COLORS.parchment, width: 'match' }),
      button('Location…', 'salah:openSettings', { background: COLORS.greenSoft, color: COLORS.parchment, width: 'match' }),
    ]),
    txt(
      'Computed by BirrEngine.computeSalahTimes (real astronomy, no network) for today\u2019s civil date in the device timezone.',
      { color: COLORS.inkSoft, fontSize: 11, width: 'match' },
    ),
  ]);
}
