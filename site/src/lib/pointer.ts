/** Where the pointer is, for every cat at once. */
export const pointer = { x: 0, y: 0, at: -1e9 };
if (typeof window !== "undefined") {
  addEventListener("pointermove", (e) => { if (e.pointerType !== "touch") { pointer.x = e.clientX; pointer.y = e.clientY; pointer.at = performance.now(); } }, { passive: true });
}
