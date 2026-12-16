// Monarch tokenizer for the OA format (help/OA-format.md).
export const oaLanguage = {
  keywords: ["oa", "holes", "states", "initial", "final"],
  tokenizer: {
    root: [
      [/#.*$/, "comment"],
      [/^(\s*)(oa)(\s+)([A-Za-z0-9_][A-Za-z0-9_']*)/, ["", "keyword", "", "type.identifier"]],
      [/^\s*(holes|states|initial|final)\b(?!\s*->)/, "keyword"],
      [/\{/, "@brackets", "@hole"],
      [/[A-Za-z0-9_][A-Za-z0-9_']*/, "identifier"],
      [/->|[!?:\/=]/, "operator"],
      [/[}()\[\]]/, "@brackets"],
    ],
    // inside a hole map {j: action, ...}: a hole, then its action
    hole: [
      [/\s+/, ""],
      [/#.*$/, "comment", "@popall"],
      [/\}/, "@brackets", "@pop"],
      [/[A-Za-z0-9_][A-Za-z0-9_']*/, "variable"],
      [/:/, "operator", "@action"],
    ],
    action: [
      [/\s+/, ""],
      [/#.*$/, "comment", "@popall"],
      [/,/, "delimiter", "@pop"],
      [/\}/, { token: "@brackets", next: "@pop", goBack: 1 }],
      [/[A-Za-z0-9_][A-Za-z0-9_']*/, "identifier"],
      [/->|[!?:]/, "operator"],
    ],
  },
};

export const oaConfig = {
  comments: { lineComment: "#" },
  brackets: [["{", "}"], ["[", "]"], ["(", ")"]],
  autoClosingPairs: [{ open: "{", close: "}" }, { open: "[", close: "]" }, { open: "(", close: ")" }],
};
