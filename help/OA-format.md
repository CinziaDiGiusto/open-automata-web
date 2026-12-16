# A textual format for open automata (`.oa`)

## Context

The workbench's right-hand editor holds "OA code", but there is no defined format yet. Today there is only the stub output in `examples/hello.oa` (`oa`, `initial`, `s -> s' : a`). The format should match the formalisation in `../open-automata/coordination/rocq`, so that the tools behind the buttons (`oa_to_dot`, `oa_compose`, `oa_to_cadp` in `ocaml/core/oa_core.ml`) work on the same objects the proofs are about.

What the Rocq development fixes (`OA.v`, Def. 1 of the paper):

- `OA = { St; init; holes : list Hole; trans : St -> hmap -> Act -> St -> Prop; final : St -> Prop }`
- a hole map `hmap = Hole -> option Act` is a **partial** map: its domain is the set of holes involved in the transition;
- there are no variables, guards or assignments, and there is a set of final states;
- closed OA: no holes, so every transition has the empty map (written `α` alone in the paper);
- composition `plug M S k` = M[S/k], and `fill M [(j1,S1);…]` = M[S1/j1,…,Sn/jn];
- actions used in the paper (`TopDown.v`): plain names (`push`, `send`), interactions `p->q:l`, sends `q!l` and receives `p?l`.

## Proposed format

It is line-based, and the current `hello.oa` is already valid in it.

```
# Figure 1: a one-place buffer (comments start with #)
oa Buffer
holes P, Q
initial b0
final b0
b0 -> b1 : {P: send} / push
b1 -> b0 : {Q: recv} / pop

oa Producer                     # closed: no "holes" line
initial p0
final p0
p0 -> p1 : send                 # bare action = empty hole map, the paper's α
p1 -> p0 : compute

oa Consumer
initial c0
final c0
c0 -> c0 : recv

oa System = Buffer[Producer/P, Consumer/Q]     # fill, left to right
```

The session-type coordinator of Def. 4 (paper Fig. 5), using structured actions:

```
oa C_G
holes c, s
initial g0
final g2
g0 -> g1 : {c: s!req,  s: c?req}  / c->s:req
g1 -> g0 : {s: c!resp, c: s?resp} / s->c:resp
g0 -> g2 : {c: s!quit, s: c?quit} / c->s:quit
```

### Grammar

```
file       ::= block*
block      ::= "oa" NAME decl* | "oa" NAME "=" expr
decl       ::= "holes" NAME ("," NAME)*
             | "states" state ("," state)*        (optional: only for isolated states)
             | "initial" state
             | "final" state ("," state)*
             | transition
transition ::= state "->" state ":" label
label      ::= action                             (empty hole map)
             | "{" [hbind ("," hbind)*] "}" "/" action
hbind      ::= NAME ":" action                    (hole ↦ required action)
action     ::= NAME | NAME "->" NAME ":" NAME     (interaction p->q:l)
             | NAME "!" NAME | NAME "?" NAME      (send q!l, receive p?l)
