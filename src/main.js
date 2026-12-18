import * as monaco from "monaco-editor/editor";
import "monaco-editor/features/register.all";
import EditorWorker from "monaco-editor/editor/editor.worker?worker";
import { Graphviz } from "@hpcc-js/wasm-graphviz";
import { erlangLanguage, erlangConfig } from "./erlang-lang.js";
import { initErlangSyntax } from "./erlang-syntax.js";
import { oaLanguage, oaConfig } from "./oa-lang.js";
import { initOaSyntax } from "./oa-syntax.js";
import { createGraphZoom } from "./graph-zoom.js";
import { svgToPdf } from "./svg-pdf.js";
import "./style.css";

self.MonacoEnvironment = { getWorker: () => new EditorWorker() };

// ---------------------------------------------------------------- status

const statusEl = document.getElementById("status");
function status(msg, kind = "info") {
  statusEl.textContent = msg;
  statusEl.className = `status ${kind}`;
}

// ---------------------------------------------------------------- editors

monaco.languages.register({ id: "erlang", extensions: [".erl", ".hrl"] });
monaco.languages.setMonarchTokensProvider("erlang", erlangLanguage);
monaco.languages.setLanguageConfiguration("erlang", erlangConfig);
monaco.languages.register({ id: "oa", extensions: [".oa"] });
monaco.languages.setMonarchTokensProvider("oa", oaLanguage);
monaco.languages.setLanguageConfiguration("oa", oaConfig);

const STORE = "oa-workbench:";
const editorOpts = {
  automaticLayout: true,
  minimap: { enabled: false },
  fontSize: 13,
  scrollBeyondLastLine: false,
};

const panes = {
  erl: {
    ext: ".erl",
    nameEl: document.getElementById("erl-name"),
    editor: monaco.editor.create(document.getElementById("erl-editor"), {
      ...editorOpts,
      language: "erlang",
      value: localStorage.getItem(STORE + "erl") ?? "",
    }),
  },
  oa: {
    ext: ".oa",
    nameEl: document.getElementById("oa-name"),
    editor: monaco.editor.create(document.getElementById("oa-editor"), {
      ...editorOpts,
      language: "oa",
      value: localStorage.getItem(STORE + "oa") ?? "",
    }),
  },
};

for (const [key, p] of Object.entries(panes)) {
  p.nameEl.textContent = localStorage.getItem(STORE + key + ":name") ?? `untitled.${key}`;
  p.editor.onDidChangeModelContent(() => localStorage.setItem(STORE + key, p.editor.getValue()));
}

// Erlang syntax errors: squiggles in the Erlang editor, count in the status bar.
let erlErrors = 0;
initErlangSyntax(monaco, panes.erl.editor, (n) => {
  if (n > 0) status(`Erlang: ${n} syntax error${n > 1 ? "s" : ""} (hover the red squiggles)`, "error");
  else if (erlErrors > 0) status("Erlang: no syntax errors");
  erlErrors = n;
});

function setName(key, name) {
  panes[key].nameEl.textContent = name;
  localStorage.setItem(STORE + key + ":name", name);
}

const baseName = (key) => panes[key].nameEl.textContent.replace(/\.[^.]*$/, "") || "untitled";

// ---------------------------------------------------------------- files

