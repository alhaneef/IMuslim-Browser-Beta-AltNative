/**
 * hijri.ts — Hijri screen (real engine conversions both ways).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Today's Hijri date via BirrEngine.toHijri (Umm al-Qura table where
 * supported, tabular fallback — the engine reports which), plus a manual
 * converter Gregorian <-> Hijri driven by numeric inputs.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, errorCard, headerBar, input, row, screenScaffold, txt } from '../ui';
import { gregorianToHijri, hijriToGregorian } from '../engine';

export function renderHijri(ctx: Ctx, params: { convert?: string } = {}): ViewNode {
  const now = new Date();
  const todayLine = (() => {
    try {
      const h = gregorianToHijri(now.getFullYear(), now.getMonth() + 1, now.getDate());
      return `${h.dayOfWeek}, ${h.hd} ${h.monthName} (${h.monthNameAr}) ${h.hy} AH — source: ${h.source}`;
    } catch (e) {
      return `unavailable: ${(e as Error).message}`;
    }
  })();

  // ---- gregorian -> hijri ----
  const gState = {
    y: ctx.store.getText('hijri:gy') ?? String(now.getFullYear()),
    m: ctx.store.getText('hijri:gm') ?? String(now.getMonth() + 1),
    d: ctx.store.getText('hijri:gd') ?? String(now.getDate()),
  };
  ctx.on('hijri:toHijri', (_v, type) => {
    if (type === 'press' || type === 'submit') ctx.go('hijri', { convert: 'g2h' });
  });
  // ---- hijri -> gregorian ----
  const hState = {
    y: ctx.store.getText('hijri:hy') ?? '1447',
    m: ctx.store.getText('hijri:hm') ?? '1',
    d: ctx.store.getText('hijri:hd') ?? '1',
  };
  ctx.on('hijri:toGreg', (_v, type) => {
    if (type === 'press' || type === 'submit') ctx.go('hijri', { convert: 'h2g' });
  });

  let conversionResult: ViewNode[] = [];
  try {
    if (params.convert === 'g2h') {
      const result = gregorianToHijri(Number(gState.y), Number(gState.m), Number(gState.d));
      conversionResult = [
        card({}, [
          txt(`Gregorian ${gState.y}-${gState.m}-${gState.d} → Hijri ${result.hd} ${result.monthName} ${result.hy} AH (${result.dayOfWeek})`, {
            color: COLORS.green, fontSize: 15, fontWeight: 'bold', width: 'match',
          }),
        ]),
      ];
    } else if (params.convert === 'h2g') {
      const result = hijriToGregorian(Number(hState.y), Number(hState.m), Number(hState.d));
      conversionResult = [
        card({}, [
          txt(`Hijri ${hState.d}/${hState.m}/${hState.y} AH → Gregorian ${result.d}/${result.m}/${result.y}`, {
            color: COLORS.green, fontSize: 15, fontWeight: 'bold', width: 'match',
          }),
        ]),
      ];
    }
  } catch (e) {
    conversionResult = [errorCard(`Conversion failed honestly: ${(e as Error).message}`)];
  }

  const header = headerBar('Hijri calendar', ctx, 'BirrEngine Umm al-Qura / tabular');

  return screenScaffold(header, [
    card({}, [
      txt('Today', { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
      txt(todayLine, { color: COLORS.ink, fontSize: 15, fontWeight: 'bold', width: 'match' }),
    ]),
    card({}, [
      txt('Gregorian → Hijri', { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      row({ gap: DIM.padSmall, width: 'match' }, [
        input('hijri:gy', { width: 0, weight: 1, inputType: 'number', text: gState.y, placeholder: 'year' }),
        input('hijri:gm', { width: 0, weight: 1, inputType: 'number', text: gState.m, placeholder: 'month' }),
        input('hijri:gd', { width: 0, weight: 1, inputType: 'number', text: gState.d, placeholder: 'day' }),
      ]),
      button('Convert', 'hijri:toHijri', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
    ]),
    card({}, [
      txt('Hijri → Gregorian', { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      row({ gap: DIM.padSmall, width: 'match' }, [
        input('hijri:hy', { width: 0, weight: 1, inputType: 'number', text: hState.y, placeholder: 'year AH' }),
        input('hijri:hm', { width: 0, weight: 1, inputType: 'number', text: hState.m, placeholder: 'month' }),
        input('hijri:hd', { width: 0, weight: 1, inputType: 'number', text: hState.d, placeholder: 'day' }),
      ]),
      button('Convert', 'hijri:toGreg', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
    ]),
    ...conversionResult,
    txt(
      'Inputs persist in storage so values survive screen switches. The engine switches between the Umm al-Qura table (1343–1500 AH) and the tabular calendar, and reports which one produced the result.',
      { color: COLORS.inkSoft, fontSize: 11, width: 'match' },
    ),
  ]);
}
