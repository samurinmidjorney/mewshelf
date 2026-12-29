/**
 * The surprise of the color row: the page is glass, and a big cat sits behind it.
 * The visible part of the page is copied into every shard and cut along the cracks. The shards are moved by the browser itself,
 * so nothing is loaded for this. The page under them never moves: when the shards are back, they are taken away.
 */
import { isCalm, onFrame } from "../lib/ticker";
import { pointer } from "../lib/pointer";
import { CatEngine, FRAME, clamp, type Point } from "./engine";

interface Box { left: number; top: number; right: number; bottom: number }
/** One node of the page as it stands now. `size` keeps its place when there is no need to copy what is inside. */
interface Shot { node: Node; box: Box; size?: [width: string, height: string]; kids: Shot[] }
interface Shard { points: Point[]; middle: Point; far: number }
interface Crack { points: Point[]; at: number }

export interface Scene {
  /** The cat that was painted last: the glass breaks there. */
  at: Element;
  /** Its color, a name for data-accent. */
  accent: string;
}

/** Seconds. The whole scene is about 7 s. */
const COLOR = 0.3, WAVE = 0.64, CRACK = 0.42, FALL = 1.35, SPREAD = 0.4, STARE = 0.95, SHOW = 2.35, BACK = 1.2;
/** Farther than the widest shadow of the page. */
const SHADOW = 96;

const between = (a: number, b: number) => a + Math.random() * (b - a);
const meets = (a: Box, b: Box) => a.left < b.right && a.right > b.left && a.top < b.bottom && a.bottom > b.top;
const grown = (r: Box, by: number): Box => ({ left: r.left - by, top: r.top - by, right: r.right + by, bottom: r.bottom + by });
const make = (name: string, parent: Element) => { const node = document.createElement("div"); node.className = name; parent.append(node); return node; };
const draw = <K extends keyof SVGElementTagNameMap>(name: K, values: Record<string, string>, parent?: Element) => {
  const node = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const key in values) node.setAttribute(key, values[key]!);
  parent?.append(node);
  return node;
};

let isRunning = false;
export const isBroken = () => isRunning;

export async function breakGlass(scene: Scene) {
  if (isRunning) return;
  isRunning = true;
  try { await (isCalm() ? appear(scene) : shatter(scene)); } finally { isRunning = false; }
}

/* The cat behind the page */

function bigCat(stage: Element, accent: string) {
  const room = make("glass-room", stage), svg = draw("svg", { viewBox: `0 0 ${FRAME.box} ${FRAME.box}`, class: "cat", "data-accent": accent });
  // The room is dark in both themes, so the cat has the colors of the dark one.
  room.dataset.theme = "dark";
  room.append(svg);
  const body = draw("path", { class: "cat-body" }, svg), eyes = draw("path", { class: "cat-eyes" }, svg), cat = new CatEngine();
  cat.turning = 3.6;
  const paint = () => { const d = cat.draw(FRAME.x, FRAME.y, FRAME.r); body.setAttribute("d", d.body); eyes.setAttribute("d", d.eyes); };
  /** Looks at a point of the screen. */
  const see = (x: number, y: number) => {
    const box = svg.getBoundingClientRect(), side = Math.min(box.width, box.height), unit = side / FRAME.box;
    cat.see((x - box.left - box.width / 2) / (unit * FRAME.r), (y - box.top - box.height / 2 - (FRAME.y - FRAME.box / 2) * unit) / (unit * FRAME.r));
  };
  return { room, cat, paint, see };
}

/** For people who asked for less motion: the cat is there for a moment, nothing flies. */
async function appear({ accent }: Scene) {
  const stage = make("glass", document.body), { room, cat, paint } = bigCat(stage, accent), skip = skipper();
  stage.setAttribute("aria-hidden", "true");
  CatEngine.calm = true;
  cat.play("show"); cat.step(0); paint();
  room.style.visibility = "visible";
  const fade = stage.animate({ opacity: [0, 1] }, { duration: 300, fill: "both" });
  await fade.finished;
  await skip.wait(1.8);
  fade.reverse();
  await fade.finished;
  skip.stop(); stage.remove();
}

