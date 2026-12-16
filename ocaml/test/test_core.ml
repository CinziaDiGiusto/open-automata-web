(* Unit tests of the operations and of the OA format. *)

let erl = "-module(hello).\n-export([main/0]).\nmain() -> self() ! hi.\n"

let failures = ref 0

let check name cond =
  if not cond then (
    Printf.eprintf "FAIL: %s\n" name;
    incr failures)

let contains s sub =
  let n = String.length sub in
  let rec go i = i + n <= String.length s && (String.sub s i n = sub || go (i + 1)) in
  go 0

let fails f x = match f x with _ -> false | exception Failure _ -> true

let read_file f = In_channel.with_open_bin f In_channel.input_all

module S = Oa_core.Syntax

let automaton file name =
  match List.find_opt (fun (_, (a : S.oa)) -> a.name = name) (S.read file).automata with
  | Some (_, a) -> a
  | None -> failwith ("no automaton " ^ name)

let errors text =
  List.filter_map (fun (d : Oa_core.diagnostic) -> if d.severity = `Error then Some d.message else None) (Oa_core.oa_check text)

(* [text] has exactly one error, which contains [sub]. *)
let check_error name text sub =
  match errors text with
  | [ m ] -> check (name ^ ": " ^ m) (contains m sub)
  | ms -> check (Printf.sprintf "%s: %d errors (%s)" name (List.length ms) (String.concat "; " ms)) false

let () =
  (* the stubs *)
  let oa = Oa_core.erl_to_oa erl in
  check "erl_to_oa names the module" (contains oa "hello");
  check "erl_to_oa gives valid OA" (errors oa = []);
  check "erl_to_oa rejects empty input" (fails Oa_core.erl_to_oa "  ");
  check "oa_to_cadp gives a module" (contains (Oa_core.oa_to_cadp oa) "module");
  check "oa_compose without compositions is the identity" (Oa_core.oa_compose oa = oa);
  check "oa_to_dot gives a digraph" (contains (Oa_core.oa_to_dot oa) "digraph");

  (* the examples: no errors; print, read back, print again *)
  List.iter
    (fun f ->
      let text = read_file ("../../examples/" ^ f) in
      check (f ^ " has no errors") (errors text = []);
      let composed = Oa_core.oa_compose text in
      check (f ^ " composed has no errors") (errors composed = []);
      List.iter
        (fun (_, a) ->
          let p = S.print a in
          match (S.read p).automata with
          | [ (_, a') ] -> let norm (x : S.oa) = { x with states = List.sort compare x.states } in
          check (f ^ ": round trip of " ^ a.S.name) (norm a' = norm a && S.print a' = p)
          | _ -> check (f ^ ": round trip of " ^ a.S.name) false)
        (S.read text).automata;
      ignore (Oa_core.oa_to_dot composed))
    [ "buffer.oa"; "counterexample.oa"; "coord.oa"; "hello.oa" ];

  (* Figure 2: Buffer[Producer/P] has 3 reachable states and keeps hole Q *)
  let buffer = read_file "../../examples/buffer.oa" in
  let bp = automaton buffer "BP" in
  check "Fig. 2: 3 states" (List.length bp.states = 3);
  check "Fig. 2: hole Q" (bp.holes = [ "Q" ]);
  check "Fig. 2: push has the empty map"
    (List.exists (fun (t : S.trans) -> t.lbl = { eta = []; alpha = Name "push" }) bp.trans);
  check "System is closed" ((automaton buffer "System").holes = []);

  (* Figure 4: the composition reaches no final state *)
  let sys = automaton (read_file "../../examples/counterexample.oa") "Sys" in
  check "Fig. 4: no final state" (sys.final = []);
  check "Fig. 4: warning"
    (List.exists
       (fun (d : Oa_core.diagnostic) -> d.severity = `Warning && contains d.message "no final state")
       (Oa_core.oa_check (read_file "../../examples/counterexample.oa")));

  (* the coordinator: synchronous product, language {req resp}* quit *)
  let cs = automaton (read_file "../../examples/coord.oa") "System" in
  check "coord: 3 states, 3 transitions" (List.length cs.states = 3 && List.length cs.trans = 3);
  check "coord: hole map of the coordinator"
    (List.exists
       (fun (t : S.trans) -> t.lbl.eta = [ ("c", Send ("s", "req")); ("s", Recv ("c", "req")) ])
       (automaton (read_file "../../examples/coord.oa") "C_G").trans);

  (* properties *)
  let hint text =
    List.find_map (fun (d : Oa_core.diagnostic) -> if d.severity = `Hint then Some d.message else None) (Oa_core.oa_check text)
  in
  check "summary"
    (hint "oa A\nholes P, Q\ninitial a\nfinal a\na -> a : {P: x, Q: y} / z\na -> b : {P: x, Q: y} / z\n"
    = Some "A: 2 states, 2 transitions, 2 holes; not 1-synchronous, not deterministic");
  check "spaces in actions" ((automaton "oa A\ninitial a\na -> a : p -> q : l\n" "A").trans
    = [ { src = S "a"; lbl = { eta = []; alpha = Int ("p", "q", "l") }; dst = S "a" } ]);

  (* errors *)
  check_error "lexer" "oa A\ninitial a\na -> b : x - y\n" "`-`";
  check_error "missing arrow" "oa A\ninitial a\na b : x\n" "`->`";
  check_error "missing slash" "oa A\nholes P\ninitial a\na -> b : {P: x} y\n" "`/`";
  check_error "no header" "initial a\n" "oa NAME";
  check_error "no initial" "oa A\nfinal a\n" "no initial state";
  check_error "two initial" "oa A\ninitial a\ninitial b\n" "more than one initial";
  check_error "undeclared hole" "oa A\nholes P\ninitial a\na -> b : {Q: x} / y\n" "hole Q is not declared";
  check_error "hole twice in map" "oa A\nholes P\ninitial a\na -> b : {P: x, P: y} / y\n" "twice in the hole map";
  check_error "hole declared twice" "oa A\nholes P, P\ninitial a\n" "declared twice";
  check_error "duplicate name" "oa A\ninitial a\noa A\ninitial b\n" "defined twice";
  check_error "unknown automaton" "oa A\ninitial a\noa B = A[C/P]\n" "no automaton is called C";
  check_error "not a hole" "oa A\ninitial a\noa C\ninitial c\noa B = A[C/P]\n" "closed";
  check_error "filled twice" "oa A\nholes P\ninitial a\noa C\ninitial c\noa B = A[C/P, C/P]\n" "filled twice";
  check_error "holes clash" "oa A\nholes P, Q\ninitial a\noa C\nholes Q\ninitial c\noa B = A[C/P]\n" "share the hole";
  check_error "cycle" "oa A = B[A/P]\noa B\nholes P\ninitial b\n" "itself";
  check_error "decl after composition" "oa A\ninitial a\noa B = A\ninitial b\n" "no declarations";
  check "positions"
    (match Oa_core.oa_check "oa A\nholes P\ninitial a\na -> b : {Q: x} / y\n" with
    | d :: _ -> (d.line, d.col, d.end_col) = (4, 11, 12)
    | [] -> false);
  check "oa_to_dot reports the first error" (fails Oa_core.oa_to_dot "oa A\nfinal a\n");

  if !failures > 0 then exit 1;
  print_endline "ok"
