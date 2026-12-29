/** One animation loop for the page. It sleeps when nobody needs a frame. */
type Task = (dt: number, now: number) => void;
const tasks = new Set<Task>();
let frame = 0, last = 0;

function tick(now: number) {
  const dt = Math.min(0.05, (now - last) / 1000);
  last = now;
  for (const task of tasks) task(dt, now);
  frame = tasks.size ? requestAnimationFrame(tick) : 0;
}

export function onFrame(task: Task): () => void {
  tasks.add(task);
  if (!frame) { last = performance.now(); frame = requestAnimationFrame(tick); }
  return () => { tasks.delete(task); };
}

/** Calls back when the element comes near the screen and when it leaves. */
export function onScreen(node: Element, change: (isHere: boolean) => void, margin = "0px"): () => void {
  const observer = new IntersectionObserver((list) => change(list[list.length - 1]!.isIntersecting), { rootMargin: margin });
  observer.observe(node);
  return () => observer.disconnect();
}

export const isCalm = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;
