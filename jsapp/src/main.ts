/**
 * main.ts — IMuslim Browser AltNative app bundle entry.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Defines globalThis.AltApp with the documented shell contract:
 *   AltApp.mount(host)     — boot the suite (MainActivity calls this last)
 *   AltApp.onEvent(json)   — native UI events from AltViewRuntime
 *   AltApp.navigate(url)   — ACTION_VIEW intents / external links
 *   AltApp.openApp(name)   — programmatic screen switches
 *
 * Honest boot contract: if globalThis.BirrEngine is missing (the shell must
 * evaluate birr-engine.js FIRST) the app renders an honest failure screen —
 * it never silently degrades to fake computations.
 */

import type { AltAppContract, AltEvent, AltHost, ViewNode } from './types';
import { bindHost, clearRegistry, dispatchEvent, register, setRoot, txt, view, card } from './ui';
import type { Ctx, ScreenName } from './ctx';
import { COLORS, DIM } from './theme';
import { engine } from './engine';

import { renderHome } from './screens/home';
import { renderQuran } from './screens/quran';
import { renderHadith } from './screens/hadith';
import { renderAdhkar } from './screens/adhkar';
import { renderSalah } from './screens/salah';
import { renderQibla } from './screens/qibla';
import { renderHijri } from './screens/hijri';
import { renderNotes } from './screens/notes';
import { renderTodo } from './screens/todo';
import { renderBrowser, beginNavigation } from './screens/browser';
import { renderSettings } from './screens/settings';

let appHost: AltHost | null = null;

/* ------------------------------------------------------------------ */
/* Storage helpers (altHost -> SQLite persistence)                    */
/* ------------------------------------------------------------------ */

function makeStore(host: AltHost) {
  return {
    getJson<T>(key: string): T | null {
      const raw = host.storageGet(key);
      if (raw === undefined || raw === null) return null;
      try {
        return JSON.parse(raw) as T;
      } catch (e) {
        host.log(`storage: corrupt JSON for ${key} — treated as absent`);
        return null;
      }
    },
    setJson(key: string, value: unknown): void {
      host.storageSet(key, JSON.stringify(value));
    },
    getText(key: string): string | null {
      const raw = host.storageGet(key);
      return raw === undefined ? null : raw;
    },
    setText(key: string, value: string): void {
      host.storageSet(key, value);
    },
    del(key: string): void {
      host.storageDelete(key);
    },
    keys(prefix: string): string[] {
      return host.storageKeys(prefix);
    },
  };
}

/* ------------------------------------------------------------------ */
/* Screen router                                                      */
/* ------------------------------------------------------------------ */

const SCREENS: ScreenName[] = [
  'home', 'quran', 'hadith', 'adhkar', 'salah', 'qibla', 'hijri', 'notes', 'todo', 'browser', 'settings',
];

function renderScreen(ctx: Ctx, screen: ScreenName, params: Record<string, unknown> | undefined): ViewNode {
  switch (screen) {
    case 'quran': return renderQuran(ctx, params as { surah?: number });
    case 'hadith': return renderHadith(ctx, params as { collection?: string; detail?: string; query?: string });
    case 'adhkar': return renderAdhkar(ctx, params as { set?: string });
    case 'salah': return renderSalah(ctx);
    case 'qibla': return renderQibla(ctx);
    case 'hijri': return renderHijri(ctx, params as { convert?: string });
    case 'notes': return renderNotes(ctx);
    case 'todo': return renderTodo(ctx);
    case 'browser': return renderBrowser(ctx, params as { navigate?: string });
    case 'settings': return renderSettings(ctx);
    case 'home':
    default: return renderHome(ctx);
  }
}

function makeCtx(host: AltHost): Ctx {
  const ctx: Ctx = {
    host,
    on: (target, handler) => register(target, (ev) => handler(ev.value ?? null, ev.type)),
    go: (screen, params) => open(ctx, screen, params),
    store: makeStore(host),
  };
  return ctx;
}

function open(ctx: Ctx, screen: ScreenName, params?: Record<string, unknown>): void {
  if (!SCREENS.includes(screen)) {
    ctx.host.log(`openApp: unknown screen "${screen}" — staying put (honest refusal)`);
    return;
  }
  clearRegistry();
  const tree = renderScreen(ctx, screen, params);
  setRoot(tree);
  // Browser intent navigations happen AFTER the root swap (paths are live).
  if (screen === 'browser' && params && typeof params.navigate === 'string' && params.navigate !== '') {
    beginNavigation(ctx, params.navigate);
  }
}

/* ------------------------------------------------------------------ */
/* Honest failure screen (native views; no WebView, ever)             */
/* ------------------------------------------------------------------ */

function failureScreen(message: string): ViewNode {
  return view({ width: 'match', height: 'match' }, [
    card(
      { background: '#12402F', cornerRadius: 0, elevation: 0, padding: DIM.pad },
      [
        txt('IMuslim Browser — AltNative', { color: COLORS.parchment, fontSize: 18, fontWeight: 'bold', width: 'match' }),
        txt('The app bundle refused to continue (honest failure):', { color: COLORS.sand, fontSize: 14, width: 'match' }),
        txt(message, { color: '#F2C9BF', fontSize: 13, width: 'match' }),
      ],
    ),
  ]);
}

/* ------------------------------------------------------------------ */
/* The AltApp contract                                                */
/* ------------------------------------------------------------------ */

export const AltApp: AltAppContract = {
  mount(host: AltHost): void {
    appHost = host;
    bindHost(host);
    host.log('AltApp.mount — AltNative app bundle booted in QuickJS');

    if (engine() === null) {
      // Contract violation by the shell: engine bundle not evaluated first.
      setRoot(failureScreen(
        'globalThis.BirrEngine is not defined. The shell must evaluate assets/birr-engine.js before assets/alt-app.js. No mock engine will be substituted.',
      ));
      return;
    }

    const ctx = makeCtx(host);
    host.log(`engine ${String((engine() as Record<string, unknown>).ENGINE_NAME)} ${String((engine() as Record<string, unknown>).ENGINE_VERSION)}; capabilities: ${JSON.stringify(host.capabilities)}`);
    open(ctx, 'home');
  },

  onEvent(json: string): void {
    dispatchEvent(json);
  },

  navigate(url: string): void {
    if (appHost === null) return;
    open(makeCtx(appHost), 'browser', { navigate: url });
  },

  openApp(name: string): void {
    if (appHost === null) return;
    open(makeCtx(appHost), name as ScreenName);
  },
};

// Belt and braces: the shell's mount check reads the global directly.
(globalThis as Record<string, unknown>).AltApp = AltApp;

// Keep the event type import referenced for documentation purposes.
export type { AltEvent, ViewNode };