function download(name, data, type = "text/plain") {
  const url = URL.createObjectURL(data instanceof Blob ? data : new Blob([data], { type }));
  const a = Object.assign(document.createElement("a"), { href: url, download: name });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

const fileInput = document.getElementById("file-input");
let loadTarget = null;

// Opens the file picker for the editor `key` ("erl" or "oa").
function openLocal(key) {
  loadTarget = key;
  fileInput.accept = key === "erl" ? ".erl,.hrl,text/plain" : ".oa,.txt,text/plain";
  fileInput.value = "";
  fileInput.click();
}

document.querySelectorAll("[data-load]").forEach((btn) => btn.addEventListener("click", () => openLocal(btn.dataset.load)));

// Splitters: the vertical one between the editors and the graph, the
// horizontal one between the Erlang and the OA editors. Drag, or use the
// arrow keys when focused; double-click goes back to half. The position
// is kept in local storage.
function splitter(el, { container, axis, first, second, key }) {
  const LIMIT = [0.15, 0.85];
  const set = (f) => {
    f = Math.min(LIMIT[1], Math.max(LIMIT[0], f));
    container.style.setProperty(first, `${f}fr`);
    container.style.setProperty(second, `${1 - f}fr`);
    el.setAttribute("aria-valuenow", String(Math.round(f * 100)));
    localStorage.setItem(STORE + key, String(f));
  };
  // the pointer is on the middle of the splitter: the first track ends half
  // the splitter's size before it (padding of the container excluded)
  const fraction = (e) => {
    const r = container.getBoundingClientRect();
    const cs = getComputedStyle(container);
    const gap = axis === "x" ? el.offsetWidth : el.offsetHeight;
    const [start, size, pos] =
      axis === "x"
        ? [r.left + parseFloat(cs.paddingLeft), r.width - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight), e.clientX]
        : [r.top + parseFloat(cs.paddingTop), r.height - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom), e.clientY];
    return (pos - start - gap / 2) / (size - gap);
  };
  const saved = parseFloat(localStorage.getItem(STORE + key));
  set(Number.isFinite(saved) ? saved : 0.5);
  el.addEventListener("pointerdown", (e) => {
    if (e.button !== 0) return;
    e.preventDefault();
    el.setPointerCapture(e.pointerId);
    el.classList.add("dragging");
    document.body.classList.add(`resizing-${axis}`);
    const move = (ev) => set(fraction(ev));
    const up = () => {
      el.classList.remove("dragging");
      document.body.classList.remove(`resizing-${axis}`);
      el.removeEventListener("pointermove", move);
      el.removeEventListener("pointerup", up);
      el.removeEventListener("pointercancel", up);
    };
    el.addEventListener("pointermove", move);
    el.addEventListener("pointerup", up);
    el.addEventListener("pointercancel", up);
  });
  el.addEventListener("dblclick", () => set(0.5));
  el.addEventListener("keydown", (e) => {
    const step = e.shiftKey ? 0.1 : 0.02;
    const cur = parseFloat(container.style.getPropertyValue(first));
    const back = axis === "x" ? "ArrowLeft" : "ArrowUp";
    const fwd = axis === "x" ? "ArrowRight" : "ArrowDown";
    if (e.key === back) set(cur - step);
    else if (e.key === fwd) set(cur + step);
    else if (e.key === "Home") set(LIMIT[0]);
    else if (e.key === "End") set(LIMIT[1]);
    else return;
    e.preventDefault();
  });
}
splitter(document.getElementById("split-v"), {
  container: document.querySelector(".workspace"), axis: "x", first: "--left", second: "--right", key: "split-x",
});
splitter(document.getElementById("split-h"), {
  container: document.querySelector(".editors"), axis: "y", first: "--top", second: "--bottom", key: "split-y",
});

// Open ▾ in the Erlang pane: the .erl files of examples/ (bundled at build
// time), or a local file.
const ERL_EXAMPLES = import.meta.glob("../examples/*.erl", { query: "?raw", import: "default", eager: true });
// The examples of chorer by Gabriele Genovese (see examples/chorer/README.md).
const CHORER_EXAMPLES = import.meta.glob("../examples/chorer/*.erl", { query: "?raw", import: "default", eager: true });
const openBtn = document.getElementById("erl-open");
const openMenu = document.getElementById("erl-open-menu");

// Under the button, aligned on its right edge, down to the bottom of the
// window at most (the menu scrolls when it is longer).
function placeMenu() {
  const r = openBtn.getBoundingClientRect();
  const top = r.bottom + 4;
  Object.assign(openMenu.style, {
    top: `${top}px`,
    right: `${window.innerWidth - r.right}px`,
    maxHeight: `${Math.max(120, window.innerHeight - top - 8)}px`,
  });
}

function setMenu(open) {
  if (open) placeMenu();
  openMenu.hidden = !open;
  openBtn.setAttribute("aria-expanded", String(open));
  if (open) openMenu.querySelector("button")?.focus();
}
// its fixed position would go stale
window.addEventListener("resize", () => setMenu(false));
window.addEventListener("scroll", (e) => { if (!openMenu.contains(e.target)) setMenu(false); }, true);

function menuItem(label, onChoose) {
  const b = Object.assign(document.createElement("button"), { type: "button", textContent: label });
  b.setAttribute("role", "menuitem");
  b.addEventListener("click", () => {
    setMenu(false);
    onChoose();
  });
  return b;
}

