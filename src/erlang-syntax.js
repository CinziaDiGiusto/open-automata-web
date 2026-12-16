// Erlang syntax errors in a Monaco editor, found by tree-sitter-erlang
// (WhatsApp's grammar, the one ELP uses) running in wasm in the browser.
//
// Errors come from two sources:
//  1. ERROR and MISSING nodes of the tree-sitter parse;
//  2. the clause terminators, which the grammar accepts loosely: every
//     function clause is its own `fun_decl` and its `;` or `.` is optional,
//     so we check them here (see checkClauseTerminators).

import { Parser, Language } from "web-tree-sitter";
import runtimeWasmUrl from "web-tree-sitter/web-tree-sitter.wasm?url";
import erlangWasmUrl from "./assets/tree-sitter-erlang.wasm?url";

const OWNER = "erlang-syntax";
const MAX_MARKERS = 50;
const DELAY_MS = 250;

let parserPromise = null;

function loadParser() {
  parserPromise ??= (async () => {
    await Parser.init({ locateFile: () => runtimeWasmUrl });
    const parser = new Parser();
    parser.setLanguage(await Language.load(erlangWasmUrl));
    return parser;
  })();
  return parserPromise;
}

const shorten = (s, n = 30) => {
  const one = s.replace(/\s+/g, " ").trim();
  return one.length > n ? one.slice(0, n - 1) + "…" : one;
};

// ---------------------------------------------------------------- 1. tree-sitter errors

function parseErrors(root, out) {
  (function walk(node) {
    if (out.length >= MAX_MARKERS) return;
    if (node.isMissing) {
      out.push({ start: node.startIndex, end: node.endIndex, message: `Syntax error: missing \`${node.type}\`` });
    } else if (node.type === "ERROR") {
      const text = shorten(node.text);
      out.push({
        start: node.startIndex,
        end: node.endIndex,
        message: text ? `Syntax error: unexpected \`${text}\`` : "Syntax error",
      });
    } else if (node.hasError) {
      for (const child of node.children) walk(child);
    }
  })(root);
}

// ---------------------------------------------------------------- 2. clause terminators

// name/arity of a fun_decl, or null when it cannot be told (e.g. a macro clause).
function clauseKey(decl) {
  const clause = decl.childForFieldName("clause");
  const name = clause?.childForFieldName("name");
  const args = clause?.childForFieldName("args");
  if (!name || !args) return null;
  return `${name.text}/${args.namedChildren.filter((c) => c.type !== "comment").length}`;
}

function terminator(decl) {
  const last = decl.lastChild;
  return last && (last.type === ";" || last.type === ".") ? last : null;
}

function checkClauseTerminators(root, out) {
  const forms = root.namedChildren; // top-level forms in source order
  for (let i = 0; i < forms.length && out.length < MAX_MARKERS; i++) {
    const decl = forms[i];
    if (decl.type !== "fun_decl" || decl.hasError) continue;
    const key = clauseKey(decl);
    const next = forms.slice(i + 1).find((f) => f.type !== "comment");
    if (next?.hasError || next?.type === "ERROR") continue; // already reported by the parse
    const nextKey = next?.type === "fun_decl" ? clauseKey(next) : null;
    const term = terminator(decl);
    const end = decl.endIndex;
    if (!term) {
      const sameFun = key && nextKey === key;
      out.push({
        start: end - 1,
        end,
        message: sameFun
          ? "Syntax error: missing `;` between clauses of the same function"
          : "Syntax error: missing `.` at the end of the function",
      });
    } else if (term.type === ";" && key && nextKey !== key) {
      out.push({
        start: term.startIndex,
        end: term.endIndex,
        message: next
          ? `Syntax error: \`;\` but the next clause is not ${key}; use \`.\` to end the function`
          : "Syntax error: the last function ends with `;` instead of `.`",
      });
    } else if (term.type === "." && key && nextKey === key) {
      out.push({
        start: term.startIndex,
        end: term.endIndex,
        message: `Syntax error: \`.\` ends ${key} but the next clause is also ${key}; use \`;\` between clauses`,
      });
    }
  }
}

// ---------------------------------------------------------------- Monaco

export function erlangSyntaxErrors(parser, text) {
  const tree = parser.parse(text);
  const out = [];
  try {
    parseErrors(tree.rootNode, out);
    checkClauseTerminators(tree.rootNode, out);
  } finally {
    tree.delete();
  }
  return out.slice(0, MAX_MARKERS);
}

function toMarkers(monaco, model, errors) {
  const len = model.getValueLength();
  return errors.map(({ start, end, message }) => {
    // Zero-width ranges (MISSING tokens) get one character so the squiggle shows.
    let s = Math.min(start, len);
    let e = Math.min(Math.max(end, s + 1), len);
    if (s === e && s > 0) s -= 1;
    const a = model.getPositionAt(s);
    const b = model.getPositionAt(e);
    return {
      severity: monaco.MarkerSeverity.Error,
      message,
      source: "tree-sitter-erlang",
      startLineNumber: a.lineNumber,
      startColumn: a.column,
      endLineNumber: b.lineNumber,
      endColumn: b.column,
    };
  });
}

/**
 * Check the editor's text for Erlang syntax errors after every change.
 * onResult(count) is called after each check; it is not called if the
 * grammar cannot be loaded (a warning is logged instead).
 */
export function initErlangSyntax(monaco, editor, onResult = () => {}) {
  let timer = null;
  const check = async () => {
    let parser;
    try {
      parser = await loadParser();
    } catch (e) {
      console.warn("Erlang syntax checking disabled: could not load tree-sitter-erlang", e);
      return;
    }
    const model = editor.getModel();
    if (!model) return;
    const markers = toMarkers(monaco, model, erlangSyntaxErrors(parser, model.getValue()));
    monaco.editor.setModelMarkers(model, OWNER, markers);
    onResult(markers.length);
  };
  editor.onDidChangeModelContent(() => {
    clearTimeout(timer);
    timer = setTimeout(check, DELAY_MS);
  });
  check();
}
