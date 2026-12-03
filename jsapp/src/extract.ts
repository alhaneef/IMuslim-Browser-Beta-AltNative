/**
 * extract.ts — readable-text extraction over the engine's parsed DOM.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * The pipeline is: altHost.httpFetch (real TLS) → BirrEngine.TreeBuilder.parse
 * (real WHATWG-aligned HTML parsing) → this module walks the resulting BNode
 * tree and extracts readable blocks (h1–h6, p, li, blockquote, pre, td, th,
 * dt, dd, figcaption, summary) with computeStyles-lite font info from the
 * engine cascade (UA sheet + author <style> sheets), plus a capped links list
 * resolved through the engine's URL parser. Nothing here fakes content.
 */

import { elementStyleLite, engine } from './engine';

export interface ReadableBlock {
  text: string;
  fontSize: number;
  bold: boolean;
  color: string | null;
}

export interface ReadableLink {
  href: string;
  text: string;
}

export interface ReadablePage {
  title: string;
  blocks: ReadableBlock[];
  links: ReadableLink[];
  elementCount: number;
  parseErrors: number;
  authorSheets: number;
}

const BLOCK_TAGS = new Set([
  'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  'p', 'li', 'blockquote', 'pre',
  'td', 'th', 'dt', 'dd', 'figcaption', 'summary',
]);

const SKIP_TAGS = new Set(['script', 'style', 'noscript', 'template', 'svg', 'meta', 'link']);

const MAX_BLOCKS = 250;
const MAX_LINKS = 30;
const MAX_BLOCK_CHARS = 2000;

const HEADING_SIZES: Record<string, number> = {
  h1: 24, h2: 21, h3: 18, h4: 16, h5: 15, h6: 14,
};

export function extractReadable(doc: any, baseUrl: string, htmlText: string, parseErrors: number): ReadablePage {
  const blocks: ReadableBlock[] = [];
  const links: ReadableLink[] = [];
  const seenLinks = new Set<string>();
  let elementCount = 0;
  let title = '';
  let authorSheets = 0;

  // Author sheets: inline <style> content parsed with the engine CSS parser.
  const authorSheetNodes: string[] = [];
  collectStyleText(doc, authorSheetNodes);
  const sheets = authorSheetNodes
    .map((cssText) => ({ origin: 'author', sheet: parseCssSafe(cssText) }))
    .filter((entry) => entry.sheet !== null);
  authorSheets = sheets.length;

  function walk(node: any): void {
    if (node === null || node === undefined) return;
    if (node.kind === 0) { // Document
      for (const child of node.children) walk(child);
      return;
    }
    if (node.kind !== 1) return; // Elements only for blocks/links
    elementCount += 1;
    const tag = String(node.name || '').toLowerCase();

    if (tag === 'title' && title === '') {
      title = textOf(node).trim();
      return;
    }
    if (SKIP_TAGS.has(tag)) return;

    if (tag === 'a') {
      const hrefAttr = attrOf(node, 'href');
      if (hrefAttr) {
        const resolved = resolveHref(baseUrl, hrefAttr);
        if (resolved !== null && !seenLinks.has(resolved) && links.length < MAX_LINKS) {
          seenLinks.add(resolved);
          const linkText = textOf(node).replace(/\s+/g, ' ').trim();
          links.push({ href: resolved, text: linkText === '' ? resolved : linkText.slice(0, 120) });
        }
      }
      for (const child of node.children) walk(child);
      return;
    }

    if (BLOCK_TAGS.has(tag) && blocks.length < MAX_BLOCKS) {
      let text = textOf(node).replace(/\s+/g, ' ').trim();
      if (text === '') {
        for (const child of node.children) walk(child);
        return;
      }
      if (text.length > MAX_BLOCK_CHARS) text = text.slice(0, MAX_BLOCK_CHARS) + '…';
      // computeStyles-lite via the engine cascade.
      const style = elementStyleLite(node);
      const headingSize = HEADING_SIZES[tag];
      blocks.push({
        text,
        fontSize: headingSize !== undefined
          ? headingSize
          : Math.max(10, Math.min(30, Math.round(style.fontSizePx))),
        bold: headingSize !== undefined || style.fontWeight >= 600,
        color: style.color,
      });
      return; // do not double-extract nested blocks
    }

    for (const child of node.children) walk(child);
  }

  walk(doc);

  if (title === '' && typeof htmlText === 'string') {
    const match = /<title[^>]*>([\s\S]{0,300}?)<\/title>/i.exec(htmlText);
    if (match) title = match[1].replace(/\s+/g, ' ').trim();
  }

  return {
    title,
    blocks,
    links,
    elementCount,
    parseErrors,
    authorSheets,
  };
}

/* ------------------------------------------------------------------ */
/* node helpers (BNode: kind 0=Document 1=Element 2=Text 3=Comment)   */
/* ------------------------------------------------------------------ */

function textOf(node: any): string {
  let out = '';
  const visit = (n: any): void => {
    if (n === null || n === undefined) return;
    if (n.kind === 2) {
      out += String(n.data ?? '');
      return;
    }
    if (n.kind === 1 && SKIP_TAGS.has(String(n.name || '').toLowerCase())) return;
    const children = n.children ?? [];
    for (const child of children) visit(child);
  };
  visit(node);
  return out;
}

function attrOf(node: any, name: string): string | null {
  const attrs = node.attrs ?? [];
  for (const attr of attrs) {
    if (attr && attr.local === name) return String(attr.value);
  }
  return null;
}

function collectStyleText(node: any, sink: string[]): void {
  if (node === null || node === undefined) return;
  if (node.kind === 1) {
    const tag = String(node.name || '').toLowerCase();
    if (tag === 'style') {
      sink.push(textOf(node));
      return;
    }
    if (SKIP_TAGS.has(tag) && tag !== 'style') return;
  }
  const children = node.children ?? [];
  for (const child of children) collectStyleText(child, sink);
}

/* ------------------------------------------------------------------ */
/* engine-backed helpers (kept tiny here; see engine-lite.ts)         */
/* ------------------------------------------------------------------ */

function resolveHref(baseUrl: string, href: string): string | null {
  const engine = (globalThis as any).BirrEngine;
  if (!engine) return href;
  try {
    const parsed = engine.parseUrl(href, baseUrl || undefined);
    if (parsed === null || parsed === undefined) return null;
    return engine.serializeUrl(parsed) as string;
  } catch (e) {
    return null;
  }
}

function parseCssSafe(cssText: string): any {
  const engine = (globalThis as any).BirrEngine;
  if (!engine) return null;
  try {
    return engine.parseCss(cssText);
  } catch (e) {
    return null;
  }
}
