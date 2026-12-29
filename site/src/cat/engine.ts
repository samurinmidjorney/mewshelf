/**
 * The cat of the app: the same drawing and the same motion as in App/Core/MascotMotion.swift.
 * MascotShape there is `draw` here, MascotMotion is `step`. Change both together.
 * Only the page has the scenes of the color row: refuse, curious, spin, doze, read, purr, hide, wink,
 * and the ones of the broken page (glass.ts): signal, wake, show.
 * Everything is measured in ball radii. The head is a real sphere: eyes and ears sit on it and are
 * turned by yaw (right), pitch (up) and roll (clockwise), then flattened to 2D.
 */
export type Point = [number, number];
export interface Pose { yaw: number; pitch: number; roll: number; open: number; tall: number; ear: number; scale: number; alpha: number; /** The right eye alone: 1 is shut. */ wink: number }
export interface Eye { x: number; y: number; w: number; h: number; r: number; ax: number; ay: number }
export interface Drawing { body: string; eyes: string }
type Extra = { turn?: number; blink?: boolean; from?: Partial<Pose> };
type Step = [seconds: number, pose: Partial<Pose>, extra?: Extra];
/** `still` is the one pose for people who asked for less motion: the cat takes it at once. */
interface State { steps?: () => Step[]; once?: boolean; hold?: boolean; still?: Partial<Pose> }

const EYE = { gap: 0.31, y: 0.02, w: 0.235, h: 0.55, shutW: 0.27, shutH: 0.095 };
const EAR = { base: [0.5, 0.72], tip: [0.62, 1.19], wide: 0.33, deep: 0.3, round: 0.06, foot: 0.12 } as const;

const RAD = Math.PI / 180;
const TURN = Math.PI * 2;
/** Speed of each value, 1/s. Critically damped: it eases in and stops, never overshoots. */
const SPEED: Pose = { yaw: 9, pitch: 9, roll: 7, open: 16, tall: 10, ear: 9, scale: 14, alpha: 12, wink: 16 };
export const REST: Pose = { yaw: 0, pitch: 0, roll: 0, open: 1, tall: 1, ear: 0, scale: 1, alpha: 1, wink: 0 };
const KEYS = Object.keys(REST) as (keyof Pose)[];

export const mix = (a: number, b: number, t: number) => a + (b - a) * t;
export const clamp = (v: number, a = 0, b = 1) => Math.min(b, Math.max(a, v));
export const smooth = (a: number, b: number, v: number) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t); };
const between = (a: number, b: number) => a + Math.random() * (b - a);
const n = (v: number) => Math.round(v * 100) / 100;

/** Yaw and pitch in degrees, with a small curious tilt towards the raised side. */
export const look = (yaw: number, pitch: number, roll = (-yaw * pitch) / 70) => ({ yaw: yaw * RAD, pitch: pitch * RAD, roll: roll * RAD });

const SAD = { ...look(0, -20, 0), ear: -1, tall: 0.74 }, GLAD = { ...look(0, 4), ear: 1, tall: 1.1 }, BACK = { yaw: Math.PI, pitch: 0, roll: 0 };
/** Looks at the person: the pointer is on the cat, or the cat waits for an answer. */
const FACE = { ...look(0, 4), ear: 1, tall: 1.12 };

/** The three poses of the drawing in the mockup: REST, ASIDE and GLAD. */
const ASIDE = look(24, 22);
/** Asleep: the head goes down a little, the ears relax. */
const DREAM = { ...look(0, -12, 5), open: 0, ear: -0.35 };

