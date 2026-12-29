import { useEffect, useImperativeHandle, useRef, type Ref } from "react";
import { isCalm, onFrame, onScreen } from "../lib/ticker";
import { pointer } from "../lib/pointer";
import { CatEngine, FRAME, type CatState } from "./engine";

/**
 * The cat on the page. Only this file and engine.ts know what it looks like:
 * everything else asks for a state and a size.
 */
export interface CatHandle {
  play(state: CatState, after?: CatState): void;
  /** Looks at an element for a while, then goes on with its own life. */
  glance(target: Element, seconds?: number): void;
}
interface Props {
  state?: CatState;
  /** `always`: looks at the pointer while it moves. `over`: only when it is on the cat itself. */
  follows?: "always" | "over";
  /** Seconds before the first move, so cats in a row do not move together. */
  delay?: number;
  className?: string;
  ref?: Ref<CatHandle>;
}

const { box: BOX, r: R, x: CX, y: CY } = FRAME;

const still = new Map<CatState, ReturnType<CatEngine["draw"]>>();
/** What the server draws and what stays for people who asked for less motion. */
function firstPicture(state: CatState) {
  if (!still.has(state)) { const engine = new CatEngine(); engine.pose(state); still.set(state, engine.draw(CX, CY, R)); }
  return still.get(state)!;
}

export function Cat({ state = "idle", follows, delay = 0, className, ref }: Props) {
  const svg = useRef<SVGSVGElement>(null), body = useRef<SVGPathElement>(null), eyes = useRef<SVGPathElement>(null);
  const engine = useRef<CatEngine>(null), target = useRef<{ node: Element; until: number }>(null);
  const first = useRef(firstPicture(state)).current;

  useImperativeHandle(ref, () => ({
    play(name, after = state) { target.current = null; engine.current?.play(name, after); },
    glance(node, seconds = 1.2) { target.current = { node, until: performance.now() + seconds * 1000 }; },
  }), [state]);

  useEffect(() => {
    CatEngine.calm = isCalm();
    const cat = (engine.current = new CatEngine()), node = svg.current!;
    cat.pose(state);
    let stop = () => {}, wait = delay;
    const paint = () => { const d = cat.draw(CX, CY, R); body.current!.setAttribute("d", d.body); eyes.current!.setAttribute("d", d.eyes); };
    const frame = (dt: number, now: number) => {
      if (target.current && now > target.current.until) target.current = null;
      const isMoving = Boolean(follows) && now - pointer.at < 3000;
      if (!CatEngine.calm && (target.current || isMoving) && cat.name !== "petted") {
        const box = node.getBoundingClientRect(), ball = (box.width * R) / BOX, unit = Math.max(ball, 48);
        const spot = target.current?.node.getBoundingClientRect();
        const dx = (spot ? spot.left + spot.width / 2 : pointer.x) - box.left - (box.width * CX) / BOX, dy = (spot ? spot.top + spot.height / 2 : pointer.y) - box.top - (box.height * CY) / BOX;
        const isOver = !spot && Math.hypot(dx, dy) < ball * 1.2;
        if (spot || isOver || follows === "always") { cat.see(dx / unit, dy / unit, isOver); cat.play("follow"); wait = 0; } else if (cat.name === "follow") cat.play(state);
      } else if (cat.name === "follow") cat.play(state);
      if (wait > 0 && cat.name === state) { wait -= dt; return; }
      if (cat.step(dt)) paint();
    };
    const leave = onScreen(node, (isHere) => { stop(); stop = isHere ? onFrame(frame) : () => {}; }, "64px");
    return () => { leave(); stop(); };
  }, [state, follows, delay]);

  return (
    <svg ref={svg} viewBox={`0 0 ${BOX} ${BOX}`} className={className ? `cat ${className}` : "cat"} aria-hidden="true">
      <path ref={body} className="cat-body" d={first.body} suppressHydrationWarning />
      <path ref={eyes} className="cat-eyes" d={first.eyes} suppressHydrationWarning />
    </svg>
  );
}
