/**
 * adhkar.ts — Adhkar screen (real sourced collections).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Texts come from corpora/adhkar/morning.json + evening.json (restored into
 * this repo; per-item source citations — Qur'an verses, Hisn al-Muslim,
 * Sahih collections). A per-item "recited" counter persists in altHost
 * storage (SQLite), updated with an incremental setProps patch (no full
 * re-render), which also exercises the protocol beyond setRoot.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, row, screenScaffold, setProps, txt } from '../ui';
import { ADHKAR_MORNING, ADHKAR_EVENING } from '../corpora.gen';

interface AdhkarItem {
  id: string;
  text?: string;
  transliteration?: string;
  translation?: string;
  source: string;
  count?: number;
}

interface AdhkarSet {
  set: string;
  title: string;
  titleAr: string;
  sourceNote: string;
  items: AdhkarItem[];
}

function setFor(key: 'morning' | 'evening'): AdhkarSet {
  return (key === 'morning' ? ADHKAR_MORNING : ADHKAR_EVENING) as unknown as AdhkarSet;
}

const countTargets: Array<{ path: number[] }> = [];

export function renderAdhkar(ctx: Ctx, params: { set?: string }): ViewNode {
  countTargets.length = 0;
  const key: 'morning' | 'evening' = params?.set === 'evening' ? 'evening' : 'morning';
  const adhkarSet = setFor(key);

  ctx.on('adhkar:set:morning', () => ctx.go('adhkar', { set: 'morning' }));
  ctx.on('adhkar:set:evening', () => ctx.go('adhkar', { set: 'evening' }));
  ctx.on('adhkar:reset', () => {
    for (const item of adhkarSet.items) {
      ctx.host.storageSet(`adhkar:count:${adhkarSet.set}:${item.id}`, '0');
    }
    ctx.go('adhkar', { set: key });
  });

  const header = headerBar('Adhkar', ctx, `${adhkarSet.title} (${adhkarSet.items.length} items, sourced)`);
  const body: ViewNode[] = [
    row({ gap: DIM.padSmall, width: 'match' }, [
      button('Morning', 'adhkar:set:morning', tabProps(key === 'morning')),
      button('Evening', 'adhkar:set:evening', tabProps(key === 'evening')),
    ]),
    txt(adhkarSet.sourceNote, { color: COLORS.inkSoft, fontSize: 12, width: 'match' }),
    button('Reset all counters', 'adhkar:reset', { background: COLORS.sand, color: COLORS.ink, width: 'match' }),
  ];

  adhkarSet.items.forEach((item, index) => {
    const pressTarget = `adhkar:recite:${item.id}`;
    const storageKey = `adhkar:count:${adhkarSet.set}:${item.id}`;
    const current = Number(ctx.host.storageGet(storageKey) ?? '0') || 0;
    const slot = { path: [] as number[] };
    countTargets.push(slot);

    ctx.on(pressTarget, () => {
      const next = (Number(ctx.host.storageGet(storageKey) ?? '0') || 0) + 1;
      ctx.host.storageSet(storageKey, String(next));
      // Incremental patch: update the counter text in place (setProps op).
      if (slot.path.length > 0) {
        setProps(slot.path, { text: `Recited ${next}×` });
      }
    });

    const cardChildren: ViewNode[] = [];
    if (item.text) cardChildren.push(txt(item.text, { color: COLORS.arabic, fontSize: 20, width: 'match' }));
    if (item.transliteration) cardChildren.push(txt(item.transliteration, { color: COLORS.inkSoft, fontSize: 12, width: 'match' }));
    if (item.translation) cardChildren.push(txt(item.translation, { color: COLORS.ink, fontSize: 14, width: 'match' }));
    cardChildren.push(txt(item.source, { color: COLORS.gold, fontSize: 11, width: 'match' }));
    cardChildren.push(button(`Recited ${current}×`, pressTarget, {
      background: COLORS.green,
      color: COLORS.parchment,
      width: 'match',
    }));
    // The counter button is the LAST child of this card; the card is body
    // child (3 + index) inside scroll>view under the scaffold root.
    slot.path = [1, 0, 3 + index, cardChildren.length - 1];

    body.push(card({}, cardChildren));
  });

  return screenScaffold(header, body);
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
