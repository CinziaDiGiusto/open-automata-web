(* Unit tests of the operations and of the OA format. *)

let erl =
  "-module(hello).\n-export([main/0]).\nmain() ->\n  S = spawn(fun () -> receive hi -> ok end end),\n  spawn(fun () -> S ! hi end).\n"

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
  check "erl_to_oa names the module" (contains oa "module hello");
  check "erl_to_oa gives valid OA" (errors oa = []);
  check "erl_to_oa rejects empty input" (fails Oa_core.erl_to_oa "  ");
  let single = "oa m\ninitial s0\nfinal s0\ns0 -> s1 : start\ns1 -> s0 : stop\n" in
  check "oa_to_cadp exports the only automaton" (Oa_core.oa_to_cadp single = "des (0, 2, 2)\n(0, start, 1)\n(1, stop, 0)\n");
  check "oa_compose without compositions is the identity" (Oa_core.oa_compose single = single);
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

  (* Erlang -> OA *)
  let erl_file f = Oa_core.erl_to_oa (read_file ("../../examples/" ^ f)) in
  let pp = erl_file "pingpong.erl" in
  let has_line text l = List.mem l (String.split_on_char '\n' text) in
  List.iter
    (fun l -> check ("pingpong: " ^ l) (has_line pp l))
    [ "oa pong"; "s0 -> s1 : ping?finished"; "s0 -> s2 : ping?ping"; "s2 -> s0 : ping!pong";
      "oa ping"; "s0 -> s1 : pong!finished"; "s0 -> s2 : pong!ping"; "s2 -> s0 : pong?pong";
      "empty -> (ping,ping) : ping->pong:ping";
      "(ping,ping) -> empty : {pong: ping?ping} / dlv_pong_ping_ping";
      "empty -> empty : {ping: pong!ping} / ping->pong:ping";
      "c0 -> c0 : {ping: ping->pong:ping, pong: ping->pong:ping} / ping->pong:ping";
      "c0 -> c0 : {pong: dlv_pong_ping_ping} / dlv_pong_ping_ping";
      "oa system = coordinator[pong_mb/pong, ping_mb/ping]" ];
  check "registered names resolve (no notes)" (not (contains pp "# Notes"));
  let wk = erl_file "workers.erl" in
  check "spawn in a loop: one participant" (contains wk "#   worker: spawned at line 16" && not (contains wk "worker_2"));
  check "fun spawned: named after its variable" (contains wk "#   server: spawned at line 9, runs a fun");
  check "recursion: the server loops" (has_line wk "s1 -> s0 : main!done");
  check "register(main, self()) names the root" (has_line wk "#   server -> main: done");
  (* the chorer examples (G. Genovese): translate, and the OA has no errors
     (checking it computes the compositions; the composed text is not read
     back, as barber.erl gives 35 MB) *)
  Sys.readdir "../../examples/chorer" |> Array.to_list |> List.sort compare
  |> List.filter (fun f -> Filename.check_suffix f ".erl")
  |> List.iter (fun f ->
         (* the others send to themselves or to processes that cannot be determined *)
         let static =
           [ "account"; "airline"; "async"; "barber"; "cauder_airline"; "conditional"; "customer"; "dining"; "foo1"; "foo3"; "foo4";
             "foo5"; "foo7"; "foo8"; "forloop"; "funcall"; "ifcases"; "meViolation"; "pass"; "ping"; "producer";
             "purchase"; "serverclient"; "spawn"; "tictacloop"; "tictacstop"; "trick"; "trick2" ]
         in
         let ok = List.mem (Filename.chop_suffix f ".erl") static in
         match erl_file ("chorer/" ^ f) with
         | oa ->
             check ("chorer/" ^ f ^ " has no errors") (errors oa = []);
             check ("chorer/" ^ f ^ " should be rejected") ok
         | exception Failure m ->
             check ("chorer/" ^ f ^ " translates: " ^ m)
               ((not ok) && (contains m "to itself" || contains m "cannot be determined")));
  (* the network configuration *)
  check "network: ping -> pong" (has_line pp "#   ping -> pong: finished, ping");
  check "network: pong -> ping" (has_line pp "#   pong -> ping: pong");
  (* a destination that cannot be computed is rejected: no dynamic networks *)
  let undetermined src sub =
    match Oa_core.erl_to_oa src with _ -> false | exception Failure m -> contains m sub && contains m "dynamic networks"
  in
  check "a pid that cannot be followed (argument of an exported function)"
    (undetermined "-module(m).\n-export([main/0, f/1]).\nmain() -> receive _ -> ok end.\nf(P) -> P ! hi.\n"
       "line 4: f sends hi to a process that cannot be determined");
  check "send to an unregistered name"
    (undetermined "-module(m).\n-export([main/0]).\nmain() ->\n  nobody ! hi.\n" "line 4: main sends hi to a process that cannot be determined (no process is registered as nobody)");
  (* pids passed in messages are followed: the network stays static *)
  let reply =
    Oa_core.erl_to_oa
      "-module(m).\n-export([main/0]).\nmain() ->\n  S = spawn(fun () -> receive {req, From} -> From ! ok end end),\n  S ! {req, self()},\n  receive ok -> ok end.\n"
  in
  check "reply to a pid received in a message" (has_line reply "#   s -> main: ok" && has_line reply "s1 -> s2 : main!ok");
  let ctr = erl_file "counter.erl" in
  check "counter.erl: the partner comes in a message" (has_line ctr "#   start -> main: msg" && has_line ctr "#   main -> start: msg, partner");
  let acc = erl_file "chorer/account.erl" in
  check "account: the reply goes back to the client that asked"
    (has_line acc "s0 -> s1 : client?get" && has_line acc "s1 -> s3 : client!msg"
    && has_line acc "s0 -> s2 : client_2?get" && has_line acc "s2 -> s3 : client_2!msg");
  let ifc = erl_file "chorer/ifcases.erl" in
  check "ifcases: a pid from one of several branches" (has_line ifc "#   a -> b: msg" && has_line ifc "#   a -> c: msg");
  let barber = erl_file "chorer/barber.erl" in
  check "barber: customers' pids kept in a list"
    (has_line barber "#   open_barber_shop -> customer: finished, no_room"
    && has_line barber "#   open_barber_shop -> customer_2: finished, no_room");
  let lst =
    Oa_core.erl_to_oa
      "-module(l).\n-export([main/0]).\nmain() ->\n  A = spawn(fun () -> receive _ -> ok end end),\n  B = spawn(fun () -> receive _ -> ok end end),\n  [H | _] = [A, B],\n  H ! hi.\n"
  in
  check "list: an element is one of its values" (has_line lst "#   main -> a: hi" && has_line lst "#   main -> b: hi");
  let acc =
    Oa_core.erl_to_oa
      "-module(l).\n-export([main/0]).\nmain() ->\n  loop([], 2).\nloop(Ps, 0) -> [P ! hi || P <- Ps];\nloop(Ps, N) ->\n  P = spawn(fun () -> receive _ -> ok end end),\n  loop([P | Ps], N - 1).\n"
  in
  check "loop: an accumulated pid is seen" (has_line acc "#   main -> p: hi");
  check "send to data is dropped"
    (contains (Oa_core.erl_to_oa "-module(m).\n-export([main/0]).\nmain() ->\n  X = 3,\n  X ! hi,\n  receive _ -> ok end.\n")
       "sends hi to a value that is not a process (the send would fail): not recorded");
  (* a process that sends to itself is rejected *)
  check "all self-sends are listed"
    (match Oa_core.erl_to_oa "-module(m).\n-export([main/0]).\nmain() ->\n  self() ! a,\n  self() ! b.\n" with
    | _ -> false
    | exception Failure m -> contains m "line 4: main sends a to itself" && contains m "also: line 5: main sends b to itself");
  check "self() ! hi is rejected"
    (match Oa_core.erl_to_oa "-module(m).\n-export([main/0]).\nmain() ->\n  self() ! hi,\n  receive hi -> ok end.\n" with
    | _ -> false
    | exception Failure m -> contains m "line 4: main sends hi to itself");
  let two =
    Oa_core.erl_to_oa
      "-module(t).\n-export([main/0, other/0]).\nmain() -> receive hi -> ok end.\nother() -> receive _ -> ok end.\n"
  in
  check "exported functions that receive are participants"
    (contains two "#   main: exported function main/0" && contains two "#   other: exported function other/0");
  check "no participant" (fails Oa_core.erl_to_oa "-module(m).\n-export([main/0]).\nmain() -> ok.\n");
  (* an exported function that sends is a participant; children reach it through self() *)
  let root =
    Oa_core.erl_to_oa
      "-module(r).\n-export([main/0]).\nmain() ->\n  Me = self(),\n  C = spawn(fun () -> receive go -> Me ! done end end),\n  C ! go,\n  receive done -> ok end.\n"
  in
  check "root: main is a participant" (contains root "#   main: exported function main/0");
  check "root: main sends go to c" (has_line root "s0 -> s1 : c!go");
  check "root: c answers main" (has_line root "s1 -> s2 : main!done" && has_line root "s1 -> s2 : c?done");
  (* an exported function that only receives is a participant too *)
  let quiet =
    Oa_core.erl_to_oa
      "-module(q).\n-export([main/0]).\nmain() ->\n  Me = self(),\n  spawn(fun () -> Me ! hi end),\n  receive hi -> ok end.\n"
  in
  check "receiving root is a participant" (contains quiet "#   main: exported function main/0");
  check "it receives hi from the child" (has_line quiet "s0 -> s1 : p_5?hi");
  (* an exported function that neither sends nor receives is not: messages to it are dropped *)
  let silent =
    Oa_core.erl_to_oa
      "-module(s).\n-export([main/0]).\nmain() ->\n  Me = self(),\n  spawn(fun () -> Me ! hi end).\n"
  in
  check "silent root is not a participant" (not (contains silent "#   main:"));
  check "send to it is dropped and reported" (contains silent "which neither sends nor receives (not a participant): not recorded");
  check "syntax error has a line"
    (match Oa_core.erl_to_oa "-module(m).\n-export([main/0]).\nmain() -> {ok.\n" with
    | _ -> false
    | exception Failure m -> contains m "line 3");
  (* a module with many constructs of Erlang *)
  let big =
    {|-module(big).
-export([main/0]).
-record(st, {n = 0, peers = []}).
-define(TIMEOUT, 100).
-spec main() -> ok.

main() ->
    Srv = spawn_link(fun loop/0),
    register(srv, Srv),
    M = #{a => 1, "b" => [1, 2 | []]},
    _ = M#{a := 2},
    R = #st{n = 1},
    _ = R#st.n,
    _ = R#st{peers = [x]},
    _ = <<1:8, "abc"/binary, (byte_size(<<>>)):16/little-integer>>,
    L = [X * 2 || X <- [1, 2, 3], X > 1],
    _ = << <<B>> || <<B>> <= <<1, 2>> >>,
    _ = $a + $\n + 16#ff + 1.5e3 - 'quoted atom' =:= 2,
    F = fun (0) -> zero; (N) when is_integer(N), N > 0; N < -1 -> pos end,
    _ = F(1),
    Fact = fun Fac(0) -> 1; Fac(N) -> N * Fac(N - 1) end,
    _ = Fact(3),
    G = fun lists:map/2,
    _ = G(F, L),
    register(cl, spawn(?MODULE, client, [Srv])),
    try erlang:send(srv, {go, self()}) of
        _ -> ok
    catch
        error:badarg:_Stack -> ok;
        throw:_ -> ok
    after
        ok
    end,
    catch 1 / 0,
    begin ok end,
    lists:foreach(fun (_) -> Srv ! {ping, self()} end, [1]),
    if L =:= [] -> ok; true -> ok end,
    ok.

loop() ->
    receive
        {ping, From} when is_pid(From) -> cl ! pong, loop();
        stop -> ok
    after ?TIMEOUT -> loop()
    end.

client(S) ->
    S ! {ping, self()},
    receive pong -> S ! stop end.
|}
  in
  let bt = Oa_core.erl_to_oa big in
  check "big: two participants" (contains bt "#   loop: spawned at line 8" && contains bt "#   client: spawned at line 25");
  check "big: client talks to the server" (contains bt "s0 -> s1 : loop!ping" && contains bt "loop!stop");
  check "big: the server answers" (contains bt "client!pong");
  (* everything generated is valid OA, composes and exports *)
  List.iter
    (fun (n, text) ->
      check (n ^ ": generated OA has no errors") (errors text = []);
      let composed = Oa_core.oa_compose text in
      check (n ^ ": composed OA has no errors") (errors composed = []);
      check (n ^ ": CADP export of the text") (contains (Oa_core.oa_to_cadp text) "des (0, ");
      check (n ^ ": CADP export after Compose") (Oa_core.oa_to_cadp composed = Oa_core.oa_to_cadp text))
    [ ("pingpong", pp); ("workers", wk); ("big", bt); ("hello", oa); ("two", two); ("root", root) ];

  (* CADP (AUT) export *)
  let aut f = Oa_core.oa_to_cadp (read_file ("../../examples/" ^ f)) in
  check "aut: coord"
    (aut "coord.oa" = "des (0, 3, 3)\n(0, \"c->s:req\", 1)\n(0, \"c->s:quit\", 2)\n(1, \"s->c:resp\", 0)\n");
  check "aut: buffer exports System" (aut "buffer.oa" = "des (0, 2, 3)\n(0, push, 1)\n(1, pop, 2)\n");
  let open_bp =
    "oa Buffer\nholes P, Q\ninitial b0\nfinal b0\nb0 -> b1 : {P: send} / push\nb1 -> b0 : {Q: recv} / pop\n\
     oa Producer\ninitial p0\np0 -> p1 : send\np1 -> p0 : compute\noa BP = Buffer[Producer/P]\n"
  in
  check "aut: open result keeps the hole map" (contains (Oa_core.oa_to_cadp open_bp) "(1, \"{Q: recv} / pop\", 2)");
  check "aut: several automata, no composition" (fails Oa_core.oa_to_cadp "oa A\ninitial a\noa B\ninitial b\n");
  check "aut: initial state is 0"
    (Oa_core.oa_to_cadp "oa A\nb -> a : x\ninitial a\n" = "des (0, 1, 2)\n(1, x, 0)\n");
  (* every export is well formed: des counts agree with the lines, labels follow the grammar *)
  let well_formed text =
    match String.split_on_char '\n' text with
    | des :: rest -> (
        let trs = List.filter (( <> ) "") rest in
        match Scanf.sscanf des "des (0, %d, %d)%!" (fun t n -> (t, n)) with
        | t, n ->
            t = List.length trs
            && List.for_all
                 (fun l ->
                   match Scanf.sscanf l "(%d, %[^\n]" (fun a r -> (a, r)) with
                   | a, r ->
                       let i = String.rindex r ',' in
                       let lab = String.sub r 0 i in
                       let b = int_of_string (String.trim (String.sub r (i + 1) (String.length r - i - 2))) in
                       let q = String.length lab >= 2 && lab.[0] = '"' && lab.[String.length lab - 1] = '"' in
                       let plain =
                         lab <> ""
                         && (match lab.[0] with 'A' .. 'Z' | 'a' .. 'z' -> true | _ -> false)
                         && String.for_all (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) lab
                       in
                       0 <= a && a < n && 0 <= b && b < n && (q || plain)
                       && String.for_all (fun c -> Char.code c >= 32 && Char.code c <= 126) lab
                   | exception _ -> false)
                 trs
        | exception _ -> false)
    | [] -> false
  in
  List.iter (fun f -> check ("aut well formed: " ^ f) (well_formed (aut f))) [ "buffer.oa"; "counterexample.oa"; "coord.oa"; "hello.oa" ];
  check "aut well formed: open" (well_formed (Oa_core.oa_to_cadp open_bp));

  if !failures > 0 then exit 1;
  print_endline "ok"
