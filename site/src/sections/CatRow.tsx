import { useEffect, useRef, useState, type MouseEvent, type PointerEvent } from "react";
import { Cat, type CatHandle } from "../cat/Cat";
import type { CatState } from "../cat/engine";
import { useText } from "../i18n/Provider";
import type { Accent } from "../ui/Icon";

/** Every cat does something of its own. The first picture of each scene is the one from the mockup. */
const row: [color: Accent | "ink", scene: CatState, delay: number][] = [
  ["red", "refuse", 0.5], ["orange", "curious", 1.4], ["yellow", "spin", 0.1], ["green", "doze", 0.9], ["teal", "think", 1.8],
  ["blue", "read", 0.3], ["purple", "purr", 1.1], ["pink", "hide", 0.7], ["ink", "wink", 1.6],
];
const colors = row.map(([color]) => color);
/** A finger that rests on a cat for so long, in ms, paints in any direction. A quick one sideways paints too, up and down it scrolls the page. */
const HOLD = 220;

interface Stroke { from: number; x: number; y: number; count: number; isHeld: boolean; timer: number }

/** The row of colors. A press gives a cat the next color, a stroke gives the color of the first cat to all the others. */
export function CatRow() {
  const { extra } = useText(), [chosen, choose] = useState(colors), now = useRef(chosen);
  const box = useRef<HTMLDivElement>(null), cats = useRef<(CatHandle | null)[]>([]), nodes = useRef<(HTMLButtonElement | null)[]>([]);
  const stroke = useRef<Stroke>(null), wasStroke = useRef(false), glass = useRef<Promise<typeof import("../cat/glass")>>(null);

  const paint = (i: number, color: (typeof colors)[number]) => {
    now.current = now.current.map((old, at) => (at === i ? color : old));
    choose(now.current);
    cats.current[i]?.play("petted");
  };
  const look = (i: number) => { for (const near of [i - 1, i + 1]) cats.current[near]?.glance(nodes.current[i]!); };

  /** Nine cats of one color: they wink to each other, and the page breaks. */
  const surprise = async (last: number) => {
    const color = now.current[last]!;
    if (now.current.some((other) => other !== color)) return;
    stroke.current = null;
    const { breakGlass, isBroken } = await (glass.current ??= import("../cat/glass"));
    if (isBroken()) return;
    const wink = (after: number) => row.forEach((_, i) => setTimeout(() => cats.current[i]?.play("signal"), after + (row.length - 1 - Math.abs(i - last)) * 45));
    wink(0);
    await breakGlass({ at: nodes.current[last]!, accent: color });
    row.forEach((_, i) => setTimeout(() => cats.current[i]?.play("petted"), Math.abs(i - last) * 45));
  };

  const press = (event: MouseEvent, i: number) => {
    // The end of a stroke is not a press. A key has no pointer, so its `detail` is 0.
    if (wasStroke.current && event.detail) return;
    paint(i, colors[(colors.indexOf(now.current[i]!) + 1) % colors.length]!);
    look(i); void surprise(i);
  };

  const down = (event: PointerEvent, from: number) => {
    if (event.button) return;
    glass.current ??= import("../cat/glass");
    wasStroke.current = false;
    const self: Stroke = { from, x: event.clientX, y: event.clientY, count: 0, isHeld: false, timer: window.setTimeout(() => { self.isHeld = true; look(from); }, HOLD) };
    stroke.current = self;
  };

  useEffect(() => {
    const end = () => { clearTimeout(stroke.current?.timer); stroke.current = null; };
    const move = (event: globalThis.PointerEvent) => {
      const self = stroke.current;
      if (!self) return;
      const dx = event.clientX - self.x, dy = event.clientY - self.y, long = dx * dx + dy * dy, color = now.current[self.from]!;
      // A fast stroke jumps over cats between two events, so the whole way is looked at.
      const met = nodes.current.flatMap((node, i) => {
        const r = node!.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2, t = long ? Math.min(1, Math.max(0, ((cx - self.x) * dx + (cy - self.y) * dy) / long)) : 1;
        return i !== self.from && Math.hypot(self.x + dx * t - cx, self.y + dy * t - cy) < r.width / 2 ? [{ i, t }] : [];
      }).sort((a, b) => a.t - b.t);
      self.x = event.clientX; self.y = event.clientY;
      for (const { i } of met) {
        wasStroke.current = true;
        const isNew = now.current[i] !== color;
        if (isNew) { paint(i, color); look(i); }
        // A row that is already of one color answers to a stroke again.
        if (isNew || !self.count) { self.count++; void surprise(i); }
        if (!stroke.current) return;
      }
    };
    /** While the finger paints, the page stays. */
    const hold = (event: TouchEvent) => { if (event.cancelable && (stroke.current?.isHeld || wasStroke.current)) event.preventDefault(); };
    const node = box.current!;
    addEventListener("pointermove", move); addEventListener("pointerup", end); addEventListener("pointercancel", end);
    node.addEventListener("touchmove", hold, { passive: false });
    return () => { end(); removeEventListener("pointermove", move); removeEventListener("pointerup", end); removeEventListener("pointercancel", end); node.removeEventListener("touchmove", hold); };
  }, []);

  return (
    <div className="cats" ref={box} onContextMenu={(event) => { if (stroke.current?.isHeld) event.preventDefault(); }}>
      {row.map(([color, scene, delay], i) => (
        <button type="button" key={color} ref={(node) => { nodes.current[i] = node; }} className="cat-button" data-accent={chosen[i]} aria-label={extra.recolor} onPointerDown={(event) => down(event, i)} onClick={(event) => press(event, i)}>
          <Cat ref={(cat) => { cats.current[i] = cat; }} state={scene} delay={delay} follows={scene === "wink" ? "always" : "over"} />
        </button>
      ))}
    </div>
  );
}
