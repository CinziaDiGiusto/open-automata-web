oatool runs the pipeline in batch mode.

  $ cat > m.erl <<'END'
  > -module(m).
  > main() -> ok.
  > END

Translation only, OA on stdout:

  $ oatool m.erl
  # OA generated from Erlang module m (stub)
  # source: 2 lines
  oa m
  initial s0
  final s0
  s0 -> s1 : start
  s1 -> s0 : stop

Every step, into a directory:

  $ oatool --all --compose -d out m.erl
  $ ls out
  m.aut
  m.dot
  m.oa

An OA input skips the translation:

  $ oatool --no-oa --dot - out/m.oa
  digraph oa {
    rankdir=LR;
    fontname="Helvetica";
    node [shape=circle, fontname="Helvetica"];
    edge [fontname="Helvetica", fontsize=11];
    label="m";
    labelloc=t;
    n0_0 [label="s0", peripheries=2];
    n0_1 [label="s1"];
    init0 [shape=point, width=0.08];
    init0 -> n0_0;
    n0_0 -> n0_1 [label="start"];
    n0_1 -> n0_0 [label="stop"];
  }

Composition replaces `oa X = M[S/k]` by the automaton it denotes:

  $ cat > b.oa <<'END'
  > oa Buffer
  > holes P, Q
  > initial b0
  > final b0
  > b0 -> b1 : {P: send} / push
  > b1 -> b0 : {Q: recv} / pop
  > oa Producer
  > initial p0
  > final p0
  > p0 -> p1 : send
  > p1 -> p0 : compute
  > oa BP = Buffer[Producer/P]
  > END
  $ oatool --compose b.oa | tail -n 7
  # oa BP = Buffer[Producer/P]
  oa BP
  holes Q
  initial (b0,p0)
  final (b0,p0)
  (b0,p0) -> (b1,p1) : push
  (b1,p1) -> (b0,p1) : {Q: recv} / pop

Export to CADP (AUT format):

  $ oatool --no-oa --cadp - b.oa
  des (0, 2, 3)
  (0, push, 1)
  (1, "{Q: recv} / pop", 2)

Errors give exit status 1:

  $ oatool m.txt
  m.txt: cannot tell whether INPUT is Erlang or OA; use --from erl or --from oa
  [1]
  $ printf '' > empty.erl; oatool empty.erl
  empty.erl: Erlang -> OA: the Erlang source is empty
  [1]
  $ printf 'oa A\nholes P\ninitial a\na -> b : {Q: x} / y\n' > bad.oa; oatool --no-oa --dot - bad.oa
  bad.oa: OA -> dot: line 4: hole Q is not declared (holes of A: P)
  [1]