/* The page as glass */

async function shatter({ at, accent }: Scene) {
  const stage = make("glass", document.body);
  stage.setAttribute("aria-hidden", "true");
  const skip = skipper(), big = bigCat(stage, accent), { width, height } = stage.getBoundingClientRect(), top = scrollY;
  const spot = at.getBoundingClientRect(), hit: Point = [clamp(spot.left + spot.width / 2, 0, width), clamp(spot.top + spot.height / 2, 0, height)];
  const { shards, cracks } = fracture(hit, width, height);

  // The copies stand exactly over the page, so they are added little by little while the cats of the row wink.
  // The first moment is left to the last cat: it is still changing its color.
  await skip.wait(COLOR);
  const page = blocks().map((node) => shoot(node)), cats: [from: Element, to: Element][] = [], pieces: HTMLElement[] = [];
  const mirror = () => { for (const [from, to] of cats) for (let i = 0; i < from.children.length; i++) { const d = from.children[i]!.getAttribute("d")!; if (to.children[i]!.getAttribute("d") !== d) to.children[i]!.setAttribute("d", d); } };
  let stopMirror = onFrame(mirror), isLeft = false;
  const clear = () => { isLeft = true; stopMirror(); stopCat(); skip.stop(); removeEventListener("resize", clear); removeEventListener("scroll", stay); document.removeEventListener("visibilitychange", clear); stage.remove(); };
  let stopCat = () => {};
  /** A scroll that was already on its way goes on without the person. */
  const stay = () => { if (Math.abs(scrollY - top) > 1) scrollTo({ top, behavior: "instant" }); };
  // The copy fits only this window. When the window changes or is hidden, the page simply comes back.
  addEventListener("resize", clear); addEventListener("scroll", stay); document.addEventListener("visibilitychange", clear);
  try {
    const wave = skip.wait(WAVE - COLOR);
    for (let i = 0; i < shards.length; ) {
      const until = performance.now() + 7;
      do { pieces.push(cut(shards[i++]!, page, stage, cats)); } while (i < shards.length && performance.now() < until);
      await new Promise(requestAnimationFrame);
      if (isLeft) return;
    }
    await Promise.all([wave, ...[...stage.querySelectorAll("img")].map((image) => image.decode().catch(() => {}))]);
    if (isLeft || skip.isOver) return;

    const lines = crackLines(stage, cracks, width, height);
    await skip.wait(CRACK);
    if (isLeft || skip.isOver) return;

    stopMirror(); stopMirror = () => {};
    big.room.style.visibility = "visible";
    stage.classList.add("is-broken");
    lines.svg.style.visibility = "hidden";
    const flights = pieces.map((piece, i) => fly(piece, shards[i]!, hit, width, height));

    let look = false;
    big.cat.play("wake"); big.cat.step(0); big.paint();
    stopCat = onFrame((dt, now) => {
      if (look) now - pointer.at < 3000 ? big.see(pointer.x, pointer.y) : big.see(...hit);
      if (big.cat.step(dt)) big.paint();
    });
    await skip.wait(STARE);
    look = true; big.cat.play("follow");
    await skip.wait(STARE);
    look = false; big.cat.play("show");
    await skip.wait(SHOW);
    if (isLeft) return;

    // The same flight backwards: the last crack closes where the first one was.
    if (!skip.isOver) look = true;
    for (const flight of flights) { flight.updatePlaybackRate(skip.isOver ? 2.4 : BACK); flight.reverse(); }
    await Promise.all(flights.map((flight) => flight.finished));
    if (isLeft) return;
    lines.svg.style.visibility = "visible";
    big.room.style.visibility = "hidden";
    stage.classList.remove("is-broken");
    for (const line of lines.moves) { line.updatePlaybackRate(1.6); line.reverse(); }
    await Promise.all(lines.moves.map((line) => line.finished));
  } finally { if (!isLeft) clear(); }
}

