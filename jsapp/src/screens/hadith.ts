/**
 * hadith.ts — Hadith screen (real bundled corpora: Sahih al-Bukhari, Sahih Muslim).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Search runs as a real substring match over the embedded corpus texts; no
 * mock data, no fabricated entries. Results are capped per search to keep the
 * patch payload sane, with an honest "showing N of M" note.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM, preview } from '../theme';
import { button, card, errorCard, headerBar, input, row, screenScaffold, txt } from '../ui';
import { BUKHARI, MUSLIM } from '../corpora.gen';

interface HadithRecord {
  hadithnumber: number;
  arabicnumber: number;
  text: string;
}

interface HadithCorpus {
  metadata: { name: string; sections: Record<string, string> };
  hadiths: HadithRecord[];
}

const MAX_RESULTS = 25;

interface CollectionInfo {
  key: 'bukhari' | 'muslim';
  label: string;
  corpus: HadithCorpus;
}

function collection(key: 'bukhari' | 'muslim'): CollectionInfo {
  return key === 'bukhari'
    ? { key, label: 'Sahih al-Bukhari', corpus: BUKHARI as unknown as HadithCorpus }
    : { key, label: 'Sahih Muslim', corpus: MUSLIM as unknown as HadithCorpus };
}

export function renderHadith(ctx: Ctx, params: { collection?: string; detail?: string; query?: string }): ViewNode {
  const key: 'bukhari' | 'muslim' = params?.collection === 'muslim' ? 'muslim' : 'bukhari';
  const info = collection(key);
  const storedQuery = ctx.host.storageGet('hadith:query') ?? '';

  // ---- single hadith detail ----
  if (params?.detail !== undefined) {
    const number = Number(params.detail);
    const record = info.corpus.hadiths.find((h) => Number(h.hadithnumber) === number);
    ctx.on('hadith:results', () => ctx.go('hadith', { collection: key, query: storedQuery }));
    const header = headerBar(`${info.label} — hadith ${number}`, ctx);
    return screenScaffold(header, [
      record
        ? card({}, [
            txt(`Hadith no. ${record.hadithnumber} (Arabic numbering: ${record.arabicnumber})`, {
              color: COLORS.inkSoft, fontSize: 12, width: 'match',
            }),
            txt(record.text, { color: COLORS.arabic, fontSize: 20, width: 'match' }),
          ])
        : errorCard(`Hadith ${number} not found in ${info.label}.`),
      button('← Back to results', 'hadith:results', {
        background: COLORS.green, color: COLORS.parchment, width: 'match',
      }),
    ]);
  }

  // ---- collection tabs / search ----
  ctx.on('hadith:collection:bukhari', () => ctx.go('hadith', { collection: 'bukhari' }));
  ctx.on('hadith:collection:muslim', () => ctx.go('hadith', { collection: 'muslim' }));
  ctx.on('hadith:clear', () => {
    ctx.host.storageSet('hadith:query', '');
    ctx.go('hadith', { collection: key });
  });
  ctx.on('hadith:search', (value, type) => {
    if (type === 'change' && typeof value === 'string') {
      ctx.host.storageSet('hadith:query', value);
    } else if (type === 'press' || type === 'submit') {
      const effective = type === 'submit' && typeof value === 'string' ? value : storedQuery;
      ctx.go('hadith', { collection: key, query: effective });
    }
  });

  const query = (params?.query ?? '').trim();
  const header = headerBar('Hadith', ctx, info.label);

  const tabs = row({ gap: DIM.padSmall, width: 'match' }, [
    button('Bukhari', 'hadith:collection:bukhari', tabProps(key === 'bukhari')),
    button('Muslim', 'hadith:collection:muslim', tabProps(key === 'muslim')),
  ]);

  const searchRow = row({ gap: DIM.padSmall, width: 'match' }, [
    input('hadith:search', {
      width: 0,
      weight: 1,
      placeholder: 'Search text (Arabic or Latin)',
      singleLine: true,
      ...(query !== '' ? { text: query } : {}),
    }),
    button('Search', 'hadith:search', { background: COLORS.green, color: COLORS.parchment }),
  ]);

  let results: ViewNode[];
  if (query === '') {
    results = [
      card({}, [
        txt('Search the full corpus by text substring.', { color: COLORS.ink, fontSize: 13, width: 'match' }),
        txt(
          `Corpus: ${info.corpus.hadiths.length.toLocaleString()} hadiths. Sections: ${Object.keys(info.corpus.metadata.sections ?? {}).length}.`,
          { color: COLORS.inkSoft, fontSize: 12, width: 'match' },
        ),
      ]),
      ...hadithCards(ctx, info, info.corpus.hadiths.slice(0, 8), key),
    ];
  } else {
    const needle = normalize(query);
    const matched = info.corpus.hadiths.filter((h) => normalize(h.text).includes(needle));
    results = [
      txt(
        matched.length === 0
          ? `No matches for “${query}” in ${info.label}.`
          : `Showing ${Math.min(matched.length, MAX_RESULTS)} of ${matched.length} matches for “${query}”.`,
        { color: COLORS.inkSoft, fontSize: 13, width: 'match' },
      ),
      ...hadithCards(ctx, info, matched.slice(0, MAX_RESULTS), key),
    ];
  }

  return screenScaffold(header, [
    tabs,
    searchRow,
    button('Clear', 'hadith:clear', { background: COLORS.sand, color: COLORS.ink, width: 'match' }),
    ...results,
  ]);
}

function hadithCards(
  ctx: Ctx,
  info: CollectionInfo,
  records: HadithRecord[],
  key: 'bukhari' | 'muslim',
): ViewNode[] {
  const nodes: ViewNode[] = [];
  for (const h of records) {
    const target = `hadith:open:${h.hadithnumber}`;
    ctx.on(target, () => ctx.go('hadith', { collection: key, detail: String(h.hadithnumber) }));
    nodes.push(
      card({}, [
        txt(`${info.label} ${h.hadithnumber}`, { color: COLORS.green, fontSize: 12, fontWeight: 'bold', width: 'match' }),
        txt(preview(h.text), { color: COLORS.ink, fontSize: 14, width: 'match', testID: target }),
      ]),
    );
  }
  return nodes;
}

function normalize(text: string): string {
  // Lowercase + strip common Arabic diacritics so Latin queries match
  // reasonably; Arabic text is matched verbatim (no transliteration claims).
  return text.toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '');
}

function tabProps(active: boolean): Record<string, unknown> {
  return {
    width: 'match',
    background: active ? COLORS.deepGreen : COLORS.greenSoft,
    color: COLORS.parchment,
    fontWeight: 'bold',
    cornerRadius: 8,
  };
}