/** A state is a list of [seconds to hold, pose, extra]. It loops unless `once` or `hold` is set. */
const STATES = {
  idle: { steps: () => {
    const side = Math.random() < 0.5 ? -1 : 1;
    return [[between(3, 6), look(0, 0)], [between(1.4, 2.4), look(side * between(16, 26), between(12, 22))],
      [between(3, 6), look(0, 0)], [between(1, 1.8), look(-side * between(14, 22), between(-12, -4))]];
  } },
  /** Looks where it is told to: at the pointer, a row, a card. */
  follow: {},
  think: { still: look(24, 22), steps: () => [[1.1, look(24, 22)], [0.9, look(8, 26)], [1.2, look(-24, 20)], [0.8, look(-10, 4)]] },
  /** The single turn: something is found or saved. */
  found: { once: true, still: GLAD, steps: () => [[1.25, { ...look(0, 0), ear: 1 }, { turn: 1 }], [1.2, { ...look(0, 6), ear: 1, tall: 1.1 }, { blink: true }]] },
  /** It was stroked: squeezes its eyes for a moment. */
  petted: { once: true, still: GLAD, steps: () => [[0.16, { ...look(0, 0), open: 0, scale: 0.92 }], [0.9, FACE]] },
  lost: { hold: true, still: SAD, steps: () => [
    [0.55, { ...look(0, -14, 0), ear: -1, tall: 0.82 }], [0.36, { ...look(-15, -14, 0), ear: -1, tall: 0.82 }],
    [0.42, { ...look(15, -14, 0), ear: -1, tall: 0.82 }], [9, SAD]] },
  /** Shakes its head: no, thank you. */
  refuse: { steps: () => [
    [between(1.6, 2.6), look(0, 0)], [0.34, { ...look(-22, -4, 0), ear: -0.6 }], [0.34, { ...look(20, -4, 0), ear: -0.6 }], [0.32, { ...look(-16, -4, 0), ear: -0.6 }],
    [0.32, { ...look(10, -4, 0), ear: -0.4 }], [1.6, FACE, { blink: true }]] },
  /** Looks at something above it, then at something on the other side. */
  curious: { still: ASIDE, steps: () => [[between(1.8, 2.8), ASIDE], [between(1.2, 2), look(0, 0), { blink: true }], [between(1.6, 2.4), look(-24, 12)], [0.9, look(-20, -10)], [between(1, 1.8), look(0, 0)]] },
  /** Glad, one slow turn around itself, glad again. */
  spin: { still: GLAD, steps: () => [[between(2, 3), GLAD], [1.5, { ...look(0, 0), ear: 1 }, { turn: 1 }], [2.2, GLAD, { blink: true }], [between(1.6, 2.6), look(0, 0)]] },
  /** The eyelids get heavy, it falls asleep, an ear twitches, it wakes up as if nothing happened. */
  doze: { steps: () => [
    [between(1.6, 2.4), look(0, 0)], [0.7, { ...look(0, -3), open: 0.6 }], [0.5, { ...look(0, 0), open: 0.85 }], [0.8, { ...look(0, -6, 2), open: 0.4, ear: -0.2 }], [0.4, { ...look(0, -5, 2), open: 0.6, ear: -0.2 }],
    [between(3, 4.5), DREAM], [0.14, { ...DREAM, ear: 0.4 }], [between(2, 3), DREAM], [1.4, FACE, { blink: true }]] },
  /** Reads three lines, left to right, and thinks about them. */
  read: { steps: () => [
    [between(1.2, 2), look(0, 0)], ...[-4, -9, -14].flatMap((pitch): Step[] => [[0.42, look(-20, pitch, 0)], [0.34, look(-7, pitch, 0)], [0.34, look(7, pitch, 0)], [0.46, look(20, pitch, 0)]]),
    [1.3, look(14, 24), { blink: true }]] },
  /** Purrs: shuts its eyes and sways a little. */
  purr: { still: GLAD, steps: () => [
    [between(1.6, 2.4), GLAD], [1, { ...look(0, 3, 7), open: 0, ear: 0.6 }], [1, { ...look(0, 3, -7), open: 0, ear: 0.6 }], [1, { ...look(0, 3, 7), open: 0, ear: 0.6 }], [1, { ...look(0, 3, -7), open: 0, ear: 0.6 }], [0.5, { ...look(0, 3, 0), open: 0, ear: 0.6 }]] },
  /** Hide and seek: turns its back, twitches an ear, looks over the shoulder. */
  hide: { still: ASIDE, steps: () => [
    [between(1.4, 2.2), ASIDE], [1.7, BACK], [0.16, { ...BACK, ear: 0.9 }], [0.9, BACK], [1, look(76, 6, 0)], [1.3, BACK], [0.14, { ...BACK, ear: 0.7 }], [0.6, BACK], [1.8, FACE, { blink: true }]] },
  /** Looks at you and winks. */
  wink: { steps: () => [[between(1.8, 3), look(0, 0)], [0.9, { ...look(0, 4, 4), ear: 0.7 }], [0.3, { ...look(0, 4, 6), wink: 1, ear: 1 }], [1.2, { ...look(0, 4, 4), ear: 0.7 }], [between(1, 1.8), look(-18, 12)]] },
  /** Waits for an answer: straight at you, ears up. */
  wait: { still: FACE, steps: () => [[9, FACE]] },
  /** Keeps a secret: shows its back, moves only an ear. */
  away: { still: BACK, steps: () => [[between(3, 5), BACK], [0.16, { ...BACK, ear: 0.9 }], [0.2, BACK], [0.14, { ...BACK, ear: 0.7 }]] },
  /** Appears in its place, back to us, and turns its face. A little less than half a turn: this way it is clear where to turn. */
  enter: { once: true, steps: () => [
    [0.22, { yaw: -0.96 * Math.PI }, { from: { yaw: -0.96 * Math.PI, scale: 0.8, alpha: 0 } }], [1.1, look(0, 0)], [0.8, look(0, 0), { blink: true }]] },
  /** One wink to the neighbor: all nine have the same color. */
  signal: { once: true, still: GLAD, steps: () => [[0.26, { ...look(0, 4, 6), wink: 1, ear: 1 }], [0.7, FACE]] },
  /** Slept behind the page and is woken by the broken glass. */
  wake: { hold: true, still: FACE, steps: () => [[0.5, DREAM, { from: DREAM }], [9, { ...FACE, tall: 1.2 }]] },
  /** One slow turn around itself, then a wink. */
  show: { hold: true, still: GLAD, steps: () => [[1.75, { ...look(0, 0), ear: 1 }, { turn: 1 }], [0.34, { ...look(0, 4, 6), wink: 1, ear: 1 }], [9, GLAD]] },
} satisfies Record<string, State>;
export type CatState = keyof typeof STATES;