state      ::= NAME | "(" state ("," state)* ")"  (tuples name composed states)
expr       ::= NAME | expr "[" NAME "/" NAME ("," NAME "/" NAME)* "]"
NAME       ::= [A-Za-z0-9_][A-Za-z0-9_']*        (states such as 0, 1 are allowed)
```

Mapping to Rocq: `holes` = `holes`; `initial` = `init`; `final` = `final`; each `transition` is one tuple of `trans`; `{j: b, …}` is the `hmap` (holes that are not listed map to `None`); `M[S/k]` is `plug M S k`, and `M[S1/j1, S2/j2]` is `fill M [(j1,S1);(j2,S2)]`.

### Design choices

1. **States are implicit.** Any state named in a transition, `initial` or `final` exists. `states` is only needed for states with no transition. This matches Rocq, where `St` is any type.
2. **Exactly one `initial` line is required.** `final` may be omitted, which means no final state, as in the paper's definition. The tool can then warn that the language is empty.
3. **`{}` / α and a bare α mean the same thing.** The printer always writes the bare form, as the paper does for closed OA.
4. **Actions are compared structurally.** `c->s:req` and `c -> s : req` are the same action. The structured forms are optional sugar over names, so a user who does not care about session types writes only plain names.
5. **Composed states print as tuples.** `Compose` writes `(b0,p0) -> (b1,p1) : …`. This keeps the `St M * St S` structure readable and lets the result be read back as input.
6. **Checks reported as diagnostics** (with line numbers, shown as squiggles like the Erlang editor's):
   - `wf`: every hole in a map is declared in `holes`;
   - a hole appears at most once per map;
   - `initial` is present and unique;
   - in `M[S/k]`: `k ∈ holes(M)`, the holes of `S` are disjoint from those of M minus k, and the filled holes are distinct;
   - no recursive `=` definitions.
   The properties from `OA.v` (`closed`, `one_sync`, `deterministic`) are *reported*, not required.

### Left out on purpose

- Variables, guards and assignments: the Rocq OA removes them. They can be added later inside the label (`{P: send(x)} [x>0] / push`) without breaking the format.
- Session-type syntax (`gty`/`lty`): a later extension could be `global G = mu t. c->s:{req. …}`, with C_G and `[[G↾r]]` generated from it.

## Export to CADP

**Export CADP** (`oa_to_cadp`, `oatool --cadp`) writes one automaton in CADP's [AUT format](https://cadp.inria.fr/man/aut.html), in a `.aut` file:

```
des (0, 3, 3)
(0, "c->s:req", 1)
(0, "c->s:quit", 2)
(1, "s->c:resp", 0)
```

- **What is exported:** the last composition `oa X = M[S/k, ...]` of the file, computed as by **Compose**. If the file has no composition, its only automaton is exported. A file with several automata and no composition is rejected.
- **States** are numbered from 0, and the initial state is 0. **Final states are dropped**: AUT has none.
- **Labels:** on a closed automaton, a label is the emitted action. If holes remain, it is the whole label, for example `"{Q: recv} / pop"`. A label is written unquoted when it is a plain name (`push`), and between double quotes otherwise (`"c->s:req"`).
- An action named `i` is CADP's internal action (τ).

## Implementation (once the format is agreed)

- `ocaml/core/oa_syntax.ml`: AST (`action`, `label`, `transition`, `oa`, `expr`), a hand-written lexer and recursive-descent parser (no menhir, to keep the wasm build simple) with positions, a printer, and checks.
- `ocaml/core/oa_core.ml`:
  - `oa_to_dot`: parse, then emit dot. Edges are labelled `{P↦send}/push`, final states are doublecircles and the initial state gets an entry arrow. When the file defines several automata, each one becomes a `subgraph cluster`.
  - `oa_compose`: evaluate every `=` definition with `plug`/`fill`, keeping only states reachable from the initial state, and print the result as explicit blocks.
  - `oa_to_cadp`: see [Export to CADP](#export-to-cadp).
- New `oa_check : string -> (line * col * msg) list`, exported to JS through `ocaml/web/oa_web.ml`. `src/main.js` turns it into Monaco markers. Add a Monarch tokenizer for `oa` (keywords `oa holes states initial final`, the arrows, `!`, `?`).
- `examples/`: `buffer.oa` (Fig. 1–2), `counterexample.oa` (Fig. 4), `coord.oa` (Fig. 5).

## Verification

- `dune test`: a parse → print → parse round-trip on every example; `Buffer[Producer/P]` should give the 3 reachable states of the paper's Fig. 2; for Fig. 4, `M[S_P/P, S_Q/Q]` should have no final state reachable (the `counterexample` theorem); an error test for each check.
- `dune exec oatool -- --from oa --compose --dot - examples/buffer.oa | dot -Tsvg`, then look at the result.
- `npm run dev`: load the examples, press OA → dot and Compose, and check that malformed input shows squiggles.
