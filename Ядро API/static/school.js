"use strict";

(() => {
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const root = document.scrollingElement;
  if (!root) return;

  let target = root.scrollTop;
  let position = target;
  let previous = 0;
  let frame = 0;

  function stop() {
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    previous = 0;
  }

  function step(time) {
    const elapsed = previous ? Math.min(time - previous, 40) : 16;
    previous = time;
    target = Math.min(target, Math.max(0, root.scrollHeight - root.clientHeight));
    position += (target - position) * (1 - Math.exp(-elapsed / 76));
    const finished = Math.abs(target - position) < .65;
    root.scrollTop = finished ? target : position;
    if (finished) stop();
    else frame = requestAnimationFrame(step);
  }

  function nativeTarget(node) {
    if (!(node instanceof Element)) return true;
    if (node.closest("input, select, textarea, [contenteditable], dialog, [data-native-scroll]")) return true;
    for (let parent = node; parent && parent !== root; parent = parent.parentElement) {
      const scroll = getComputedStyle(parent).overflowY;
      if (/auto|scroll|overlay/.test(scroll) && parent.scrollHeight > parent.clientHeight + 1) return true;
    }
    return false;
  }

  window.addEventListener("wheel", (event) => {
    if (reduced.matches || event.defaultPrevented || event.ctrlKey || event.metaKey ||
        event.shiftKey || event.altKey || Math.abs(event.deltaX) >= Math.abs(event.deltaY) ||
        nativeTarget(event.target)) {
      stop();
      return;
    }
    const scale = event.deltaMode === 1 ? 18 : event.deltaMode === 2 ? root.clientHeight : 1;
    const max = root.scrollHeight - root.clientHeight;
    if (max <= 0) return;
    if (!frame) position = target = root.scrollTop;
    target = Math.max(0, Math.min(max, target + event.deltaY * scale));
    if (!frame && target === position) return;
    event.preventDefault();
    if (!frame) frame = requestAnimationFrame(step);
  }, { passive: false });

  for (const name of ["pointerdown", "touchstart", "keydown", "hashchange", "pagehide", "school:view"]) {
    window.addEventListener(name, stop, { passive: true });
  }
  reduced.addEventListener("change", stop);

})();
