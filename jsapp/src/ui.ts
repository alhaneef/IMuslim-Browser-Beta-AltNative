/**
 * ui.ts — ViewNode builders + patch emission + the event registry.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * The app never touches Android views; it emits the JSON NativeDOM patch
 * protocol over altHost.patch and the Kotlin applier (AltViewRuntime)
 * materializes real native views. Patches are emitted as arrays; paths address
 * children exactly as documented in AltViewRuntime.kt.
 */

import type { AltEvent, ViewNode } from './types';

export type Props = Record<string, unknown>;

/** Event handler registry — rebuilt on every screen render. */
const registry = new Map<string, (ev: AltEvent) => void>();

export function register(target: string, handler: (ev: AltEvent) => void): void {
  registry.set(target, handler);
}

export function clearRegistry(): void {
  registry.clear();
}

export function dispatchEvent(json: string): void {
  let event: AltEvent;
  try {
    event = JSON.parse(json);
  } catch (e) {
    hostLog('onEvent: invalid JSON payload dropped');
    return;
  }
  const handler = registry.get(event.target);
  if (handler) handler(event);
}

/** Emit a patch array (one altHost.patch call per array). */
export function patch(...ops: Record<string, unknown>[]): void {
  hostPatch(JSON.stringify(ops));
}

export function setRoot(node: ViewNode): void {
  patch({ op: 'setRoot', node });
}

export function setProps(path: number[], props: Props): void {
  patch({ op: 'setProps', path, props });
}

export function replaceAt(path: number[], node: ViewNode): void {
  patch({ op: 'replace', path, node });
}

export function insertAt(path: number[], node: ViewNode): void {
  patch({ op: 'insert', path, node });
}

export function removeAt(path: number[]): void {
  patch({ op: 'remove', path });
}

export function moveAt(path: number[], from: number, to: number): void {
  patch({ op: 'move', path, from, to });
}

/* ---------------------------------------------------------------- */
/* ViewNode builders                                                */
/* ---------------------------------------------------------------- */

export function view(props: Props = {}, children: ViewNode[] = []): ViewNode {
  return { type: 'view', props, children };
}

export function row(props: Props = {}, children: ViewNode[] = []): ViewNode {
  return { type: 'view', props: { ...props, direction: 'row' }, children };
}

export function scroll(props: Props = {}, child: ViewNode): ViewNode {
  // The applier enforces exactly one child on "scroll" (honest protocol).
  return { type: 'scroll', props, children: [child] };
}

export function txt(
  text: string,
  props: Props = {},
  target?: string,
): ViewNode {
  const nodeProps: Props = { ...props, text };
  if (target !== undefined) nodeProps.testID = target;
  return { type: 'text', props: nodeProps };
}

export function button(
  label: string,
  target: string,
  props: Props = {},
): ViewNode {
  return { type: 'button', props: { ...props, text: label, testID: target } };
}

export function input(target: string, props: Props = {}): ViewNode {
  return { type: 'input', props: { ...props, testID: target } };
}

export function card(props: Props = {}, children: ViewNode[] = []): ViewNode {
  return {
    type: 'view',
    props: {
      background: COLORS.card,
      cornerRadius: DIM.corner,
      padding: DIM.pad,
      elevation: 1,
      ...props,
    },
    children,
  };
}

/* ---------------------------------------------------------------- */
/* Host plumbing (late-bound to avoid an import cycle with main.ts) */
/* ---------------------------------------------------------------- */

let hostRef: {
  patch: (json: string) => void;
  log: (message: string) => void;
} | null = null;

export function bindHost(host: { patch: (json: string) => void; log: (message: string) => void }): void {
  hostRef = host;
}

function hostPatch(json: string): void {
  if (hostRef === null) throw new Error('ui: host not mounted — cannot emit patches');
  hostRef.patch(json);
}

function hostLog(message: string): void {
  if (hostRef !== null) hostRef.log(message);
}

/* ---------------------------------------------------------------- */
/* Shared screen scaffolding                                        */
/* ---------------------------------------------------------------- */

import { COLORS, DIM } from './theme';
import type { Ctx } from './ctx';

export function headerBar(
  title: string,
  ctx: Ctx,
  subtitle?: string,
  trailing?: ViewNode,
): ViewNode {
  ctx.on('header:back', () => ctx.go('home'));
  const children: ViewNode[] = [
    button('←', 'header:back', {
      background: COLORS.green,
      color: COLORS.parchment,
      fontSize: 16,
      cornerRadius: 8,
      padding: DIM.padSmall,
    }),
    view({ direction: 'column', width: 0, weight: 1 }, [
      txt(title, {
        color: COLORS.parchment,
        fontSize: 18,
        fontWeight: 'bold',
        width: 'match',
      }),
      ...(subtitle ? [txt(subtitle, { color: COLORS.sand, fontSize: 12, width: 'match' })] : []),
    ]),
  ];
  if (trailing) children.push(trailing);
  return row({
    background: COLORS.deepGreen,
    padding: DIM.padSmall,
    gap: DIM.padSmall,
    width: 'match',
    height: DIM.headerHeight,
    gravity: 'centerVertical',
    testID: 'header',
  }, children);
}

/** Full-screen scaffold: fixed header + scrolling body (LinearLayout weight). */
export function screenScaffold(
  header: ViewNode,
  bodyChildren: ViewNode[],
  bodyProps: Props = {},
): ViewNode {
  return view({ width: 'match', height: 'match' }, [
    header,
    scroll(
      { width: 'match', height: 'match', weight: 1 },
      view({ padding: DIM.pad, gap: DIM.pad, width: 'match', ...bodyProps }, bodyChildren),
    ),
  ]);
}

export function errorCard(message: string): ViewNode {
  return card(
    { background: '#F7E8E4' },
    [txt(message, { color: COLORS.danger, fontSize: 14, width: 'match' })],
  );
}
