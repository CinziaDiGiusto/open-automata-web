// Minimal Monarch tokenizer for Erlang (Monaco has no built-in Erlang mode).
export const erlangLanguage = {
  keywords: [
    "after", "and", "andalso", "band", "begin", "bnot", "bor", "bsl", "bsr", "bxor",
    "case", "catch", "cond", "div", "end", "fun", "if", "let", "not", "of", "or",
    "orelse", "receive", "rem", "try", "when", "xor",
  ],
  tokenizer: {
    root: [
      [/%.*$/, "comment"],
      [/^-[a-z_]+/, "keyword"],
      [/"/, "string", "@string"],
      [/\$\\?./, "string"],
      [/[A-Z_][A-Za-z0-9_@]*/, "variable"],
      [/[a-z][A-Za-z0-9_@]*(?=\s*\()/, { cases: { "@keywords": "keyword", "@default": "type.identifier" } }],
      [/[a-z][A-Za-z0-9_@]*/, { cases: { "@keywords": "keyword", "@default": "constant" } }],
      [/'[^']*'/, "constant"],
      [/\d+#[0-9a-zA-Z]+|\d+(\.\d+)?([eE][-+]?\d+)?/, "number"],
      [/->|<-|=>|:=|!|\|\||::/, "operator"],
      [/[{}()\[\]]/, "@brackets"],
    ],
    string: [
      [/[^\\"]+/, "string"],
      [/\\./, "string.escape"],
      [/"/, "string", "@pop"],
    ],
  },
};

export const erlangConfig = {
  comments: { lineComment: "%" },
  brackets: [["{", "}"], ["[", "]"], ["(", ")"]],
  autoClosingPairs: [
    { open: "{", close: "}" }, { open: "[", close: "]" }, { open: "(", close: ")" },
    { open: '"', close: '"' },
  ],
};
