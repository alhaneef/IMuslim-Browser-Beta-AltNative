/**
 * todo.ts — Todo app (altHost storage → SQLite, real persistence).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 */

import type { Ctx } from '../ctx';
import type { ViewNode } from '../types';
import { COLORS, DIM } from '../theme';
import { button, card, headerBar, input, row, screenScaffold, setProps, txt } from '../ui';

interface TodoRecord {
  id: string;
  text: string;
  done: boolean;
  created: number;
}

function loadTodos(ctx: Ctx): TodoRecord[] {
  return ctx.store.keys('todo:item:')
    .map((key) => ctx.store.getJson<TodoRecord>(key))
    .filter((t): t is TodoRecord => t !== null)
    .sort((a, b) => a.created - b.created);
}

export function renderTodo(ctx: Ctx): ViewNode {
  ctx.on('todo:add', (value, type) => {
    if (type === 'press' || type === 'submit') {
      const text = (typeof value === 'string' && value !== '' ? value : ctx.host.storageGet('todo:draft') ?? '').trim();
      if (text === '') return;
      const record: TodoRecord = {
        id: `t${ctx.host.now().toFixed(0)}-${Math.floor(Math.random() * 1e6)}`,
        text,
        done: false,
        created: ctx.host.now(),
      };
      ctx.store.setJson(`todo:item:${record.id}`, record);
      ctx.host.storageSet('todo:draft', '');
      ctx.go('todo');
    }
  });
  ctx.on('todo:input', (value, type) => {
    if (type === 'change' && typeof value === 'string') ctx.host.storageSet('todo:draft', value);
  });
  ctx.on('todo:clearDone', () => {
    for (const todo of loadTodos(ctx)) {
      if (todo.done) ctx.store.del(`todo:item:${todo.id}`);
    }
    ctx.go('todo');
  });

  const todos = loadTodos(ctx);
  // Toggle handlers use an incremental "replace" patch on the state text so a
  // tap updates one row without rebuilding the screen.
  const toggleSlots: Array<{ path: number[]; todo: TodoRecord }> = [];

  const rows: ViewNode[] = todos.map((todo, index) => {
    const toggleTarget = `todo:toggle:${todo.id}`;
    const deleteTarget = `todo:delete:${todo.id}`;
    const slot: { path: number[]; todo: TodoRecord } = { path: [], todo };
    toggleSlots.push(slot);

    ctx.on(toggleTarget, () => {
      todo.done = !todo.done;
      ctx.store.setJson(`todo:item:${todo.id}`, todo);
      if (slot.path.length > 0) {
        setProps(slot.path, { text: todo.done ? '✓ done' : 'open' });
      }
    });
    ctx.on(deleteTarget, () => {
      ctx.store.del(`todo:item:${todo.id}`);
      ctx.go('todo');
    });

    const children: ViewNode[] = [
      txt(todo.text, {
        color: todo.done ? COLORS.inkSoft : COLORS.ink,
        fontSize: 15,
        width: 'match',
      }),
    ];
    const stateTextIndex = children.length;
    children.push(txt(todo.done ? '✓ done' : 'open', {
      color: todo.done ? COLORS.green : COLORS.gold,
      fontSize: 12,
      testID: toggleTarget,
    }));
    children.push(button('✕', deleteTarget, {
      background: COLORS.danger, color: COLORS.white, padding: 4, cornerRadius: 6,
    }));
    // Row path: scaffold root[1]=scroll → [0]=body view → card at 2+index.
    slot.path = [1, 0, 2 + index, stateTextIndex];

    return row(
      {
        width: 'match',
        gap: DIM.padSmall,
        padding: DIM.padSmall + 2,
        background: COLORS.card,
        cornerRadius: 8,
        testID: toggleTarget,
      },
      children,
    );
  });

  const header = headerBar('Todo', ctx, `${todos.filter((t) => !t.done).length} open / ${todos.length} total`);
  const draft = ctx.host.storageGet('todo:draft') ?? '';

  return screenScaffold(header, [
    row({ gap: DIM.padSmall, width: 'match' }, [
      input('todo:input', {
        width: 0,
        weight: 1,
        placeholder: 'Add a task…',
        singleLine: true,
        ...(draft !== '' ? { text: draft } : {}),
      }),
      button('Add', 'todo:add', { background: COLORS.green, color: COLORS.parchment }),
    ]),
    ...(todos.length === 0
      ? [txt('No tasks. Tap a task to toggle it done (incremental patch), ✕ to delete.', {
          color: COLORS.inkSoft, fontSize: 13, width: 'match',
        })]
      : rows),
    button('Clear completed', 'todo:clearDone', { background: COLORS.sand, color: COLORS.ink, width: 'match' }),
  ]);
}