/** The box of the drawing in Figma: 144 high, the ball is 120 across. */
export const FRAME = { box: 144, x: 72, y: 82, r: 60 };

export class CatEngine {
  /** Less motion: poses change at once, no blinking, no looking around. */
  static calm = false;
  now: Pose = { ...REST };
  private speed: Pose = { yaw: 0, pitch: 0, roll: 0, open: 0, tall: 0, ear: 0, scale: 0, alpha: 0, wink: 0 };
  private goal: Pose = { ...REST };
  private time = 0;
  private left = 0;
  private queue: Step[] = [];
  private started: CatState | null = null;
  private startedAt = 0;
  private turns = 0;
  private spin = false;
  private blinkAt = 2;
  private blinkStart = -9;
  private gaze: Point | null = null;
  private isTouched = false;
  /** What to go on with after a state that plays once. */
  private after: CatState = "idle";
  name: CatState = "idle";
  /** Ears up while it looks around: the cat waits for something. */
  alert = false;
  /** Speed of a whole turn, 1/s. A big cat turns slower. */
  turning = 6;

  play(name: CatState, after: CatState = "idle") {
    const state = STATES[name] as State;
    if (name === this.name) {
      if (!state.once) return;
      // Ten pages in a row do not turn the cat ten times. But it can be stroked often.
      if (name !== "petted" || this.time - this.startedAt < 0.3) { this.after = after; return; }
    }
    this.name = name; this.after = after; this.queue = []; this.left = 0; this.started = null; this.startedAt = this.time;
    // Whole turns are dropped, so the next look takes the short way round.
    this.now.yaw -= TURN * Math.round(this.now.yaw / TURN);
    this.turns = 0;
    if (CatEngine.calm) {
      this.goal = { ...REST, ...state.still };
      this.left = state.once ? state.steps!().reduce((sum, [seconds]) => sum + seconds, 0) : Infinity;
    } else if (name === "follow") this.goal = { ...REST }; else this.next();
  }

