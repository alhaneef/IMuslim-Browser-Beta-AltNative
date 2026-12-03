/**
 * quran.ts — Qur'an screen (real bundled Uthmani corpus).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Surah index from corpora/quran/chapters.json; ayat from
 * corpora/quran/uthmani.json (6236 ayat, Uthmani script — each record carries
 * { chapter, verse, text }), embedded in the bundle by
 * scripts/gen-corpora-module.py. Reader shows the Arabic text with ayah
 * markers plus previous/next surah navigation.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, row, screenScaffold, txt } from '../ui';
import { QURAN_CHAPTERS, QURAN_UTHMANI } from '../corpora.gen';

interface Chapter {
  id: number;
  name: string;
  transliteration: string;
  translation: string;
  type: string;
  total_verses: number;
}

interface Ayah {
  chapter: number;
  verse: number;
  text: string;
}

function chapters(): Chapter[] {
  return (QURAN_CHAPTERS as { chapters: Chapter[] }).chapters;
}

function surahBook(): Record<string, Ayah[]> {
  return QURAN_UTHMANI as unknown as Record<string, Ayah[]>;
}

function surahAyat(surah: number): Ayah[] {
  const list = surahBook()[String(surah)];
  return Array.isArray(list) ? list : [];
}

export function renderQuran(ctx: Ctx, params: { surah?: number } = {}): ViewNode {
  const selected: number | null = typeof params?.surah === 'number' ? params.surah : null;

  if (selected === null) {
    for (const chapter of chapters()) {
      ctx.on(`quran:surah:${chapter.id}`, () => ctx.go('quran', { surah: chapter.id }));
    }
    const header = headerBar("Qur'an — Uthmani", ctx, `${chapters().length} surahs, ${countAyat()} ayat (bundled corpus)`);
    const rows = chapters().map((chapter) =>
      card(
        { padding: DIM.padSmall + 4 },
        [
          txt(
            `${chapter.id}. ${chapter.transliteration} — ${chapter.translation}`,
            { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' },
            `quran:surah:${chapter.id}`,
          ),
          txt(
            `${chapter.name} · ${chapter.total_verses} ayat · ${chapter.type}`,
            { color: COLORS.inkSoft, fontSize: 12, width: 'match' },
          ),
        ],
      ),
    );
    return screenScaffold(header, rows);
  }

  // ---- single-surah reader ----
  const chapter = chapters()[selected - 1];
  const ayat = surahAyat(selected);
  ctx.on('quran:prev', () => {
    if (selected > 1) ctx.go('quran', { surah: selected - 1 });
  });
  ctx.on('quran:next', () => {
    if (selected < 114) ctx.go('quran', { surah: selected + 1 });
  });
  ctx.on('quran:index', () => ctx.go('quran'));

  const header = headerBar(
    chapter ? `Surah ${selected}: ${chapter.transliteration}` : `Surah ${selected}`,
    ctx,
    chapter ? `${chapter.name} — ${chapter.translation} (${chapter.total_verses} ayat)` : undefined,
  );

  const ayatNodes = ayat.map((ayah, index) =>
    card({}, [
      txt(`${ayah.text} ﴿${ayah.verse ?? index + 1}﴾`, {
        color: COLORS.arabic,
        fontSize: 21,
        width: 'match',
        textAlign: 'start',
      }),
    ]),
  );

  return screenScaffold(header, [
    row({ gap: DIM.padSmall, width: 'match' }, [
      button('← Prev', 'quran:prev', navButtonProps(selected <= 1)),
      button('Index', 'quran:index', { background: COLORS.gold, color: COLORS.white, width: 'match' }),
      button('Next →', 'quran:next', navButtonProps(selected >= 114)),
    ]),
    ...(ayat.length === 0
      ? [card({ background: '#F7E8E4' }, [txt('No ayat found for this surah in the corpus.', { color: COLORS.danger, width: 'match' })])]
      : ayatNodes),
  ]);
}

function navButtonProps(disabled: boolean): Record<string, unknown> {
  return {
    background: disabled ? COLORS.inkSoft : COLORS.green,
    color: COLORS.parchment,
    width: 'match',
    cornerRadius: 8,
  };
}

function countAyat(): number {
  const book = surahBook();
  let total = 0;
  for (const key of Object.keys(book)) {
    if (Array.isArray(book[key])) total += book[key].length;
  }
  return total;
}
