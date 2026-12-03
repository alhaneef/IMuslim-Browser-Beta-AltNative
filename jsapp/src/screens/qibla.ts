/**
 * qibla.ts — Qibla screen (real engine great-circle bearing).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * BirrEngine.qiblaBearing(lat, lon) — true-north bearing to the Ka'bah.
 * The engine also provides qiblaBearingMagnetic(lat, lon, declinationDeg),
 * but the AltNative shell has no magnetometer/declination source yet, so only
 * the true bearing is shown and that limitation is stated honestly.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, screenScaffold, txt } from '../ui';
import { qibla } from '../engine';

function compassName(bearing: number): string {
  const sectors = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  const index = Math.round(((bearing % 360) + 360) % 360 / 45) % 8;
  return sectors[index];
}

export function renderQibla(ctx: Ctx): ViewNode {
  const latText = ctx.store.getText('settings:lat');
  const lonText = ctx.store.getText('settings:lon');
  const hasLocation = latText !== null && lonText !== null && latText !== '' && lonText !== '';

  ctx.on('qibla:openSettings', () => ctx.go('settings'));

  const header = headerBar('Qibla', ctx, hasLocation ? `lat ${latText} · lon ${lonText}` : 'no location set');

  if (!hasLocation) {
    return screenScaffold(header, [
      card({ background: COLORS.sand }, [
        txt('The qibla bearing needs your coordinates (Settings). No GPS permission is requested by this edition.', {
          color: COLORS.ink, fontSize: 14, width: 'match',
        }),
        button('Open Settings', 'qibla:openSettings', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
      ]),
    ]);
  }

  let bearing: number;
  try {
    bearing = qibla(Number(latText), Number(lonText));
  } catch (e) {
    return screenScaffold(header, [
      card({ background: '#F7E8E4' }, [
        txt(`Engine computation failed honestly: ${(e as Error).message}`, { color: COLORS.danger, fontSize: 14, width: 'match' }),
      ]),
    ]);
  }

  const normalized = Math.round(((bearing % 360) + 360) % 360 * 10) / 10;

  return screenScaffold(header, [
    card({}, [
      txt(`Bearing to the Ka'bah: ${normalized}° ${compassName(normalized)} (true north)`, {
        color: COLORS.green, fontSize: 18, fontWeight: 'bold', width: 'match',
      }),
      txt('Computed by BirrEngine.qiblaBearing — great-circle bearing on the WGS84 ellipsoid\u2019s sphere model, from your stored coordinates to 21.4225° N, 39.8262° E.', {
        color: COLORS.inkSoft, fontSize: 13, width: 'match',
      }),
    ]),
    card({ background: COLORS.sand }, [
      txt('Honest limitation: this screen shows the TRUE-north bearing. A magnetic-compass reading needs local declination (engine qiblaBearingMagnetic exists, but this shell has no declination source yet), and no device-sensor needle is implemented yet.', {
        color: COLORS.ink, fontSize: 13, width: 'match',
      }),
    ]),
    button('Open Settings', 'qibla:openSettings', { background: COLORS.greenSoft, color: COLORS.parchment, width: 'match' }),
  ]);
}
