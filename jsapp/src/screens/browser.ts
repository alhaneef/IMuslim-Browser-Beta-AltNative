/**
 * browser.ts — the Browser app (the edition's actual browser surface).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Real pipeline, no WebView:
 *   altHost.httpFetch (platform TLS via HttpURLConnection)
 *   → BirrEngine.TreeBuilder.parse (WHATWG-aligned HTML parsing)
 *   → readable-text extraction with computeStyles-lite (engine cascade)
 *   → native view patches (content region swapped with the "replace" op).
 *
 * Address bar accepts a bare host (https:// is prepended) or a full URL.
 * History is persisted in altHost storage (SQLite).
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, input, replaceAt, row, screenScaffold, setProps, txt, view, register } from '../ui';
import { parseHtml } from '../engine';
import { extractReadable, type ReadablePage } from '../extract';

const STATUS_PATH = [1, 0, 1];
const CONTENT_PATH = [1, 0, 2];

interface HistoryRecord {
  url: string;
  title: string;
  ts: number;
}

function statusText(ctx: Ctx): string {
  return ctx.host.storageGet('browser:status') ?? 'Idle.';
}

export function renderBrowser(ctx: Ctx, params: { navigate?: string } = {}): ViewNode {
  ctx.on('browser:input', (value, type) => {
    if (type === 'change' && typeof value === 'string') ctx.host.storageSet('browser:url', value);
  });
  ctx.on('browser:go', (value, type) => {
    if (type === 'press' || type === 'submit') {
      const target = (type === 'submit' && typeof value === 'string' && value !== ''
        ? value
        : ctx.host.storageGet('browser:url') ?? '') .trim();
      if (target !== '') navigate(ctx, target);
    }
  });
  ctx.on('browser:home', () => {
    ctx.host.storageSet('browser:status', 'Start page.');
    replaceAt(CONTENT_PATH, startContent(ctx));
    setProps(STATUS_PATH, { text: 'Start page.' });
  });

  const header = headerBar('Browser', ctx, 'fetch → TreeBuilder → readable native text');
  const storedUrl = ctx.host.storageGet('browser:url') ?? '';

  const tree = screenScaffold(header, [
    row({ gap: DIM.padSmall, width: 'match' }, [
      input('browser:input', {
        width: 0,
        weight: 1,
        placeholder: 'URL (example.org or https://…)',
        singleLine: true,
        ...(storedUrl !== '' ? { text: storedUrl } : {}),
      }),
      button('Go', 'browser:go', { background: COLORS.green, color: COLORS.parchment }),
    ]),
    txt(statusText(ctx), { color: COLORS.inkSoft, fontSize: 12, width: 'match', testID: 'browser:status' }),
    startContent(ctx),
  ]);
  return tree;
}

/**
 * Kick a navigation AFTER the browser screen root is applied. Called by the
 * shell for ACTION_VIEW intents (AltApp.navigate) — never during render.
 */
export function beginNavigation(ctx: Ctx, rawUrl: string): void {
  navigate(ctx, rawUrl);
}

/* ------------------------------------------------------------------ */
/* Start page                                                         */
/* ------------------------------------------------------------------ */

