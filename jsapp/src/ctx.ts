/**
 * ctx.ts — the per-app context handed to every screen module.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 */

import type { AltHost } from './types';

/** Screen identifiers (AltApp.openApp / ctx.go). */
export type ScreenName =
  | 'home'
  | 'quran'
  | 'hadith'
  | 'adhkar'
  | 'salah'
  | 'qibla'
  | 'hijri'
  | 'notes'
  | 'todo'
  | 'browser'
  | 'settings';

export interface Ctx {
  /** The friendly host surface (globalThis.altHost). */
  host: AltHost;
  /** Register a handler for the current screen's event targets. */
  on: (target: string, handler: (value: string | null, type: string) => void) => void;
  /** Navigate to a screen (renders it and swaps the root). */
  go: (screen: ScreenName, params?: Record<string, unknown>) => void;
  /** JSON-backed persistent storage helpers (altHost.storage*, SQLite). */
  store: {
    getJson<T>(key: string): T | null;
    setJson(key: string, value: unknown): void;
    getText(key: string): string | null;
    setText(key: string, value: string): void;
    del(key: string): void;
    keys(prefix: string): string[];
  };
}
