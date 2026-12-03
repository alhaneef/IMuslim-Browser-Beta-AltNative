/**
 * engine.ts — typed facade over globalThis.BirrEngine.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * The BirrBrowserEngine bundle is evaluated BEFORE this bundle by the shell;
 * it exposes globalThis.BirrEngine. The app keeps the dependency at run time
 * (no build-time coupling) and fails honestly when the engine is absent.
 * Everything below delegates to the REAL engine — no re-implementations, no
 * mock computations.
 */

import type { ViewNode } from './types';

/* eslint-disable @typescript-eslint/no-explicit-any */
type Engine = any;

export function engine(): Engine | null {
  const candidate = (globalThis as Record<string, unknown>).BirrEngine;
  return (candidate as Engine) ?? null;
}

export function requireEngine(): Engine {
  const e = engine();
  if (e === null || e === undefined) {
    throw new Error('BirrEngine is not loaded — the shell must evaluate birr-engine.js first');
  }
  return e;
}

export const SALAH_METHODS: string[] = [
  'MWL', 'ISNA', 'Egypt', 'Makkah', 'Karachi', 'Dubai', 'Kuwait', 'Qatar',
  'Singapore', 'Turkey', 'Tehran',
];

export interface SalahTimesView {
  fajr: number;
  sunrise: number;
  dhuhr: number;
  asr: number;
  maghrib: number;
  isha: number;
}

/** Real engine computation: computeSalahTimes for today, device timezone. */
export function computeSalah(lat: number, lon: number, method: string): SalahTimesView {
  const e = requireEngine();
  const now = new Date();
  const input = {
    lat,
    lon,
    date: { y: now.getFullYear(), m: now.getMonth() + 1, d: now.getDate() },
    method,
    // QuickJS Date is available in the VM; offset is minutes EAST of UTC.
    timezoneMinutes: -now.getTimezoneOffset(),
  };
  const times = e.computeSalahTimes(input);
  return {
    fajr: times.fajr,
    sunrise: times.sunrise,
    dhuhr: times.dhuhr,
    asr: times.asr,
    maghrib: times.maghrib,
    isha: times.isha,
  };
}

/** Real engine computation: great-circle bearing to the Ka'bah. */
export function qibla(lat: number, lon: number): number {
  return requireEngine().qiblaBearing(lat, lon);
}

export interface HijriView {
  hy: number;
  hm: number;
  hd: number;
  monthName: string;
  monthNameAr: string;
  dayOfWeek: string;
  source: string;
}

export function gregorianToHijri(y: number, m: number, d: number): HijriView {
  const r = requireEngine().toHijri({ y, m, d });
  return {
    hy: r.hy, hm: r.hm, hd: r.hd,
    monthName: r.monthName, monthNameAr: r.monthNameAr,
    dayOfWeek: r.dayOfWeek, source: String(r.source),
  };
}

export function hijriToGregorian(hy: number, hm: number, hd: number): { y: number; m: number; d: number } {
  const r = requireEngine().fromHijri(hy, hm, hd);
  return { y: r.y, m: r.m, d: r.d };
}

/** Real engine HTML parse (TreeBuilder). Returns the document node. */
export function parseHtml(html: string): { doc: any; errors: string[] } {
  const e = requireEngine();
  const result = e.TreeBuilder.parse(html);
  return { doc: result.doc, errors: result.errors ?? [] };
}

/** Parse and serialize a URL with the engine's URL parser. */
export function resolveUrl(base: string, candidate: string): string | null {
  const e = requireEngine();
  try {
    const parsed = e.parseUrl(candidate, base !== '' ? base : undefined);
    if (parsed === null || parsed === undefined) return candidate;
    return e.serializeUrl(parsed) as string;
  } catch (err) {
    return null;
  }
}

export function absoluteUrl(url: string): string | null {
  const e = requireEngine();
  try {
    const parsed = e.parseUrl(url);
    return e.serializeUrl(parsed) as string;
  } catch (err) {
    return null;
  }
}

/**
 * computeStyles-lite: per-element computed style via the engine cascade
 * (UA sheet applied inside computeElementStyle). Returns the fields the
 * readable renderer maps to native text props.
 */
export function elementStyleLite(el: any): { fontSizePx: number; fontWeight: number; color: string | null } {
  const e = requireEngine();
  try {
    const parent = e.initialStyle();
    const style = e.computeElementStyle(el, [], parent, { fs: 16 });
    const color = style && style.color && typeof style.color === 'object' && Number.isFinite(style.color.r)
      ? `rgb(${Math.round(style.color.r)},${Math.round(style.color.g)},${Math.round(style.color.b)})`
      : null;
    return {
      fontSizePx: style?.fontSizePx ?? 16,
      fontWeight: style?.fontWeight ?? 400,
      color,
    };
  } catch (err) {
    return { fontSizePx: 16, fontWeight: 400, color: null };
  }
}