/** A press, a key or a try to scroll ends the scene sooner. The finger that painted the row is still down and does not count. */
function skipper() {
  let go = () => {};
  const control = new AbortController(), { signal } = control;
  const self = {
    isOver: false,
    wait: (seconds: number) => self.isOver ? Promise.resolve() : new Promise<void>((done) => { const timer = setTimeout(done, seconds * 1000); go = () => { clearTimeout(timer); done(); }; }),
    stop: () => { control.abort(); go(); },
  };
  const end = (event: Event) => { event.preventDefault(); event.stopPropagation(); self.isOver = true; go(); };
  const quiet = (event: Event) => { event.preventDefault(); event.stopPropagation(); };
  const key = (event: KeyboardEvent) => { if (!event.metaKey && !event.ctrlKey && !event.altKey && !event.repeat) end(event); };
  addEventListener("pointerdown", end, { signal, capture: true });
  addEventListener("keydown", key, { signal, capture: true });
  addEventListener("wheel", quiet, { signal, capture: true, passive: false });
  addEventListener("touchmove", quiet, { signal, capture: true, passive: false });
  addEventListener("click", quiet, { signal, capture: true });
  return self;
}

/** The header, the sections and the footer that are on the screen. */
const blocks = () => [...document.querySelectorAll("#root > *, #root > main > *")].filter((node) => {
  const r = node.getBoundingClientRect();
  return node.localName !== "main" && r.height > 0 && r.bottom > 0 && r.top < innerHeight;
});

/** Measures the page once: every shard is copied from this list and asks the browser nothing. */
function shoot(node: Element): Shot {
  const style = getComputedStyle(node), own = node.getBoundingClientRect(), box = grown(own, style.boxShadow === "none" ? 0 : SHADOW), kids: Shot[] = [];
  const isBox = !style.display.startsWith("inline") || style.display.length > 6, isShown = style.display !== "none" && style.display !== "contents";
  if (!(node instanceof SVGElement) && isShown) {
    for (const child of node.childNodes) {
      if (child instanceof Text) kids.push({ node: child, box: own, kids: [] });
      else if (child instanceof Element) {
        const kid = shoot(child); kids.push(kid);
        if (style.overflowX === "visible") { box.left = Math.min(box.left, kid.box.left); box.top = Math.min(box.top, kid.box.top); box.right = Math.max(box.right, kid.box.right); box.bottom = Math.max(box.bottom, kid.box.bottom); }
      }
    }
  }
  return { node, box, kids, ...(isBox && isShown ? { size: [style.width, style.height] as [string, string] } : {}) };
}

function copy({ node, box, size, kids }: Shot, area: Box, cats: [Element, Element][]): Node {
  const isHere = !size || meets(box, area);
  if (node instanceof SVGElement) {
    const twin = node.cloneNode(isHere) as Element;
    if (isHere && node.classList.contains("cat")) cats.push([node, twin]);
    return twin;
  }
  const twin = node.cloneNode(false);
  if (!(twin instanceof HTMLElement)) return twin;
  twin.removeAttribute("id");
  if (!isHere) { Object.assign(twin.style, { width: size[0], height: size[1], minWidth: 0, minHeight: 0, flex: "none" }); return twin; }
  if (twin instanceof HTMLImageElement) { twin.loading = "eager"; twin.decoding = "sync"; }
  for (const kid of kids) twin.append(copy(kid, area, cats));
  return twin;
}

