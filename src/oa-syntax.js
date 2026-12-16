// Diagnostics of the OA editor, computed by the OCaml oa_check (oaLib.oaCheck):
// errors and warnings as squiggles, and a summary of each automaton as a hint
// on its name.

const OWNER = "oa-syntax";
const DELAY_MS = 200;

export function initOaSyntax(monaco, editor, oaLibReady, onErrors) {
  const severity = {
    error: monaco.MarkerSeverity.Error,
    warning: monaco.MarkerSeverity.Warning,
    hint: monaco.MarkerSeverity.Hint,
  };
  let timer = null;
  async function run() {
    const lib = await oaLibReady;
    const model = editor.getModel();
    const diags = Array.from(lib.oaCheck(model.getValue()));
    monaco.editor.setModelMarkers(
      model,
      OWNER,
      diags.map((d) => ({
        startLineNumber: d.line,
        startColumn: d.col,
        endLineNumber: d.line,
        endColumn: Math.max(d.endCol, d.col + 1),
        severity: severity[d.severity],
        message: d.message,
      })),
    );
    onErrors(diags.filter((d) => d.severity === "error").length);
  }
  editor.onDidChangeModelContent(() => {
    clearTimeout(timer);
    timer = setTimeout(run, DELAY_MS);
  });
  oaLibReady.then(run, () => {});
}