  /** Starts in the resting picture of a state, the one from the mockup, and lives on from there. */
  pose(name: CatState) {
    const state = STATES[name] as State, [first, ...rest] = state.steps?.() ?? [];
    // The first picture is already there, so the scene goes on from the second step.
    this.name = name; this.queue = rest; this.left = 0; this.started = name; this.turns = 0;
    Object.assign(this.now, REST, state.still ?? first?.[1]);
    this.goal = { ...this.now };
    for (const k of KEYS) this.speed[k] = 0;
  }

  private next() {
    const state = STATES[this.name] as State;
    if (!state.steps) return;
    if (!this.queue.length) {
      if (this.started === this.name && state.once) { this.play(this.after); return; }
      if (this.started === this.name && state.hold) { this.left = 9; return; }
      this.queue = state.steps(); this.started = this.name;
    }
    const [seconds, pose, extra = {}] = this.queue.shift()!;
    if (extra.from) { Object.assign(this.now, REST, extra.from); for (const k of KEYS) this.speed[k] = 0; }
    if (extra.turn) this.turns += extra.turn;
    this.goal = { ...REST, ...pose };
    this.left = seconds;
    this.goal.yaw += this.turns * TURN;
    if (extra.blink) this.blink();
  }

  blink() { if (CatEngine.calm) return; this.blinkStart = this.time; this.blinkAt = this.time + between(2.4, 5.6); }

  /** Where to look in the state `follow`, in ball radii from the middle of the ball, y down. `isTouched`: the pointer is on the cat itself. */
  see(x: number, y: number, isTouched = false) { this.gaze = [x, y]; this.isTouched = isTouched; }

  /** Returns false when nothing moves, so the picture need not be drawn again. */
  step(dt: number): boolean {
    this.time += dt;
    if (CatEngine.calm) {
      if ((this.left -= dt) <= 0 && (STATES[this.name] as State).once) this.play(this.after);
      const moves = KEYS.some((k) => this.now[k] !== this.goal[k]);
      Object.assign(this.now, this.goal);
      return moves;
    }
    if ((STATES[this.name] as State).steps && (this.left -= dt) <= 0) this.next();
    if (this.name === "follow" && this.gaze) {
      const [x, y] = this.gaze, far = Math.hypot(x, y) || 1, reach = far / (far + 1.6);
      this.goal = { ...REST, ...(this.isTouched ? FACE : { ...look((x / far) * reach * 30, (-y / far) * reach * 28), ...(this.alert ? { ear: FACE.ear, tall: FACE.tall } : {}) }) };
    }
    if (this.time > this.blinkAt && this.goal.open === 1) this.blink();
    let moves = this.time - this.blinkStart < 0.4;
    for (const k of KEYS) {
      let w = SPEED[k];
      if (k === "yaw") {
        const far = Math.abs(this.goal.yaw - this.now.yaw);
        if (far > 1.2) this.spin = true; else if (far < 0.02) this.spin = false;
        if (this.spin) w = this.turning;
      }
      const d = this.now[k] - this.goal[k], e = Math.exp(-w * dt), m = (this.speed[k] + w * d) * dt;
      this.speed[k] = (this.speed[k] - w * m) * e;
      this.now[k] = this.goal[k] + (d + m) * e;
      if (Math.abs(this.now[k] - this.goal[k]) > 0.0006 || Math.abs(this.speed[k]) > 0.004) moves = true;
    }
    return moves;
  }

  /** Eyelids: 0 open, 1 shut. */
  private get shut() {
    const since = this.time - this.blinkStart;
    return since < 0.09 ? smooth(0, 0.09, since) : 1 - smooth(0.12, 0.27, since);
  }

