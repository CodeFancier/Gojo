import {
  useEffect,
  useLayoutEffect,
  useRef,
  type CSSProperties,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from "react";

/* Bencho Card swap, copyright (c) 2026 Lorenzo Cabra. See public/licences/bencho.txt.
   ══ Card swap ════════════════════════════════════════════
   A stack of cards in depth, each a step further back and up
   to the right, slanted. Press the front card, or drag and fling it,
   and it goes straight to the back while the rest step forward.
   With Auto on it also does that by itself every few seconds,
   pausing while a pointer is on the stack.

   ── A CARD IS ITS SLOT ──────────────────────────────────
   The order is the only state: which card is in front, which is
   behind it. A slot is a fixed transform, so moving a card is
   changing its slot and letting the transition carry it — the card
   sent back takes the back slot's paint order AT ONCE and travels
   there behind the others. That needs the paint order to be the
   z-index and not the depth, so the stage is flat (no preserve-3d)
   and the perspective sits on the stage itself, aimed at the
   block's middle as it was when it sat on .csw. */

const STEP_X = 34;
const STEP_Y = 26;
const STEP_Z = 70;
const LAST_VISIBLE_SLOT = 3;
const slot = (k: number) =>
  `translate3d(${k * STEP_X}px, ${-k * STEP_Y}px, ${-k * STEP_Z}px) skewY(6deg)`;

interface CardSwapProps {
  ids: string[];
  current: number;
  onNext: () => void;
  renderCard: (id: string, front: boolean) => ReactNode;
  auto?: boolean;
  every?: number;
}

export function CardSwap({
  ids,
  current,
  onNext,
  renderCard,
  /* off by default: a stack that reshuffles itself on a timer is a
     thing that keeps moving while you are reading the page */
  auto = false,
  /* seconds between swaps, when it is on */
  every = 4,
}: CardSwapProps) {
  const root = useRef<HTMLDivElement>(null);
  const hover = useRef(false);
  const drag = useRef<{ real: boolean; cancel: () => void } | null>(null);

  /* send the front card to the back: it takes the back slot now, from
     wherever it is — the front slot, or where a drag left it */
  /* every card goes back to its slot: no drag survives a swap, so a
     card can never be left holding where a hand once put it */
  useLayoutEffect(() => () => drag.current?.cancel(), [current]);

  /* ── the drag ────────────────────────────────────────────
     Only the card that was grabbed moves, and the window hears the
     gesture, so it cannot be lost off the edge of the block or picked
     up by a card the pointer passes over. A real press takes over from
     a scripted one. Past a little way the card is on a rubber band, so
     a long drag cannot carry it out of the block. */
  function grab(e: ReactPointerEvent<HTMLDivElement>) {
    if (
      e.button !== 0 ||
      ids.length < 2 ||
      (e.target as Element).closest("button")
    )
      return;
    const real = e.nativeEvent.isTrusted;
    if (drag.current && real && !drag.current.real) drag.current.cancel();
    if (drag.current) return;
    const el = e.currentTarget;
    const { clientX, clientY, pointerId } = e;
    const started = performance.now();
    const mine = (ev: PointerEvent) =>
      ev.pointerId === pointerId && ev.isTrusted === real;
    const rub = (d: number) => 160 * Math.tanh(d / 160);
    el.style.transition = "none";
    function move(ev: PointerEvent) {
      if (!mine(ev)) return;
      const x = rub(ev.clientX - clientX);
      const y = rub(ev.clientY - clientY);
      el.style.transform = `${slot(0)} translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) rotate(${(x * 0.05).toFixed(2)}deg)`;
    }
    function release(ev: PointerEvent) {
      if (!mine(ev)) return;
      const far = Math.hypot(ev.clientX - clientX, ev.clientY - clientY);
      const quick = far / Math.max(1, performance.now() - started) > 0.6;
      cancel();
      /* a press, or a drag far or quick enough: to the back */
      if (
        ev.type !== "pointercancel" &&
        (far < 6 || far > 70 || (quick && far > 24))
      )
        onNext();
      /* not far enough: it springs back into the front slot */
    }
    function cancel() {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", release);
      window.removeEventListener("pointercancel", release);
      window.removeEventListener("blur", cancel);
      el.style.transition = "";
      el.style.transform = "";
      drag.current = null;
    }
    drag.current = { real, cancel };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", release);
    window.addEventListener("pointercancel", release);
    window.addEventListener("blur", cancel);
  }

  /* the timer: one swap every few seconds, unless a hand is on it */
  useEffect(() => {
    if (
      !auto ||
      ids.length < 2 ||
      matchMedia("(prefers-reduced-motion: reduce)").matches
    )
      return;
    const timer = window.setInterval(
      () => {
        if (
          !hover.current &&
          !drag.current &&
          !document.hidden &&
          !root.current?.contains(document.activeElement)
        )
          onNext();
      },
      Math.max(1.5, every) * 1000,
    );
    return () => window.clearInterval(timer);
  }, [auto, every, current, onNext, ids.length]);

  return (
    <div
      className="csw"
      data-tauri-drag-region
      ref={root}
      style={
        {
          "--layers": Math.min(ids.length - 1, LAST_VISIBLE_SLOT),
        } as CSSProperties
      }
      onPointerEnter={() => {
        hover.current = true;
      }}
      onPointerLeave={() => {
        hover.current = false;
      }}
    >
      <div className="csw-stage">
        {ids.map((id, i) => {
          const k = (i - current + ids.length) % ids.length;
          const front = k === 0;
          return (
            <div
              key={id}
              className="csw-card"
              data-front={front || undefined}
              data-hidden={k > LAST_VISIBLE_SLOT || undefined}
              inert={!front}
              aria-hidden={!front}
              /* the slot is a variable the stylesheet turns into the
                 transform; the drag writes the transform itself, which
                 wins until it is cleared */
              style={
                {
                  zIndex: ids.length - k,
                  "--t": slot(Math.min(k, LAST_VISIBLE_SLOT)),
                } as CSSProperties
              }
              onPointerDown={front ? grab : undefined}
            >
              {renderCard(id, front)}
            </div>
          );
        })}
      </div>
    </div>
  );
}
