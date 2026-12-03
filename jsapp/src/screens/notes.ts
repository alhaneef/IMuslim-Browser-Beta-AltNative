/**
 * notes.ts — Notes app (altHost storage → SQLite, real persistence).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, input, row, screenScaffold, txt } from '../ui';

interface NoteRecord {
  id: string;
  text: string;
  created: number;
}

function loadNotes(ctx: Ctx): NoteRecord[] {
  return ctx.store.keys('notes:item:')
    .map((key) => ctx.store.getJson<NoteRecord>(key))
    .filter((n): n is NoteRecord => n !== null)
    .sort((a, b) => b.created - a.created);
}

export function renderNotes(ctx: Ctx): ViewNode {
  ctx.on('notes:save', (value, type) => {
    if (type === 'press' || type === 'submit') {
      const text = (typeof value === 'string' && value !== '' ? value : ctx.host.storageGet('notes:draft') ?? '').trim();
      if (text === '') return;
      const record: NoteRecord = { id: `n${ctx.host.now().toFixed(0)}-${Math.floor(Math.random() * 1e6)}`, text, created: ctx.host.now() };
      ctx.store.setJson(`notes:item:${record.id}`, record);
      ctx.host.storageSet('notes:draft', '');
      ctx.go('notes');
    }
  });
  ctx.on('notes:input', (value, type) => {
    if (type === 'change' && typeof value === 'string') ctx.host.storageSet('notes:draft', value);
  });

  const notes = loadNotes(ctx);
  for (const note of notes) {
    ctx.on(`notes:delete:${note.id}`, () => {
      ctx.store.del(`notes:item:${note.id}`);
      ctx.go('notes');
    });
  }

  const header = headerBar('Notes', ctx, `${notes.length} note(s) stored in SQLite via altHost`);
  const draft = ctx.host.storageGet('notes:draft') ?? '';

  return screenScaffold(header, [
    card({}, [
      txt('New note', { color: COLORS.ink, fontSize: 14, fontWeight: 'bold', width: 'match' }),
      input('notes:input', {
        width: 'match',
        multiline: true,
        placeholder: 'Write a note…',
        ...(draft !== '' ? { text: draft } : {}),
      }),
      button('Save note', 'notes:save', { background: COLORS.green, color: COLORS.parchment, width: 'match' }),
    ]),
    ...(notes.length === 0
      ? [txt('No notes yet. Everything you save goes into alt_host_storage.db through altHost.storageSet.', {
          color: COLORS.inkSoft, fontSize: 13, width: 'match',
        })]
      : notes.map((note) =>
          card({}, [
            txt(note.text, { color: COLORS.ink, fontSize: 15, width: 'match' }),
            row({ gap: DIM.padSmall, width: 'match' }, [
              txt(new Date(note.created).toLocaleString(), { color: COLORS.inkSoft, fontSize: 11 }),
              button('Delete', `notes:delete:${note.id}`, {
                background: COLORS.danger, color: COLORS.white, padding: 4, cornerRadius: 6,
              }),
            ]),
          ]),
        )),
  ]);
}