/** One shard: the part of the page under it and the edge of the glass. */
function cut({ points, middle }: Shard, page: Shot[], stage: Element, cats: [Element, Element][]) {
  const xs = points.map(([x]) => x), ys = points.map(([, y]) => y), box: Box = { left: Math.floor(Math.min(...xs)), top: Math.floor(Math.min(...ys)), right: Math.ceil(Math.max(...xs)), bottom: Math.ceil(Math.max(...ys)) };
  const shape = points.map(([x, y]): Point => [x - box.left, y - box.top]), piece = document.createElement("div"), width = box.right - box.left, height = box.bottom - box.top;
  piece.className = "glass-shard";
  Object.assign(piece.style, { left: `${box.left}px`, top: `${box.top}px`, width: `${width}px`, height: `${height}px`, clipPath: `polygon(${shape.map(([x, y]) => `${x}px ${y}px`).join()})`, transformOrigin: `${middle[0] - box.left}px ${middle[1] - box.top}px` });
  for (const shot of page) {
    if (!meets(shot.box, box)) continue;
    const place = shot.node as HTMLElement, own = place.getBoundingClientRect(), twin = copy(shot, box, cats) as HTMLElement;
    Object.assign(twin.style, { position: "absolute", margin: 0, left: `${own.left - box.left}px`, top: `${own.top - box.top}px`, width: `${own.width}px`, height: `${own.height}px` });
    piece.append(twin);
  }
  const edge = draw("svg", { class: "glass-edge", viewBox: `0 0 ${width} ${height}` }, piece), line = shape.map((b, i) => { const at = (i || shape.length) - 1; return isBorder(points[at]!, points[i]!, stage) ? "" : `M${shape[at]!.join(" ")}L${b.join(" ")}`; }).join("");
  draw("path", { class: "glass-dark", d: line }, edge); draw("path", { class: "glass-light", d: line }, edge);
  stage.append(piece);
  for (const row of page) scrolled(row, piece);
  return piece;
}

/** The edge of the screen is not a crack. */
const isBorder = (a: Point, b: Point, { clientWidth, clientHeight }: Element) => [clientWidth, clientHeight].some((end, axis) => [0, end].some((limit) => Math.abs(a[axis]! - limit) < 0.5 && Math.abs(b[axis]! - limit) < 0.5));

/** Rows that are scrolled sideways stay where they were. */
function scrolled({ node, kids }: Shot, piece: Element) {
  if (node instanceof HTMLElement && node.scrollLeft) for (const twin of piece.querySelectorAll(`.${node.className.trim().split(/\s+/).join(".")}`)) twin.scrollLeft = node.scrollLeft;
  for (const kid of kids) scrolled(kid, piece);
}

/** Cracks run from the hit in bent rays, and rings join them, like in real glass. Some of the rings are missing, so the shards differ. */
function fracture([x, y]: Point, width: number, height: number) {
  const far = Math.max(...[[0, 0], [width, 0], [0, height], [width, height]].map(([a, b]) => Math.hypot(a! - x, b! - y)));
  const rays = width < 768 ? 10 : 14, rings = [0.11, 0.27, 0.54, 1.5], step = (Math.PI * 2) / rays, start = Math.random() * step;
  const net = Array.from({ length: rays }, (_, i) => {
    const angle = start + (i + between(-0.22, 0.22)) * step;
    return rings.map((ring, j): Point => { const a = angle + between(-0.16, 0.16) * step * (j ? 1 : 0), r = ring * far * (j === rings.length - 1 ? 1 : between(0.82, 1.18)); return [x + Math.cos(a) * r, y + Math.sin(a) * r]; });
  });
  const shards: Shard[] = [], cracks: Crack[] = [], last = rings.length - 1;
  const add = (points: Point[]) => {
    const seen = inside(points, width, height);
    if (seen.length < 3) return;
    const middle: Point = [seen.reduce((sum, p) => sum + p[0], 0) / seen.length, seen.reduce((sum, p) => sum + p[1], 0) / seen.length];
    shards.push({ points: seen, middle, far: clamp(Math.hypot(middle[0] - x, middle[1] - y) / far) });
  };
  for (let i = 0; i < rays; i++) {
    const a = net[i]!, b = net[(i + 1) % rays]!, isPair = i % 2 === 0 && i + 1 < rays;
    // Around the hit two sectors make one shard: smaller ones only look like dust.
    if (isPair) add([[x, y], a[0]!, b[0]!, net[(i + 2) % rays]![0]!]); else if (i % 2 === 0) add([[x, y], a[0]!, b[0]!]);
    cracks.push({ points: i % 2 === 0 ? [[x, y], ...a] : a, at: i % 2 === 0 ? 0 : rings[0]! });
    cracks.push({ points: [a[0]!, b[0]!], at: rings[0]! });
    for (let j = 0, from = 0; j < last; j++) {
      if (j + 1 < last && Math.random() < 0.28) continue;
      add([...a.slice(from, j + 2), ...b.slice(from, j + 2).reverse()]);
      if (j + 1 < last) cracks.push({ points: [a[j + 1]!, b[j + 1]!], at: rings[j + 1]! });
      from = j + 1;
    }
  }
  // The nearest shards are above the others: they fly at the person first.
  return { shards: shards.sort((a, b) => b.far - a.far), cracks };
}