  /**
   * The picture as two SVG paths. `cx`, `cy` is the middle of the ball, `R` its radius.
   * `still` (0…1) turns the face to the front with open eyes: the camera flies into an eye.
   * `isOneEyed` leaves out the left eye, when the scene draws it itself.
   */
  draw(cx: number, cy: number, R: number, still = 0, isOneEyed = false): Drawing {
    const now = this.now, k = 1 - still;
    const pose = { ...now, yaw: now.yaw * k, pitch: now.pitch * k, roll: now.roll * k, open: mix(now.open, 1, still), tall: mix(now.tall, 1, still) };
    const turn = turner(pose), s = R * mix(now.scale, 1, still);
    // The ball leans a little towards the look, no further.
    const ox = cx + R * 0.05 * Math.sin(pose.yaw) * Math.cos(pose.pitch), oy = cy - R * 0.05 * Math.sin(pose.pitch);
    const at = ([x, y]: number[]) => `${n(ox + x! * s)} ${n(oy + y! * s)}`;
    const trace = (points: Point[]) => (points.length ? `M${points.map(at).join("L")}Z` : "");
    let body = `M${at([-1, 0])}A${n(s)} ${n(s)} 0 1 1 ${at([1, 0])}A${n(s)} ${n(s)} 0 1 1 ${at([-1, 0])}Z`, eyes = "";
    for (const side of [-1, 1]) {
      const ear = earShape(side, pose.ear, turn);
      body += trace(ear) + creases(ear, EAR.foot).map(trace).join("");
      const shut = Math.max(this.shut, side > 0 ? pose.wink : 0) * k;
      const eye = isOneEyed && side < 0 ? null : eyeShape(side, pose, turn, shut);
      if (eye) eyes += pill(ox + eye.x * s, oy + eye.y * s, eye.w * s, eye.h * s, eye.ax, eye.ay);
    }
    return { body, eyes };
  }

  /** An eye as it stands when the cat looks straight ahead, for the camera. */
  static eyeBox(cx: number, cy: number, R: number, side = 1) { return { x: cx + side * EYE.gap * R, y: cy - EYE.y * R, w: EYE.w * R, h: EYE.h * R }; }
}

function turner(p: Pose) {
  const cy = Math.cos(p.yaw), sy = Math.sin(p.yaw), cp = Math.cos(p.pitch), sp = Math.sin(p.pitch), cr = Math.cos(p.roll), sr = Math.sin(p.roll);
  // Head space (x right, y up, z to the viewer) to the screen (y down).
  return (x: number, y: number, z: number): [number, number, number] => {
    const y1 = y * cp + z * sp, z1 = z * cp - y * sp;
    const x2 = x * cy + z1 * sy, z2 = z1 * cy - x * sy;
    return [x2 * cr + y1 * sr, -(y1 * cr - x2 * sr), z2];
  };
}
type Turn = ReturnType<typeof turner>;

/** An ear is a soft cone, so it keeps its shape from any side, even from the back. */
function earShape(side: number, pose: number, turn: Turn): Point[] {
  const [bx, by] = EAR.base;
  const angle = pose < 0 ? -pose * 32 * RAD : -pose * 7 * RAD, grow = pose < 0 ? 1 + pose * 0.2 : 1 + pose * 0.06;
  const dx = (EAR.tip[0] - bx) * grow, dy = (EAR.tip[1] - by) * grow;
  const tx = bx + dx * Math.cos(angle) + dy * Math.sin(angle), ty = by + dy * Math.cos(angle) - dx * Math.sin(angle);
  const far = Math.hypot(bx, by), ax = by / far, ay = -bx / far, points: Point[] = [], rings = 12;
  for (let k = 0; k <= rings; k++) {
    // Closer rings towards the tip, where the edge of the ear bends most.
    const t = 1 - (1 - k / rings) ** 2, thin = Math.pow(1 - t, 0.82), wide = EAR.wide * thin + EAR.round * t, deep = EAR.deep * thin + EAR.round * t;
    const x = mix(bx, tx, t), y = mix(by, ty, t);
    for (let i = 0; i < 28; i++) {
      const c = Math.cos((i / 28) * TURN) * wide, s = Math.sin((i / 28) * TURN) * deep, p = turn(side * (x + ax * c), y + ay * c, 0.08 + s);
      points.push([p[0], p[1]]);
    }
  }
  const [x, y] = turn(side * tx, ty, 0.08);
  for (let i = 0; i < 40; i++) { const t = (i / 40) * TURN; points.push([x + EAR.round * Math.cos(t), y + EAR.round * Math.sin(t)]); }
  return hull(points);
}