function exampleItems(files) {
  for (const path of Object.keys(files).sort()) {
    const name = path.split("/").pop();
    openMenu.append(
      menuItem(name, () => {
        panes.erl.editor.setValue(files[path]);
        setName("erl", name);
        status(`Opened example ${name}`);
      }),
    );
  }
}
exampleItems(ERL_EXAMPLES);
openMenu.append(Object.assign(document.createElement("hr"), { role: "separator" }));
openMenu.append(Object.assign(document.createElement("div"), { className: "menu-heading", textContent: "chorer (G. Genovese)" }));
exampleItems(CHORER_EXAMPLES);
openMenu.append(Object.assign(document.createElement("hr"), { role: "separator" }));
openMenu.append(menuItem("Local file…", () => openLocal("erl")));

openBtn.addEventListener("click", () => setMenu(openMenu.hidden));
document.addEventListener("click", (e) => {
  if (!openMenu.hidden && !openMenu.parentElement.contains(e.target)) setMenu(false);
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && !openMenu.hidden) {
    setMenu(false);
    openBtn.focus();
  }
});

fileInput.addEventListener("change", async () => {
  const file = fileInput.files[0];
  if (!file || !loadTarget) return;
  panes[loadTarget].editor.setValue(await file.text());
  setName(loadTarget, file.name);
  status(`Loaded ${file.name}`);
});

// Save: the native "Save as" dialog where the browser has one (Chrome,
// Edge), otherwise a dialog of the page that asks for the name, then a
// download. The chosen name becomes the editor's file name.
const saveDialog = document.getElementById("save-dialog");
const saveName = document.getElementById("save-name");
document.getElementById("save-cancel").addEventListener("click", () => saveDialog.close("cancel"));

// The name typed in the page's dialog, or null if cancelled.
function askName(suggested) {
  return new Promise((resolve) => {
    saveDialog.returnValue = "";
    saveName.value = suggested;
    saveDialog.addEventListener("close", () => resolve(saveDialog.returnValue === "save" ? saveName.value : null), {
      once: true,
    });
    saveDialog.showModal();
    const dot = suggested.lastIndexOf(".");
    saveName.setSelectionRange(0, dot > 0 ? dot : suggested.length);
  });
}

// Trimmed, no path separators, with the extension if it has none.
function fixName(name, ext) {
  name = name.trim().replace(/[\\/:]/g, "_");
  return /\.[^.]+$/.test(name) ? name : name + ext;
}

async function saveAs(key) {
  const { ext } = panes[key];
  const text = panes[key].editor.getValue();
  const suggested = panes[key].nameEl.textContent;
  if (window.showSaveFilePicker) {
    try {
      const handle = await window.showSaveFilePicker({
        suggestedName: suggested,
        types: [{ description: key === "erl" ? "Erlang" : "Open automata", accept: { "text/plain": [ext] } }],
      });
      const w = await handle.createWritable();
      await w.write(text);
      await w.close();
      setName(key, handle.name);
      status(`Saved ${handle.name}`);
      return;
    } catch (e) {
      if (e.name === "AbortError") return status("Save cancelled");
      // SecurityError and the like (e.g. inside a frame): use the page's dialog
    }
  }
  const typed = await askName(suggested);
  if (typed === null) return status("Save cancelled");
  const name = fixName(typed, ext);
  download(name, text);
  setName(key, name);
  status(`Saved ${name}`);
}

document.querySelectorAll("[data-save]").forEach((btn) =>
  btn.addEventListener("click", () => saveAs(btn.dataset.save).catch((e) => status(`Save: ${e.message ?? e}`, "error"))),
);

// ---------------------------------------------------------------- OCaml

// oa_web.bc.wasm.js loads asynchronously and then defines globalThis.oaLib.
const oaLibReady = new Promise((resolve, reject) => {
  const t0 = Date.now();
  (function poll() {
    if (globalThis.oaLib) resolve(globalThis.oaLib);
    else if (Date.now() - t0 > 15000) reject(new Error("the OCaml wasm module did not load"));
    else setTimeout(poll, 20);
  })();
});

// OA errors: squiggles in the OA editor, count in the status bar.
let oaErrors = 0;
initOaSyntax(monaco, panes.oa.editor, oaLibReady, (n) => {
  if (n > 0) status(`OA: ${n} error${n > 1 ? "s" : ""} (hover the red squiggles)`, "error");
  else if (oaErrors > 0) status("OA: no errors");
  oaErrors = n;
});

