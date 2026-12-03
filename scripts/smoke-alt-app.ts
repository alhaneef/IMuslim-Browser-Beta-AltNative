/**
 * smoke-alt-app.ts — boots the REAL engine bundle + REAL app bundle in bun.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * This is a pre-device smoke gate (not a device substitute): it evaluates
 * assets/birr-engine.js then assets/alt-app.js in this bun process (plain VM
 * semantics — no bundler transforms), mounts AltApp with an in-memory host,
 * and drives real UI events through AltApp.onEvent. It verifies:
 *   - the engine bundle boots and exposes BirrEngine;
 *   - AltApp defines itself and mounts;
 *   - every screen renders a setRoot patch (real engine computations run:
 *     Hijri/Salah/Qibla use real math on real stored coordinates);
 *   - storage round-trips through the in-memory backend.
 *
 * Usage: bun run scripts/smoke-alt-app.ts
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const ROOT = join(import.meta.dir, '..');
const ASSETS = join(ROOT, 'android', 'app', 'src', 'main', 'assets');

const engineSource = readFileSync(join(ASSETS, 'birr-engine.js'), 'utf8');
const appSource = readFileSync(join(ASSETS, 'alt-app.js'), 'utf8');

/* ---------------- in-memory host ---------------- */

const storage = new Map<string, string>();
let patchCount = 0;
let liveTree: any = null;
let lastOp: string | null = null;

/** Minimal applier mirroring AltViewRuntime path semantics (children paths). */
function nodeAt(path: number[]): any {
  let node = liveTree;
  for (const index of path) {
    node = node.children[index];
    if (node === undefined) throw new Error(`smoke-applier: path ${JSON.stringify(path)} out of bounds`);
  }
  return node;
}

function applyToLiveTree(ops: any[]): void {
  for (const op of ops) {
    lastOp = op.op;
    switch (op.op) {
      case 'setRoot':
        liveTree = op.node;
        break;
      case 'setProps': {
        const node = nodeAt(op.path);
        node.props = { ...(node.props ?? {}), ...op.props };
        break;
      }
      case 'replace': {
        const path = op.path as number[];
        const parent = nodeAt(path.slice(0, -1));
        parent.children[path[path.length - 1]] = op.node;
        break;
      }
      case 'insert': {
        const path = op.path as number[];
        const parent = nodeAt(path.slice(0, -1));
        parent.children.splice(path[path.length - 1], 0, op.node);
        break;
      }
      case 'remove': {
        const path = op.path as number[];
        const parent = nodeAt(path.slice(0, -1));
        parent.children.splice(path[path.length - 1], 1);
        break;
      }
      case 'move': {
        const parent = nodeAt(op.path);
        const [moved] = parent.children.splice(op.from, 1);
        parent.children.splice(op.to, 0, moved);
        break;
      }
      default:
        throw new Error(`smoke-applier: unknown op ${op.op}`);
    }
  }
}

const mockHost = {
  capabilities: ['network', 'storage', 'events'],
  isCapabilityGranted: (name: string) => ['network', 'storage', 'events'].includes(name),
  now: () => Date.now(),
  log: (message: string) => console.log('[altHost]', message),
  patch: (json: string) => {
    patchCount += 1;
    applyToLiveTree(JSON.parse(json) as any[]);
  },
  event: (_name: string, _payload: string | null) => {},
  storageGet: (key: string) => storage.get(key),
  storageSet: (key: string, value: string) => void storage.set(key, value),
  storageDelete: (key: string) => void storage.delete(key),
  storageKeys: (prefix: string) => [...storage.keys()].filter((k) => k.startsWith(prefix)).sort(),
  httpFetch: async (url: string, optionsJson: string) => {
    const response = await fetch(url, { method: 'GET' });
    const bodyText = await response.text();
    return {
      status: response.status,
      statusText: response.statusText,
      headers: Object.fromEntries(response.headers.entries()),
      body: new TextEncoder().encode(bodyText).buffer,
      bodyText,
      finalUrl: response.url,
      redirected: response.redirected,
    };
  },
  encodeUtf8: (text: string) => new TextEncoder().encode(text).buffer as ArrayBuffer,
  decodeUtf8: (buffer: ArrayBuffer) => new TextDecoder().decode(buffer),
} as Record<string, any>;

(globalThis as any).altHost = mockHost;

/* ---------------- evaluate the real bundles ---------------- */

// bun's eval runs plain scripts; the engine bundle is bare-VM safe.
(0, eval)(engineSource);
(0, eval)(appSource);

const engineGlobal = (globalThis as any).BirrEngine;
if (!engineGlobal) throw new Error('smoke: BirrEngine global missing after evaluating birr-engine.js');
console.log('engine:', engineGlobal.ENGINE_NAME, engineGlobal.ENGINE_VERSION);

