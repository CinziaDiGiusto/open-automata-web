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

// examples/pingpong.erl
const SAMPLE_ERL = `%% Ping-pong: two processes exchange N pings and pongs, then ping stops pong.
-module(pingpong).
-export([start/0]).

start() ->
    Pong = spawn(?MODULE, pong, []),
    register(pong, Pong),
    spawn(?MODULE, ping, [3]).

ping(0) ->
    pong ! finished;
ping(N) ->
    pong ! {ping, self()},
    receive
        pong -> ok
    end,
    ping(N - 1).

pong() ->
    receive
        finished ->
            ok;
        {ping, Ping} ->
            Ping ! pong,
            pong()
    end.
`;

// examples/buffer.oa, shortened (Figures 1 and 2 of the paper).
const SAMPLE_OA = `# A one-place buffer between a producer and a consumer.
# The format is described in help/OA-format.md.

oa Buffer
holes P, Q
initial b0
final b0
b0 -> b1 : {P: send} / push
b1 -> b0 : {Q: recv} / pop

oa Producer                     # closed: no holes
initial p0
final p0
p0 -> p1 : send                 # a bare action has the empty hole map
p1 -> p0 : compute

oa BP = Buffer[Producer/P]      # press Compose to expand it
`;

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
      value: localStorage.getItem(STORE + "erl") ?? SAMPLE_ERL,
    }),
  },
  oa: {
    ext: ".oa",
    nameEl: document.getElementById("oa-name"),
    editor: monaco.editor.create(document.getElementById("oa-editor"), {
      ...editorOpts,
      language: "oa",
      value: localStorage.getItem(STORE + "oa") ?? SAMPLE_OA,
    }),
  },
};

for (const [key, p] of Object.entries(panes)) {
  p.nameEl.textContent = localStorage.getItem(STORE + key + ":name") ?? (key === "erl" ? "pingpong.erl" : "buffer.oa");
  p.editor.onDidChangeModelContent(() => localStorage.setItem(STORE + key, p.editor.getValue()));
}

// Erlang syntax errors: squiggles in the left editor, count in the status bar.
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

document.querySelectorAll("[data-load]").forEach((btn) =>
  btn.addEventListener("click", () => {
    loadTarget = btn.dataset.load;
    fileInput.accept = loadTarget === "erl" ? ".erl,.hrl,text/plain" : ".oa,.txt,text/plain";
    fileInput.value = "";
    fileInput.click();
  }),
);

fileInput.addEventListener("change", async () => {
  const file = fileInput.files[0];
  if (!file || !loadTarget) return;
  panes[loadTarget].editor.setValue(await file.text());
  setName(loadTarget, file.name);
  status(`Loaded ${file.name}`);
});

document.querySelectorAll("[data-save]").forEach((btn) =>
  btn.addEventListener("click", () => {
    const key = btn.dataset.save;
    download(panes[key].nameEl.textContent, panes[key].editor.getValue());
  }),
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

// OA errors: squiggles in the right editor, count in the status bar.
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
  // Erlang -> OA, into the right editor.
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
