/**
 * theme.ts — AltNative visual language (own palette; no other edition's assets).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 */

export const COLORS = {
  deepGreen: '#12402F',
  green: '#1F5C45',
  greenSoft: '#2E7257',
  ink: '#1F2A24',
  inkSoft: '#5A6B61',
  parchment: '#F6F2E9',
  card: '#FFFFFF',
  sand: '#E9DFC8',
  gold: '#B08A3E',
  danger: '#8C3A2B',
  white: '#FFFFFF',
  arabic: '#101B15',
} as const;

export const DIM = {
  pad: 16,
  padSmall: 8,
  headerHeight: 56,
  tileHeight: 52,
  corner: 12,
} as const;

/** Readable "1 h 23 m" style description of a minutes delta. */
export function humanizeMinutes(deltaMinutes: number): string {
  const total = Math.max(0, Math.round(deltaMinutes));
  const hours = Math.floor(total / 60);
  const minutes = total % 60;
  if (hours > 0) return `${hours} h ${minutes} m`;
  return `${minutes} m`;
}

/** Format "minutes since local midnight" as HH:MM (24h). */
export function formatClock(minutes: number): string {
  if (!Number.isFinite(minutes)) return '--:--';
  const m = ((Math.round(minutes) % 1440) + 1440) % 1440;
  const hh = String(Math.floor(m / 60)).padStart(2, '0');
  const mm = String(m % 60).padStart(2, '0');
  return `${hh}:${mm}`;
}

/** Clamp text for list previews. */
export function preview(text: string, max = 180): string {
  const compact = text.replace(/\s+/g, ' ').trim();
  return compact.length > max ? compact.slice(0, max) + '…' : compact;
}
