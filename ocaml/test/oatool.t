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
  s0 -> s1 : start
  s1 -> s0 : stop

Every step, into a directory:

  $ oatool --all --compose -d out m.erl
  $ ls out
  m.dot
  m.lnt
  m.oa

An OA input skips the translation:

  $ oatool --no-oa --dot - out/m.oa
  digraph oa {
    rankdir=LR;
    node [shape=box, fontname="Helvetica"];
    n0 [label="oa m"];
    n1 [label="initial s0"];
    n2 [label="s0 -> s1 : start"];
    n3 [label="s1 -> s0 : stop"];
    n0 -> n1;
    n1 -> n2;
    n2 -> n3;
  }

Errors give exit status 1:

  $ oatool m.txt
  m.txt: cannot tell whether INPUT is Erlang or OA; use --from erl or --from oa
  [1]
  $ printf '' > empty.erl; oatool empty.erl
  empty.erl: Erlang -> OA: the Erlang source is empty
  [1]