/** The eye turns and narrows with the ball but stays an even stroke: only its axis and width change. */
function eyeShape(side: number, pose: Pose, turn: Turn, shut: number): Eye | null {
  const open = clamp(pose.open * (1 - shut)), step = 0.02;
  const middle = turn(side * EYE.gap, EYE.y, Math.sqrt(1 - EYE.gap ** 2 - EYE.y ** 2));
  const show = smooth(0.32, 0.62, middle[2]); // gone before it can touch the edge
  if (show < 0.15) return null;
  const up = turn(side * EYE.gap, EYE.y + step, Math.sqrt(1 - EYE.gap ** 2 - (EYE.y + step) ** 2));
  const out = turn(side * EYE.gap + step, EYE.y, Math.sqrt(1 - (side * EYE.gap + step) ** 2 - EYE.y ** 2));
  const vx = (up[0] - middle[0]) / step, vy = (up[1] - middle[1]) / step, ux = (out[0] - middle[0]) / step, uy = (out[1] - middle[1]) / step;
  const long = Math.hypot(vx, vy), narrow = Math.abs(ux * vy - uy * vx) / long;
  const w = (mix(EYE.shutW, EYE.w, open) / 2) * show * narrow, h = (mix(EYE.shutH, EYE.h * pose.tall, open) / 2) * mix(0.5, 1, show) * long;
  return { x: middle[0], y: middle[1], w, h, r: Math.min(w, h), ax: vx / long, ay: vy / long };
}

/** A stroke with round ends. `w` and `h` are half sizes, `ax`, `ay` the direction of its height. */
function pill(x: number, y: number, w: number, h: number, ax: number, ay: number) {
  const r = Math.min(w, h), p = (px: number, py: number) => `${n(x - ay * px + ax * py)} ${n(y + ax * px + ay * py)}`, a = `A${n(r)} ${n(r)} 0 0 0 `;
  return `M${p(-w, -h + r)}${a}${p(-w + r, -h)}L${p(w - r, -h)}${a}${p(w, -h + r)}L${p(w, h - r)}${a}${p(w - r, h)}L${p(-w + r, h)}${a}${p(-w, h - r)}Z`;
}

function hull(points: Point[]): Point[] {
  points.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const half = (list: Point[]) => {
    const out: Point[] = [];
    for (const p of list) {
      while (out.length > 1) {
        const a = out[out.length - 2]!, b = out[out.length - 1]!;
        if ((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]) > 0) break;
        out.pop();
      }
      out.push(p);
    }
    out.pop();
    return out;
  };
  return half(points).concat(half(points.slice().reverse())); // same direction as the ball's arc
}

/**
 * Fills the sharp corners between an ear and the ball: a small circle rolls along the ear
 * until it touches the ball too, and the gap behind it is closed.
 */
function creases(ear: Point[], r: number): Point[][] {
  const out: Point[][] = [], count = ear.length;
  const roll = (i: number) => {
    const p = ear[(i + count) % count]!, a = ear[(i - 1 + count) % count]!, b = ear[(i + 1) % count]!, len = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
    const x = p[0] + ((b[1] - a[1]) / len) * r, y = p[1] - ((b[0] - a[0]) / len) * r;
    return { p, x, y, d: Math.hypot(x, y) - 1 - r };
  };
  let a = roll(0);
  for (let i = 1; i <= count; i++) {
    const b = roll(i);
    if (a.d < 0 !== b.d < 0) {
      const t = a.d / (a.d - b.d), px = mix(a.p[0], b.p[0], t), py = mix(a.p[1], b.p[1], t), cx = mix(a.x, b.x, t), cy = mix(a.y, b.y, t);
      const from = Math.atan2(py - cy, px - cx), to = Math.atan2(-cy, -cx) - from, span = Math.atan2(Math.sin(to), Math.cos(to));
      const patch: Point[] = [[0, 0]];
      for (let k = 0; k <= 12; k++) patch.push([cx + r * Math.cos(from + (span * k) / 12), cy + r * Math.sin(from + (span * k) / 12)]);
      out.push(span < 0 ? patch : patch.reverse());
    }
    a = b;
  }
  return out;
}
