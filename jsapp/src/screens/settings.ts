/**
 * settings.ts — Settings screen (location + salah method, stored locally).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * The AltNative edition requests NO location permission: coordinates are
 * entered by hand and stored on-device through altHost storage (SQLite).
 * Validation is honest — invalid values are rejected with an explanation and
 * never silently clamped into fake data.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, errorCard, headerBar, input, row, screenScaffold, txt } from '../ui';
import { SALAH_METHODS } from '../engine';

export function renderSettings(ctx: Ctx): ViewNode {
  ctx.on('settings:lat', (v, type) => { if (type === 'change' && typeof v === 'string') ctx.host.storageSet('settings:lat', v); });
  ctx.on('settings:lon', (v, type) => { if (type === 'change' && typeof v === 'string') ctx.host.storageSet('settings:lon', v); });
  ctx.on('settings:method', (v, type) => { if (type === 'change' && typeof v === 'string') ctx.host.storageSet('settings:method', v); });
  ctx.on('settings:save', (value, type) => {
    if (type !== 'press' && type !== 'submit') return;
    const lat = (typeof value === 'string' && value !== '' ? value : ctx.host.storageGet('settings:lat') ?? '').trim();
    if (lat === '') return;
    const latNum = Number(lat);
    if (!Number.isFinite(latNum) || latNum < -90 || latNum > 90) {
      ctx.host.storageSet('settings:saveError', `Latitude "${lat}" is not a number in [-90, 90].`);
      ctx.go('settings');
      return;
    }
    ctx.host.storageSet('settings:lat', String(latNum));
    ctx.host.storageSet('settings:saveError', '');
    ctx.go('settings');
  });
  ctx.on('settings:saveLon', (value, type) => {
    if (type !== 'press' && type !== 'submit') return;
    const lon = (typeof value === 'string' && value !== '' ? value : ctx.host.storageGet('settings:lon') ?? '').trim();
    if (lon === '') return;
    const lonNum = Number(lon);
    if (!Number.isFinite(lonNum) || lonNum < -180 || lonNum > 180) {
      ctx.host.storageSet('settings:saveError', `Longitude "${lon}" is not a number in [-180, 180].`);
      ctx.go('settings');
      return;
    }
    ctx.host.storageSet('settings:lon', String(lonNum));
    ctx.host.storageSet('settings:saveError', '');
    ctx.go('settings');
  });
  ctx.on('settings:clear', () => {
    ctx.store.del('settings:lat');
    ctx.store.del('settings:lon');
    ctx.store.del('settings:method');
    ctx.store.del('settings:saveError');
    ctx.go('settings');
  });

  const latText = ctx.host.storageGet('settings:lat') ?? '';
  const lonText = ctx.host.storageGet('settings:lon') ?? '';
  const methodText = ctx.host.storageGet('settings:method') ?? 'MWL';
  const saveError = ctx.host.storageGet('settings:saveError') ?? '';

  const header = headerBar('Settings', ctx, 'stored on-device (SQLite) — no GPS permission requested');

  return screenScaffold(header, [
    ...(saveError !== '' ? [errorCard(saveError)] : []),
    card({}, [
      txt('Location (decimal degrees)', { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      row({ gap: DIM.padSmall, width: 'match' }, [
        input('settings:lat', {
          width: 0, weight: 1, inputType: 'number',
          placeholder: 'latitude, e.g. 21.4225',
          ...(latText !== '' ? { text: latText } : {}),
        }),
        button('Save lat', 'settings:save', { background: COLORS.green, color: COLORS.parchment }),
      ]),
      row({ gap: DIM.padSmall, width: 'match' }, [
        input('settings:lon', {
          width: 0, weight: 1, inputType: 'number',
          placeholder: 'longitude, e.g. 39.8262',
          ...(lonText !== '' ? { text: lonText } : {}),
        }),
        button('Save lon', 'settings:saveLon', { background: COLORS.green, color: COLORS.parchment }),
      ]),
      txt(`Saved: lat=${latText === '' ? '—' : latText} · lon=${lonText === '' ? '—' : lonText}`, {
        color: COLORS.inkSoft, fontSize: 12, width: 'match',
      }),
      txt('Example: Makkah is lat 21.4225, lon 39.8262. Values are validated and stored verbatim; nothing is invented.', {
        color: COLORS.inkSoft, fontSize: 11, width: 'match',
      }),
    ]),
    card({}, [
      txt('Salah calculation method', { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      input('settings:method', {
        width: 'match',
        placeholder: 'one of: ' + SALAH_METHODS.join(', '),
        ...(methodText !== 'MWL' ? { text: methodText } : {}),
      }),
      txt(
        `Active: ${SALAH_METHODS.includes(methodText) ? methodText : 'MWL (fallback — saved value was invalid)'}. Supported by the engine: ${SALAH_METHODS.join(', ')}.`,
        { color: COLORS.inkSoft, fontSize: 12, width: 'match' },
      ),
    ]),
    button('Clear settings', 'settings:clear', { background: COLORS.sand, color: COLORS.ink, width: 'match' }),
    txt(
      'Capability allowlist (from assets/alt/app.json): ' + JSON.stringify(ctx.host.capabilities) + '. Everything the JS bundle can do is listed there — deny by default.',
      { color: COLORS.inkSoft, fontSize: 11, width: 'match' },
    ),
  ]);
}