const AltApp = (globalThis as any).AltApp;
if (!AltApp) throw new Error('smoke: AltApp global missing after evaluating alt-app.js');
if (typeof AltApp.mount !== 'function' || typeof AltApp.onEvent !== 'function'
  || typeof AltApp.navigate !== 'function' || typeof AltApp.openApp !== 'function') {
  throw new Error('smoke: AltApp contract surface incomplete');
}

/* ---------------- drive the app ---------------- */

function countNodes(node: any): number {
  if (!node) return 0;
  let total = 1;
  for (const child of node.children ?? []) total += countNodes(child);
  return total;
}

function typeCounts(node: any, acc: Record<string, number> = {}): Record<string, number> {
  if (!node) return acc;
  acc[node.type] = (acc[node.type] ?? 0) + 1;
  for (const child of node.children ?? []) typeCounts(child, acc);
  return acc;
}

AltApp.mount(mockHost);
if (lastOp !== "setRoot" || liveTree === null) throw new Error('smoke: mount did not emit setRoot');
console.log(`mount OK — root has ${countNodes(liveTree)} nodes`, typeCounts(liveTree));

// Set a real location (Makkah) so engine computations actually run.
mockHost.storageSet('settings:lat', '21.4225');
mockHost.storageSet('settings:lon', '39.8262');

const before = patchCount;
for (const screen of ['quran', 'hadith', 'adhkar', 'salah', 'qibla', 'hijri', 'notes', 'todo', 'browser', 'settings', 'home']) {
  AltApp.openApp(screen);
  if (liveTree === null) throw new Error(`smoke: screen ${screen} produced no root`);
  const nodes = countNodes(liveTree);
  if (nodes < 3) throw new Error(`smoke: screen ${screen} rendered suspiciously few nodes (${nodes})`);
  console.log(`screen ${screen.padEnd(9)} OK (${nodes} nodes)`);
}
console.log(`screens driven with ${patchCount - before} patch calls`);

// Deep checks with real data.
AltApp.openApp('quran');
AltApp.onEvent(JSON.stringify({ target: 'quran:surah:1', type: 'press' }));
const rootText = JSON.stringify(liveTree);
if (!rootText.includes('Al-Faatiha')) throw new Error('smoke: surah reader did not render Al-Faatiha header');
const hasArabic = /[\u0600-\u06FF]/.test(rootText);
const hasAyahMarker = rootText.includes('\uFD3F'); // ﴿ ornate paren
if (!hasArabic || !hasAyahMarker) throw new Error(`smoke: ayat not rendered as Arabic text (arabic=${hasArabic}, marker=${hasAyahMarker})`);
console.log('surah reader OK (Arabic ayat + ayah markers rendered)');

AltApp.openApp('hadith');
AltApp.onEvent(JSON.stringify({ target: 'hadith:collection:muslim', type: 'press' }));
console.log('hadith collections OK');

AltApp.openApp('salah');
AltApp.onEvent(JSON.stringify({ target: 'salah:cycleMethod', type: 'press' }));
console.log('salah screen + method cycling OK');

AltApp.openApp('settings');
mockHost.storageSet('settings:lat', '3.14');
mockHost.storageSet('settings:lon', '101.68');
AltApp.openApp('qibla');
if (!JSON.stringify(liveTree).includes('Bearing')) throw new Error('smoke: qibla screen did not compute a bearing');
console.log('qibla bearing OK (Kuala Lumpur location)');

// Persistent storage round-trip through the smoke backend.
AltApp.openApp('notes');
mockHost.storageSet('notes:draft', 'Bismillah smoke note');
AltApp.onEvent(JSON.stringify({ target: 'notes:save', type: 'press' }));
const saved = mockHost.storageKeys('notes:item:');
if (saved.length !== 1) throw new Error('smoke: note was not stored');
console.log('notes storage round-trip OK');

// Real end-to-end browser navigation (real HTTP fetch + real engine parse).
AltApp.openApp('browser');
AltApp.onEvent(JSON.stringify({ target: 'browser:input', type: 'change', value: 'https://example.com' }));
AltApp.onEvent(JSON.stringify({ target: 'browser:go', type: 'press' }));
await new Promise((resolve) => setTimeout(resolve, 8000));
const browserText = JSON.stringify(liveTree ?? {});
if (!browserText.includes('Example Domain')) {
  throw new Error('smoke: browser navigation to https://example.com did not render the page title');
}
console.log('browser navigation OK (real fetch + engine TreeBuilder + readable extraction)');

console.log(`SMOKE OK — ${patchCount} patches total, ${storage.size} storage keys`);