async function callOCaml(method, input, label) {
  const lib = await oaLibReady;
  const r = lib[method](input);
  if (!r.ok) {
    status(`${label}: ${r.error}`, "error");
    return null;
  }
  return r.text;
}

// ---------------------------------------------------------------- graph

const graphView = document.getElementById("graph-view");
const dlDot = document.getElementById("dl-dot");
const dlPdf = document.getElementById("dl-pdf");
const graphvizReady = Graphviz.load();
let lastDot = "";
let lastSvg = "";
const graphZoom = createGraphZoom({
  view: graphView,
  zoomOut: document.getElementById("zoom-out"),
  zoomIn: document.getElementById("zoom-in"),
  level: document.getElementById("zoom-level"),
  fit: document.getElementById("zoom-fit"),
});

dlDot.addEventListener("click", () => download(baseName("oa") + ".dot", lastDot, "text/vnd.graphviz"));
dlPdf.addEventListener("click", async () => {
  dlPdf.disabled = true;
  status("Making the PDF…");
  try {
    download(baseName("oa") + ".pdf", await svgToPdf(lastSvg), "application/pdf");
    status("PDF downloaded");
  } catch (e) {
    status(`PDF: ${e.message ?? e}`, "error");
  } finally {
    dlPdf.disabled = false;
  }
});

// ---------------------------------------------------------------- buttons

// Empties an editor; Ctrl/Cmd+Z in it brings the text back.
function clearEditor(ed) {
  ed.pushUndoStop();
  ed.executeEdits("new", [{ range: ed.getModel().getFullModelRange(), text: "" }]);
  ed.pushUndoStop();
}

// New: both editors empty, untitled files, no graph.
document.getElementById("new").addEventListener("click", () => {
  clearEditor(panes.erl.editor);
  clearEditor(panes.oa.editor);
  setName("erl", "untitled.erl");
  setName("oa", "untitled.oa");
  graphZoom.show('<p class="hint">Press “OA → dot” to draw the OA code.</p>');
  lastDot = lastSvg = "";
  dlDot.disabled = dlPdf.disabled = true;
  status("New: both editors cleared (Ctrl/Cmd+Z in an editor undoes it)");
});

const actions = {
  // Erlang -> OA, into the OA editor.
  async b1() {
    const text = await callOCaml("erlToOa", panes.erl.editor.getValue(), "Erlang → OA");
    if (text === null) return;
    panes.oa.editor.setValue(text);
    setName("oa", baseName("erl") + ".oa");
    status("OA code generated");
  },
  // OA -> dot, drawn below and downloadable.
  async b2() {
    const dot = await callOCaml("oaToDot", panes.oa.editor.getValue(), "OA → dot");
    if (dot === null) return;
    const gv = await graphvizReady;
    try {
      lastSvg = gv.dot(dot, "svg");
    } catch (e) {
      status(`OA → dot: Graphviz could not draw the dot output: ${e.message ?? e}`, "error");
      return;
    }
    lastDot = dot;
    graphZoom.show(lastSvg);
    dlDot.disabled = dlPdf.disabled = false;
    status("Graph drawn");
  },
  // compose, replacing the OA editor's text (undo with Ctrl/Cmd+Z).
  async b3() {
    const ed = panes.oa.editor;
    const text = await callOCaml("oaCompose", ed.getValue(), "Compose");
    if (text === null) return;
    if (text === ed.getValue()) {
      status("Nothing to compose: write a composition such as  oa S = M[A/j, B/k]");
      return;
    }
    ed.pushUndoStop();
    ed.executeEdits("compose", [{ range: ed.getModel().getFullModelRange(), text }]);
    ed.pushUndoStop();
    status("OA code replaced by its composition (Ctrl/Cmd+Z to undo)");
  },
  // OA -> CADP, downloaded.
  async b4() {
    const text = await callOCaml("oaToCadp", panes.oa.editor.getValue(), "Export CADP");
    if (text === null) return;
    download(baseName("oa") + ".aut", text);
    status(`CADP file exported: ${baseName("oa")}.aut`);
  },
};

for (const [id, fn] of Object.entries(actions)) {
  const btn = document.getElementById(id);
  btn.addEventListener("click", async () => {
    btn.disabled = true;
    try {
      await fn();
    } catch (e) {
      status(`${btn.textContent}: ${e.message ?? e}`, "error");
    } finally {
      btn.disabled = false;
    }
  });
}

oaLibReady.then(
  () => status("Ready"),
  (e) => status(e.message, "error"),
);
