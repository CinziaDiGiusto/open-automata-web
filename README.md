# Open Automata Workbench

A single web page for working with open automata (OA):

- **left half, top:** the Erlang editor;
- **left half, bottom:** the OA editor;
- **right half:** the graph of the OA code.

The separators between the three parts can be dragged (or moved with the arrow keys once focused; double-click puts them back in the middle). Their position is remembered.

In the Erlang editor, **Open ▾** opens one of the `.erl` files of [examples/](examples/) (bundled into the page at build time; [examples/chorer/](examples/chorer/) holds the examples of [chorer](https://github.com/gabrielegenovese/chorer/tree/master/examples) by Gabriele Genovese) or a local file; the OA editor can **Load** a local file. Both can **Save** their contents to disk under a name you choose: Chrome and Edge show the native "Save as" dialog (name and folder), other browsers ask for the name and download the file. The chosen name becomes the editor's file name, also used by the `.dot`, `.pdf` and `.aut` downloads.

The Erlang editor marks syntax errors with red squiggles as you type; hovering one shows its message. Parsing is done in the browser by [tree-sitter-erlang](https://github.com/WhatsApp/tree-sitter-erlang), the grammar used by the Erlang Language Platform, compiled to wasm. Both editors are also kept in the browser's local storage, so a reload loses nothing. On a first visit both editors are empty: use **Open ▾** to start from an example.

The buttons call OCaml functions, compiled to WebAssembly with [wasm_of_ocaml](https://github.com/ocsigen/js_of_ocaml) and run in the browser:

| Button | What it does | OCaml function (`ocaml/core/oa_core.ml`) |
|---|---|---|
| **New** | clears both editors and the graph; the files become `untitled.erl` and `untitled.oa` (Ctrl/Cmd+Z in an editor brings its text back) | — |
| **Erlang → OA** | translates the Erlang code into the OA editor: one automaton per participant (spawned process, or exported function that sends or receives messages), one mailbox (size 1) per process, a forwarding coordinator, and their composition `system`; pids are followed through arguments, registered names and messages; programs where the destination of a send still cannot be computed (no dynamic networks) or where a process sends messages to itself are rejected (see [help/Erlang-to-OA.md](help/Erlang-to-OA.md)) | `erl_to_oa` |
| **OA → dot** | converts the OA code to dot and draws it below (every automaton of the file, compositions included, one box each). The graph can be zoomed (−, +, the percentage label for 100%, Fit, or Ctrl/Cmd + wheel) and panned by dragging, and downloaded as `.dot` or as a vector `.pdf` (converted from Graphviz's SVG in the browser with jsPDF and svg2pdf.js, since the wasm Graphviz cannot write PDF) | `oa_to_dot` |
| **Compose** | replaces each composition `oa X = M[S/k, …]` by the automaton it denotes (Ctrl/Cmd+Z undoes it) | `oa_compose` |
| **Export CADP** | downloads the last composition of the OA code (or its only automaton) in CADP's [AUT format](https://cadp.inria.fr/man/aut.html) (`.aut`) | `oa_to_cadp` |

The OA editor checks the code as you type: errors and warnings are squiggles, and hovering the dots under an automaton's name shows a summary (states, transitions, holes; closed, 1-synchronous, deterministic).

## The OA format

The OA format follows the Rocq formalisation (`open-automata/coordination/rocq/OA.v`); see [help/OA-format.md](help/OA-format.md) for the grammar and the design choices. Examples are in [examples/](examples/) (`buffer.oa`, `counterexample.oa`, `coord.oa`, from Figures 1, 2, 4 and 5 of the paper).

```
oa Buffer                                   # an automaton
holes P, Q
initial b0
final b0
b0 -> b1 : {P: send} / push                 # hole map {P ↦ send}, emitted action push
b1 -> b0 : {Q: recv} / pop

oa Producer                                 # closed: no holes
initial p0
final p0
p0 -> p1 : send                             # bare action: empty hole map
p1 -> p0 : compute

oa BP = Buffer[Producer/P]                  # composition M[S/k]; Compose expands it
```

## Export to CADP

**Export CADP** (`oatool --cadp`) composes the automata of the OA code and writes the result in CADP's [AUT format](https://cadp.inria.fr/man/aut.html); the page downloads it as a `.aut` file.

- **What is exported:** the last composition `oa X = M[S/k, ...]` of the file. If the file has no composition and a single automaton, that automaton is exported. A file with several automata and no composition is rejected, with a message asking to add a composition line.
- **States:** the initial state is numbered 0. Final states are dropped, since AUT has no final states.
- **Labels:** a label is the emitted action, for example `push` or `"c->s:req"`. If some holes are left unfilled, the label is the whole OA label, for example `"{Q: recv} / pop"`. Plain names are written unquoted, everything else between double quotes.
- An action named `i` is read by CADP as its internal action τ.

For example, `examples/coord.oa` gives:

```
des (0, 3, 3)
(0, "c->s:req", 1)
(0, "c->s:quit", 2)
(1, "s->c:resp", 0)
```

To check that CADP accepts a file: `bcg_io buffer.aut buffer.bcg`.

The same functions are available on the command line through [`oatool`](#batch-mode-oatool).

**Online:** https://cinziadigiusto.github.io/open-automata-web/

The page bundles Monaco and Graphviz (`@hpcc-js/wasm-graphviz`) and needs no network once loaded.

## Prerequisites

On macOS:

```sh
brew install node binaryen          # npm comes with node; wasm_of_ocaml needs Binaryen >= 119
opam install dune wasm_of_ocaml-compiler js_of_ocaml js_of_ocaml-ppx   # OCaml >= 5.2
```

In every new shell, load the opam environment first:

```sh
eval $(opam env)
```

Otherwise another `dune` on the `PATH`, such as the one shipped with Rocq Platform, may be used, and the build fails with *"Version 3.25 of the dune language is not supported"*.

## Build and run locally

All commands are run from the repository root.

```sh
npm install          # once
npm run dev          # build the OCaml to wasm, then serve the page at http://localhost:5173
```

`npm run dev` reloads the page when the JS or CSS changes. After changing OCaml code, run `npm run ocaml` (which runs `dune build` and copies the wasm into `public/ocaml/`), then reload the page.

| Command | Effect |
|---|---|
| `npm run ocaml` | `dune build`, then copy `_build/default/ocaml/web/oa_web.bc.wasm.*` to `public/ocaml/` |
| `npm run build` | the above, then build the production site into `dist/` |
| `npm run preview` | serve `dist/` at http://localhost:4173 |
| `dune build` | build the OCaml only: the library, the wasm module and `oatool` |
| `dune test` | run the OCaml tests: unit tests and the `oatool` cram test |

## Batch mode: `oatool`

`oatool` runs the code behind the buttons on a file, from the command line. Run it from the repository root without installing it; `dune exec` builds it first if needed:

```sh
dune exec oatool -- examples/pingpong.erl                    # Erlang → OA, printed on stdout
dune exec oatool -- --all -d out examples/pingpong.erl       # out/pingpong.oa, out/pingpong.dot, out/pingpong.aut
dune exec oatool -- --compose --dot - --no-oa examples/pingpong.erl | dot -Tsvg > pingpong.svg
dune exec oatool -- --from oa --compose examples/buffer.oa  # start from OA: no translation
dune exec oatool -- --help
```

Everything after `--` is passed to `oatool`.

```
oatool [options] INPUT
```

`INPUT` is an Erlang (`.erl`) or OA (`.oa`) file, or `-` for stdin, in which case `--from` is needed. The pipeline is:

```
INPUT ──translate──▶ OA ──compose (×N)──▶ OA ──▶ OA text  (--oa)
                                              ├──to dot──▶ dot      (--dot)  [──▶ svg/pdf/png  (--render)]
                                              └──to CADP─▶ CADP    (--cadp)
```

| Option | Step | Default |
|---|---|---|
| `--from erl\|oa` | kind of `INPUT` | from the extension |
| `--translate` / `--no-translate` | “Erlang → OA” button (same as `--from erl` / `--from oa`) | on for `.erl` |
| `--compose` | “Compose” button. Repeat it to compose several times | off |
| `--oa FILE` / `--no-oa` | write the OA text | on, to stdout |
| `--dot FILE` | “OA → dot” button: write the dot graph | off |
| `--render FMT` | run Graphviz `dot -TFMT` on the dot file (`svg`, `pdf`, `png`…). Needs `dot` installed (`brew install graphviz`); implies `--dot` | off |
| `--cadp FILE` | “Export CADP” button: write the composed OA in CADP's AUT format | off |
| `--all` | turn on the OA, dot and CADP outputs | |
| `-d DIR`, `--outdir DIR` | outputs with no `FILE` go to `DIR/<input base name>.{oa,dot,aut}` instead of stdout | |
| `-v` | print each step on stderr | |

`FILE` may be `-` for stdout. On an error, `oatool` prints `INPUT: step: message` and exits with status 1.

To install it on your `PATH`:

```sh
dune build && dune install oatool --prefix ~/.local     # gives ~/.local/bin/oatool
```

Each CI run also uploads a Linux build of `oatool` as a workflow artifact, on the run's page under the Actions tab.

## Where to change things

| File | Content |
|---|---|
| `ocaml/core/oa_core.ml` | **the four operations, to be replaced by the real ones.** Pure OCaml, used by both the page and `oatool`. Raise `Failure msg` on errors; the page shows the message in the status bar |
| `ocaml/web/oa_web.ml` | JavaScript bindings. They export the global `oaLib` with `erlToOa`, `oaToDot`, `oaCompose`, `oaToCadp`, each returning `{ok, text, error}` |
| `ocaml/bin/oatool.ml` | the command line |
| `ocaml/test/` | unit tests (`test_core.ml`) and the `oatool` cram test (`oatool.t`). After an output changes, `dune test` shows the difference and `dune promote` accepts it |
| `index.html`, `src/main.js`, `src/style.css` | the page |
| `src/erlang-syntax.js` | Erlang syntax errors. It reports tree-sitter's `ERROR` and `MISSING` nodes, plus its own check of the `;` and `.` that end function clauses, because the grammar accepts those loosely |
| `src/assets/tree-sitter-erlang.wasm` | the compiled Erlang grammar, committed; see [Rebuilding the Erlang grammar](#rebuilding-the-erlang-grammar) |
| `src/graph-zoom.js` | zoom and pan of the graph |
| `src/svg-pdf.js` | SVG → PDF for the graph download. jsPDF and svg2pdf.js are loaded only when the button is first used. jsPDF's built-in fonts cover only Latin-1, so when a label has other characters (such as `↦`), DejaVu Sans is embedded and used for all the text; such PDFs are about 200 KB |
| `src/erlang-lang.js` | Erlang syntax highlighting. An OA highlighter can be added the same way once the format is fixed |

Adding an operation takes four changes:

1. a function in `oa_core.ml` (and in `oa_core.mli`);
2. a method in `oa_web.ml`;
3. a button in `index.html` with its handler in `actions` in `src/main.js`;
4. optionally, an option in `oatool.ml`.

## Rebuilding the Erlang grammar

`src/assets/tree-sitter-erlang.wasm` is built from WhatsApp's grammar and committed, so a normal build does not need the tree-sitter tools. The version it was built from is recorded in `src/assets/tree-sitter-erlang.VERSION`. To update it:

```sh
scripts/build-erlang-grammar.sh            # default tag, 0.23.0
scripts/build-erlang-grammar.sh 0.24.0     # another tag of github.com/WhatsApp/tree-sitter-erlang
```

The script uses `tree-sitter-cli`, which downloads its own wasm compiler the first time (about 170 MB, cached in `~/.cache/tree-sitter`). Keep the CLI version in the script equal to the `web-tree-sitter` version in `package.json`.

Do **not** install the npm package called `tree-sitter-erlang`: it is a security placeholder, not the grammar.

## Deployment

Every push to `main` on GitHub runs [`.github/workflows/pages.yml`](.github/workflows/pages.yml). It:

1. builds and tests the OCaml;
2. builds the site;
3. publishes it to **https://cinziadigiusto.github.io/open-automata-web/**.

Progress and logs are on the repository's **Actions** tab.

One-time setup: on GitHub, in **Settings → Pages → Build and deployment**, set **Source** to **GitHub Actions**.

## Troubleshooting

- **The status bar says "the OCaml wasm module did not load".** `public/ocaml/` is missing or stale: run `npm run ocaml`.
- **wasm_of_ocaml complains about `wasm-opt` or `wasm-merge`.** Binaryen is missing or older than 119: `brew install binaryen`.
- **"Version 3.25 of the dune language is not supported".** The wrong `dune` is on the `PATH`: run `eval $(opam env)`.
