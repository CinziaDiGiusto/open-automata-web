// Zoom and pan for the Graphviz SVG shown in the graph pane.
//
// The SVG is resized (CSS width/height = natural size x scale) inside the
// pane, which scrolls, so the drawing stays sharp at every zoom level.
//   - buttons: zoom out, zoom in, level (click: 100%), fit
//   - Ctrl/Cmd + wheel (and trackpad pinch): zoom around the pointer
//   - drag: pan
// A new graph is shown fitted to the pane (but not above 100%), unless the
// user has chosen a zoom level, which is then kept across redraws. Fit
// fits the pane at any size and keeps fitting when the pane is resized.

const MIN = 0.1;
const MAX = 8;
const STEP = 1.25;

const clamp = (s) => Math.min(MAX, Math.max(MIN, s));

export function createGraphZoom({ view, zoomOut, zoomIn, level, fit }) {
  let svg = null;
  let natW = 0;
  let natH = 0;
  let scale = 1;
  // "auto": fit the pane but not above 100% (initial); "fit": fit the pane
  // (Fit button); "user": a level chosen by the user, kept across redraws.
  let mode = "auto";

  const pad = () => parseFloat(getComputedStyle(view).paddingLeft) || 0;

  function fitScale() {
    const p = pad();
    const w = (view.clientWidth - 2 * p) / natW;
    const h = (view.clientHeight - 2 * p) / natH;
    return clamp(Math.min(w, h));
  }

  // Set the scale, keeping the point (cx, cy) of the pane (client coords
  // relative to the pane) fixed; by default the pane's centre.
  function apply(newScale, cx = view.clientWidth / 2, cy = view.clientHeight / 2) {
    if (!svg) return;
    newScale = clamp(newScale);
    const p = pad();
    const x = (view.scrollLeft + cx - p) / scale;
    const y = (view.scrollTop + cy - p) / scale;
    scale = newScale;
    svg.style.width = `${natW * scale}px`;
    svg.style.height = `${natH * scale}px`;
    view.scrollLeft = x * scale + p - cx;
    view.scrollTop = y * scale + p - cy;
    level.textContent = `${Math.round(scale * 100)}%`;
  }

  function setUser(newScale, cx, cy) {
    mode = "user";
    apply(newScale, cx, cy);
  }

  const modeScale = () => (mode === "auto" ? Math.min(1, fitScale()) : fitScale());

  function enable(on) {
    for (const b of [zoomOut, zoomIn, level, fit]) b.disabled = !on;
  }

  zoomIn.addEventListener("click", () => setUser(scale * STEP));
  zoomOut.addEventListener("click", () => setUser(scale / STEP));
  level.addEventListener("click", () => setUser(1));
  fit.addEventListener("click", () => {
    mode = "fit";
    apply(fitScale());
  });

  view.addEventListener(
    "wheel",
    (e) => {
      if (!svg || !(e.ctrlKey || e.metaKey)) return;
      e.preventDefault();
      const r = view.getBoundingClientRect();
      // A mouse-wheel notch is ~100; cap it so one notch is about x1.28.
      // Trackpad pinches send small deltas and are not affected.
      const d = Math.max(-25, Math.min(25, e.deltaY));
      setUser(scale * Math.exp(-d * 0.01), e.clientX - r.left, e.clientY - r.top);
    },
    { passive: false },
  );

  // Drag to pan.
  let drag = null;
  view.addEventListener("pointerdown", (e) => {
    if (!svg || e.button !== 0) return;
    drag = { x: e.clientX, y: e.clientY, left: view.scrollLeft, top: view.scrollTop };
    view.setPointerCapture(e.pointerId);
    view.classList.add("panning");
  });
  view.addEventListener("pointermove", (e) => {
    if (!drag) return;
    view.scrollLeft = drag.left - (e.clientX - drag.x);
    view.scrollTop = drag.top - (e.clientY - drag.y);
  });
  const endDrag = () => {
    drag = null;
    view.classList.remove("panning");
  };
  view.addEventListener("pointerup", endDrag);
  view.addEventListener("pointercancel", endDrag);

  // Keep fitting while the pane is resized, in fit mode.
  new ResizeObserver(() => {
    if (svg && mode !== "user") apply(modeScale());
  }).observe(view);

  enable(false);

  return {
    /** Show a new SVG (text from Graphviz). */
    show(svgText) {
      view.innerHTML = svgText;
      svg = view.querySelector("svg");
      if (!svg) {
        enable(false);
        return;
      }
      // Natural size in CSS px (Graphviz gives width/height in pt).
      natW = svg.width.baseVal.value || svg.viewBox.baseVal.width;
      natH = svg.height.baseVal.value || svg.viewBox.baseVal.height;
      if (!svg.getAttribute("viewBox")) svg.setAttribute("viewBox", `0 0 ${natW} ${natH}`);
      svg.removeAttribute("width");
      svg.removeAttribute("height");
      enable(true);
      const kept = scale;
      scale = 1;
      view.scrollLeft = view.scrollTop = 0;
      apply(mode === "user" ? kept : modeScale(), 0, 0);
    },
  };
}