function startContent(ctx: Ctx): ViewNode {
  const history = ctx.store.keys('browser:history:')
    .map((key) => ctx.store.getJson<HistoryRecord>(key))
    .filter((h): h is HistoryRecord => h !== null)
    .sort((a, b) => b.ts - a.ts)
    .slice(0, 8);

  for (const record of history) {
    ctx.on(`browser:hist:${record.ts}`, () => navigate(ctx, record.url));
  }

  return view({ gap: DIM.pad, width: 'match' }, [
    card({}, [
      txt('IMuslim Browser — AltNative', { color: COLORS.green, fontSize: 16, fontWeight: 'bold', width: 'match' }),
      txt(
        'Enter a URL above. Pages are fetched over real HTTPS, parsed by the BirrBrowserEngine HTML tree builder, and rendered as readable native text blocks — no WebView anywhere in this app.',
        { color: COLORS.ink, fontSize: 13, width: 'match' },
      ),
    ]),
    ...(history.length > 0
      ? [
          txt('Recent pages (stored locally):', { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
          ...history.map((record) =>
            card({}, [
              txt(record.title === '' ? record.url : record.title, {
                color: COLORS.ink, fontSize: 14, width: 'match',
                testID: `browser:hist:${record.ts}`,
              }),
              txt(record.url, { color: COLORS.inkSoft, fontSize: 11, width: 'match' }),
            ]),
          ),
        ]
      : []),
  ]);
}

/* ------------------------------------------------------------------ */
/* Navigation + rendering                                             */
/* ------------------------------------------------------------------ */

function normalizeUrl(candidate: string): string {
  const trimmed = candidate.trim();
  if (trimmed === '') return '';
  if (/^https?:\/\//i.test(trimmed)) return trimmed;
  return 'https://' + trimmed;
}

function navigate(ctx: Ctx, rawUrl: string): void {
  const url = normalizeUrl(rawUrl);
  if (url === '') return;
  ctx.host.storageSet('browser:url', url);
  setProps(STATUS_PATH, { text: `Loading ${url} …` });

  ctx.host.httpFetch(url, { timeoutMs: 20000, maxBodyBytes: 5242880 })
    .then((response) => {
      if (response.status < 200 || response.status >= 300) {
        fail(ctx, url, `HTTP ${response.status} ${response.statusText ?? ''}`.trim(), response.bodyText);
        return;
      }
      const contentType = contentTypeOf(response);
      const bodyText = response.bodyText ?? '';
      if (!looksLikeHtml(contentType, bodyText)) {
        showPlain(ctx, url, response, contentType);
        return;
      }
      let page: ReadablePage;
      try {
        const { doc, errors } = parseHtml(bodyText);
        page = extractReadable(doc, response.finalUrl, bodyText, errors.length);
      } catch (e) {
        fail(ctx, url, `Engine parse failed: ${(e as Error).message}`, bodyText);
        return;
      }
      recordHistory(ctx, url, page.title);
      renderPage(ctx, url, page);
    })
    .catch((err: Error) => {
      fail(ctx, url, `Fetch failed: ${err?.message ?? String(err)}`, null);
    });
}

function contentTypeOf(response: { headers: Record<string, string[]> }): string {
  const headers = response.headers ?? {};
  for (const key of Object.keys(headers)) {
    if (key.toLowerCase() === 'content-type') {
      const values = headers[key];
      return Array.isArray(values) && values.length > 0 ? String(values[0]).toLowerCase() : '';
    }
  }
  return '';
}

function looksLikeHtml(contentType: string, bodyText: string): boolean {
  if (contentType.includes('html') || contentType === '' || contentType.startsWith('text/')) {
    if (contentType.includes('json')) return false;
    const head = bodyText.slice(0, 2000).toLowerCase();
    return head.includes('<!doctype html') || head.includes('<html') || head.includes('<head') || head.includes('<body') || contentType.includes('html');
  }
  return false;
}

function fail(ctx: Ctx, url: string, message: string, bodyPreview: string | null): void {
  ctx.host.storageSet('browser:status', message);
  setProps(STATUS_PATH, { text: message });
  const children: ViewNode[] = [
    card({ background: '#F7E8E4' }, [
      txt(`Could not render ${url}`, { color: COLORS.danger, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      txt(message, { color: COLORS.danger, fontSize: 13, width: 'match' }),
    ]),
  ];
  if (bodyPreview !== null && bodyPreview.trim() !== '') {
    children.push(card({}, [
      txt('Response preview (honest, unrendered):', { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
      txt(bodyPreview.slice(0, 1200), { color: COLORS.ink, fontSize: 13, width: 'match' }),
    ]));
  }
  replaceAt(CONTENT_PATH, view({ gap: DIM.pad, width: 'match' }, children));
}

function showPlain(
  ctx: Ctx,
  url: string,
  response: { status: number; finalUrl: string; bodyText: string | null },
  contentType: string,
): void {
  const message = `HTTP ${response.status} · ${contentType || 'unknown content-type'} · non-HTML shown as text`;
  ctx.host.storageSet('browser:status', message);
  setProps(STATUS_PATH, { text: message });
  const text = (response.bodyText ?? '').slice(0, 4000);
  replaceAt(CONTENT_PATH, view({ gap: DIM.pad, width: 'match' }, [
    card({}, [
      txt(url, { color: COLORS.green, fontSize: 13, width: 'match' }),
      txt('Non-HTML content: showing a text preview.', { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
      txt(text, { color: COLORS.ink, fontSize: 13, width: 'match' }),
    ]),
  ]));
}

function renderPage(ctx: Ctx, url: string, page: ReadablePage): void {
  const status = `Done — HTTP OK · ${page.blocks.length} blocks · ${page.elementCount} elements · ${page.parseErrors} parse notes`;
  ctx.host.storageSet('browser:status', status);
  setProps(STATUS_PATH, { text: status });

  const children: ViewNode[] = [
    card({}, [
      txt(page.title === '' ? url : page.title, { color: COLORS.green, fontSize: 17, fontWeight: 'bold', width: 'match' }),
      txt(url, { color: COLORS.inkSoft, fontSize: 11, width: 'match' }),
    ]),
  ];
  if (page.blocks.length === 0) {
    children.push(card({ background: COLORS.sand }, [
      txt('No readable text blocks found on this page (honest result — the document may be empty, JS-driven, or composed of unsupported elements).', {
        color: COLORS.ink, fontSize: 13, width: 'match',
      }),
    ]));
  }
  for (const block of page.blocks) {
    children.push(txt(block.text, {
      color: block.color ?? COLORS.ink,
      fontSize: block.fontSize,
      fontWeight: block.bold ? 'bold' : 'normal',
      width: 'match',
    }));
  }
  if (page.links.length > 0) {
    const linkNodes: ViewNode[] = [
      txt(`Links on this page (${page.links.length}, resolved by the engine URL parser):`, {
        color: COLORS.inkSoft, fontSize: 12, width: 'match',
      }),
    ];
    page.links.forEach((link, index) => {
      const target = `browser:link:${index}`;
      register(target, () => navigate(ctx, link.href));
      linkNodes.push(txt(link.text, {
        color: COLORS.green, fontSize: 13, width: 'match', testID: target,
      }));
    });
    children.push(card({}, linkNodes));
  }
  replaceAt(CONTENT_PATH, view({ gap: DIM.padSmall + 4, width: 'match' }, children));
}

function recordHistory(ctx: Ctx, url: string, title: string): void {
  const ts = Math.round(ctx.host.now());
  ctx.store.setJson(`browser:history:${ts}`, { url, title, ts });
}