/** Cuts a polygon by the edges of the screen. */
function inside(points: Point[], width: number, height: number) {
  const sides: [axis: 0 | 1, limit: number, sign: number][] = [[0, 0, 1], [0, width, -1], [1, 0, 1], [1, height, -1]];
  return sides.reduce((list, [axis, limit, sign]) => list.flatMap((b, i) => {
    const a = list[(i || list.length) - 1]!, da = (a[axis] - limit) * sign, db = (b[axis] - limit) * sign, out: Point[] = [];
    if (da < 0 !== db < 0) { const t = da / (da - db); out.push([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]); }
    if (db >= 0) out.push(b);
    return out;
  }), points);
}

function crackLines(stage: Element, cracks: Crack[], width: number, height: number) {
  const svg = draw("svg", { class: "glass-edge", viewBox: `0 0 ${width} ${height}` }, stage), moves: Animation[] = [];
  for (const name of ["glass-dark", "glass-light"]) for (const { points, at } of cracks) {
    const line = draw("path", { class: name, pathLength: "1", d: `M${points.map((p) => p.join(" ")).join("L")}` }, svg), delay = Math.sqrt(at) * CRACK * 620;
    moves.push(line.animate({ strokeDasharray: ["0 2", "1 2"] }, { duration: CRACK * 1000 - delay, delay, easing: "cubic-bezier(0.2, 0.7, 0.3, 1)", fill: "both" }));
  }
  return { svg, moves };
}

/** A shard is pushed towards the person, turns and falls. The path is counted ahead, so the browser moves it without the page's scripts. */
function fly(piece: HTMLElement, { points, middle, far }: Shard, hit: Point, width: number, height: number) {
  const dx = middle[0] - hit[0], dy = middle[1] - hit[1], away = Math.hypot(dx, dy) || 1, side = Math.max(width, height), push = 1 - far;
  const size = Math.max(...points.map(([x, y]) => Math.hypot(x - middle[0], y - middle[1])));
  const vx = (dx / away) * side * between(0.05, 0.16), vy = (dy / away) * side * 0.06 - side * between(0.02, 0.1), vz = side * (0.05 + push * between(0.08, 0.24));
  // Far enough for the highest and the biggest one to leave the screen.
  const drop = height - middle[1] + size * 1.7 + Math.abs(vy) * FALL + height * 0.25, turn = between(40, 110) * (1 - clamp(size / side) * 0.6) * (Math.random() < 0.5 ? -1 : 1);
  const axis = [-dy / away + between(-0.5, 0.5), dx / away + between(-0.5, 0.5), between(-0.5, 0.5)].map((v) => v.toFixed(3)).join();
  const steps = Array.from({ length: 17 }, (_, i) => { const k = i / 16, t = k * FALL; return { transform: `translate3d(${(vx * t).toFixed(1)}px, ${(vy * t + drop * k * k).toFixed(1)}px, ${(vz * t).toFixed(1)}px) rotate3d(${axis}, ${(turn * k * (0.35 + 0.65 * k)).toFixed(2)}deg)` }; });
  const delay = clamp(far * 0.75 + between(0, 0.25)) * SPREAD;
  return piece.animate(steps, { duration: FALL * 1000, delay: delay * 1000, endDelay: (SPREAD - delay) * 1000, fill: "both" });
}
